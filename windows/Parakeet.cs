using System.Diagnostics;
using System.IO;
using NAudio.Dsp;
using SherpaOnnx;

namespace BisprBlow;

// NVIDIA Parakeet TDT 0.6b v2 (int8) through sherpa-onnx on the CPU. Why Parakeet and not another
// engine: CLAUDE.md, Speech recognition rules.
//
// Dictionary biasing is left out. Hotwords do work on this model (modified_beam_search, terms
// hand-tokenized into tokens.txt pieces, since there is no BPE model to encode them), and fixed
// "Versal" → "Vercel" in a test, but beam search took an 11 s clip from 0.5 s to 7.5 s after release.
// No CTC log-probs exist for a rescorer either. The dictionary reaches the text downstream
// instead, in `LLMCleaner.ApplyVocabulary` with each term's heard-as.
public sealed class Parakeet
{
    public static readonly Parakeet Shared = new();

    readonly object gate = new();
    OfflineRecognizer? recognizer;
    Task? loading;

    public bool IsReady => recognizer != null;

    // Loads the model off the UI thread. The weights are fetched by `ModelDownloader`; until they are
    // there this logs and returns, and `Transcriber` reports that Parakeet is not ready.
    public Task LoadAsync()
    {
        lock (gate) return loading ??= Task.Run(Load);
    }

    void Load()
    {
        try
        {
            var start = Stopwatch.GetTimestamp();
            var dir = ModelDownloader.Speech.Directory;
            var config = new OfflineRecognizerConfig();
            config.ModelConfig.Transducer.Encoder = Path.Combine(dir, "encoder.int8.onnx");
            config.ModelConfig.Transducer.Decoder = Path.Combine(dir, "decoder.int8.onnx");
            config.ModelConfig.Transducer.Joiner = Path.Combine(dir, "joiner.int8.onnx");
            config.ModelConfig.Tokens = Path.Combine(dir, "tokens.txt");
            config.ModelConfig.ModelType = "nemo_transducer";
            config.ModelConfig.NumThreads = Math.Clamp(Environment.ProcessorCount / 2, 2, 8);
            config.DecodingMethod = "greedy_search";
            var loaded = new OfflineRecognizer(config);
            lock (gate) recognizer = loaded;
            // The first decode pays for its own setup; a second of silence keeps that off the first
            // real dictation.
            Transcribe(new float[16_000]);
            Log.Line($"parakeet ready in {(int)Stopwatch.GetElapsedTime(start).TotalMilliseconds}ms");
        }
        catch (Exception e)
        {
            Log.Line($"parakeet unavailable: {e.Message}");
            lock (gate) { recognizer = null; loading = null; }
        }
    }

    // `samples` is 16kHz mono. Null is a failure; the words are lost, so the caller has to say so.
    public string? Transcribe(float[] samples)
    {
        if (recognizer is not { } r) return null;
        try
        {
            // One decode at a time: the recognizer is shared, and a segment of the last dictation can
            // still be running when the next one starts.
            lock (gate)
            {
                using var stream = r.CreateStream();
                stream.AcceptWaveform(16_000, samples);
                r.Decode(stream);
                return stream.Result.Text.Trim();
            }
        }
        catch (Exception e)
        {
            Log.Line($"parakeet transcribe failed: {e.Message}");
            return null;
        }
    }
}

// The part of a Parakeet dictation that can run before release, run during speech. The resample to
// 16kHz goes through one resampler per dictation that carries its filter state across buffers (one per
// buffer restarts the filter at every boundary). And on the CPU the recognizer takes about 50ms per
// second of audio, so a 24s dictation waited 1.1s after release: instead, everything up to the latest
// pause is transcribed while the speaker carries on, and release only transcribes what follows it.
// Text was identical on the bench clips. And whenever the speaker goes quiet, what is left is
// transcribed early on the guess that release comes next; any sound after it discards that text. `Append` runs on the capture thread.
sealed class ParakeetStream
{
    const int Rate = 16_000;
    // Below this a cut saves little, and every cut is one more place a sentence can be split.
    const int MinSegment = 6 * Rate;
    const int Frame = Rate / 50;
    // 300ms at least 13 dB under the segment's average: a breath or a pause between phrases.
    const int PauseFrames = 15;
    const double PauseRatio = 0.05;
    // 160ms at least 17 dB under the average, stricter than a pause. Audio after it is dropped only
    // while it stays within 6 dB of that quiet, so a softly spoken last word still counts as speech.
    const int EarlyFrames = 8;
    const double EarlyRatio = 0.02;
    const double EarlyRise = 4;

    readonly object gate = new();
    readonly List<float> audio = [];
    WdlResampler? resampler;
    int rate;
    bool failed, finished;
    // Audio before `committed` belongs to `segments`, which run one at a time, in order.
    int committed;
    Task<string?> segments = Task.FromResult<string?>("");
    // Mean energy of each whole frame since `committed`, kept as audio arrives so a scan that finds no
    // pause does not recompute the whole dictation on every buffer.
    readonly List<double> energy = [];
    double energyTotal;
    // The pause level at the last cut: a tail with nothing above it is the trailing silence.
    double quiet;
    // The first `Frames` frames since `committed`, transcribed before release. `Level` is the energy
    // that counts as speech after them.
    (int Frames, double Level, Task<string?> Text)? early;

    // Channel 0 only, as `AudioRecorder.Measure` does. A new sample rate (a device change
    // mid-dictation) starts another resampler, so no audio is resampled as if it were at the other rate.
    public void Append(float[] samples, int sampleRate, int channels)
    {
        lock (gate)
        {
            if (failed || finished || samples.Length == 0) return;
            var frames = samples.Length / channels;
            if (sampleRate != rate)
            {
                rate = sampleRate;
                resampler = null;
                if (rate != Rate)
                {
                    resampler = new WdlResampler();
                    resampler.SetMode(true, 2, false);
                    resampler.SetFilterParms();
                    resampler.SetFeedMode(true);
                    resampler.SetRates(rate, Rate);
                }
            }
            var mono = frames == samples.Length ? samples : new float[frames];
            if (mono != samples) for (var i = 0; i < frames; i++) mono[i] = samples[i * channels];

            if (resampler == null) audio.AddRange(mono);
            else
            {
                try
                {
                    var wanted = resampler.ResamplePrepare(frames, 1, out var input);
                    mono.AsSpan(0, Math.Min(wanted, frames)).CopyTo(input);
                    var output = new float[(int)((long)frames * Rate / rate) + 64];
                    var produced = resampler.ResampleOut(output, wanted, output.Length, 1);
                    audio.AddRange(output.AsSpan(0, produced).ToArray());
                }
                catch (Exception e)
                {
                    Log.Line($"parakeet resample failed: {e.Message}");
                    failed = true;
                    return;
                }
            }
            CommitAtPause();
        }
    }

    void CommitAtPause()
    {
        for (var start = committed + energy.Count * Frame; start + Frame <= audio.Count; start += Frame)
        {
            double sum = 0;
            for (var i = start; i < start + Frame; i++) sum += audio[i] * audio[i];
            energy.Add(sum / Frame);
            energyTotal += sum / Frame;
        }
        if (!segments.IsCompleted) return;
        TranscribeEarly();
        if (energy.Count < MinSegment / Frame + PauseFrames) return;

        var threshold = energyTotal / energy.Count * PauseRatio;
        // The latest pause that leaves at least MinSegment before it, so each cut commits the most audio.
        var run = 0;
        for (var f = energy.Count - 1; f >= MinSegment / Frame; f--)
        {
            run = energy[f] < threshold ? run + 1 : 0;
            if (run < PauseFrames) continue;
            // The early pass usually ended inside this same pause, and then its text is this segment's.
            var reuse = early is { } e && e.Frames > f && e.Frames <= f + PauseFrames ? early : null;
            var frames = reuse?.Frames ?? f + PauseFrames / 2;
            var segment = reuse?.Text ?? Transcribe(audio.GetRange(committed, frames * Frame).ToArray());
            segments = JoinAsync(segments, segment);
            early = null;
            committed += frames * Frame;
            quiet = threshold;
            energyTotal -= energy.Take(frames).Sum();
            energy.RemoveRange(0, frames);
            return;
        }
    }

    void TranscribeEarly()
    {
        if (early is { Text.IsCompleted: false } || energy.Count < EarlyFrames) return;
        var level = energyTotal / energy.Count * EarlyRatio;
        if (!QuietFrom(energy.Count - EarlyFrames, level)) return;
        if (early is { } done && QuietFrom(done.Frames, done.Level)) return;
        level = Math.Min(level, energy.TakeLast(EarlyFrames).Max() * EarlyRise);
        early = (energy.Count, level, Transcribe(audio.GetRange(committed, energy.Count * Frame).ToArray()));
    }

    bool QuietFrom(int frame, double level)
    {
        for (var i = frame; i < energy.Count; i++) if (energy[i] > level) return false;
        return true;
    }

    static Task<string?> Transcribe(float[] samples) => Task.Run(() => Parakeet.Shared.Transcribe(samples));

    // Null when either half failed.
    static async Task<string?> JoinAsync(Task<string?> head, Task<string?> tail)
    {
        if (await head is not { } a || await tail is not { } b) return null;
        return a.Length == 0 ? b : b.Length == 0 ? a : $"{a} {b}";
    }

    // Called on release. Null when resampling failed or the recognizer failed with audio in hand.
    public async Task<string?> TranscribeAsync()
    {
        Task<string?> head;
        float[] tail, all;
        double peak;
        Task<string?>? ready;
        lock (gate)
        {
            if (failed) return null;
            finished = true;
            head = segments;
            tail = audio.GetRange(committed, audio.Count - committed).ToArray();
            all = committed == 0 ? tail : audio.ToArray();
            peak = energy.DefaultIfEmpty(0).Max();
            ready = early is { } e && QuietFrom(e.Frames, e.Level) ? e.Text : null;
            Log.Line($"asr tail={(double)tail.Length / Rate:0.0}s of {(double)all.Length / Rate:0.0}s early={ready != null}");
        }
        if (all.Length == 0) return "";
        // A segment that failed loses nothing: the whole clip is still here.
        if (await head is not { } done) return await Transcribe(all);
        // Release after a pause leaves a tail of silence, which the recognizer has never been given
        // alone and could hear a word in.
        if (committed > 0 && peak < quiet) return done;
        return await JoinAsync(head, ready ?? Transcribe(tail));
    }
}
