import Foundation

// Cleans raw dictation via a local LLM, with a deterministic rule-based fallback so dictation
// always produces output even with no model available.
// An actor because the launch warm-up and the first dictation can both write `resolved`.
actor LLMCleaner {
    struct Endpoint {
        // Empty baseURL means in-process inference rather than HTTP. Only `complete` cares;
        // prompts, guards, deadline and bench are transport-independent.
        let baseURL: String
        let name: String

        var isInProcess: Bool { baseURL.isEmpty }
    }

    // onDevice leads on a bench run, not on the integration existing: the same MLX weights read
    // 96%/85% recall/quality at 0.19s median over 26 cases, against LM Studio's 96%/85% at 0.33s.
    // The HTTP entry is an escape hatch for any OpenAI-compatible server; nothing starts one.
    static let onDevice = Endpoint(baseURL: "", name: "On-device")
    static let localServer = Endpoint(baseURL: "http://localhost:1234/v1", name: "Local server")
    private static let endpoints = [onDevice, localServer]

    private let settings: AppSettings
    // Resolved once per launch, re-resolved when the mode changes or the endpoint fails.
    private var resolved: (endpoint: Endpoint, model: String, cleanup: AppSettings.Cleanup)?
    // Which prefix the last dictation used, so a re-warm leaves that one cached. LocalEngine keeps
    // ONE prompt sequence, and a switch costs a re-prefill of the whole static prefix.
    private var lastLowTouch = true

    init(settings: AppSettings = .shared) {
        self.settings = settings
    }

    // Fast/Accurate has to take effect on the next dictation: the modes resolve to different models.
    private var resolutionIsStale: Bool {
        guard let resolved else { return false }
        return resolved.cleanup != settings.cleanup
    }

    // Logged, so a silently-swapped model or a fall back to rules is visible rather than just slow.
    var activeDescription: String {
        guard let resolved else { return "Rule-based (no local model reachable)" }
        return "\(resolved.cleanup.rawValue) · \(resolved.endpoint.name) · \(resolved.model)"
    }

    // Returns (cleaned text, provider). Never throws — falls back to rules. Casing is applied out
    // here because all six exits of `cleaned` end at the cursor.
    func clean(_ raw: String, context: AppContext) async -> (text: String, provider: String) {
        let result = await cleaned(Self.spokenQuotes(raw), context: context)
        var text = Self.numberedList(Self.spokenPunctuation(Self.applyVocabulary(result.text, vocabulary: settings.vocabulary)))
        // The model decides lists itself, so the rule only sees text no model saw whole (see `inPieces`).
        if result.provider == "rules" { text = Self.bulleted(text) }
        if context.category != .coding { text = Self.bulletMarks(text) }
        if let style = StyleContext(context).map({ settings.styles[$0] ?? $0.defaultStyle }) {
            text = style.apply(text, vocabulary: settings.vocabulary)
        }
        return (text, result.provider)
    }

    private func cleaned(_ raw: String, context: AppContext) async -> (text: String, provider: String) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return ("", "none") }
        let corrections = context.category != .coding

        // At or below 8 words the model never runs: it is measurably worse than the rules there, and
        // the way it is worse is what users report as "it cuts off my words". Measured over 100 real
        // dictations (45 of them this short) on qwen3-0.6b: model and rules agree on 33 of 45, and of
        // the 12 disagreements the model loses content in 8 and improves 2. A skip rather than another
        // guard because none can fire here — looksTruncated's short branch allows a 50% drop above 3
        // words, and losesContent/dropsTail are floored at 12 content words. Re-derive from
        // history.json, not by feel. `applyVocabulary` runs in `clean`, so respelling still happens.
        if trimmed.split(whereSeparator: \.isWhitespace).count <= Self.verbatimWords {
            return (Self.ruleClean(trimmed, corrections: corrections), "rules")
        }

        if resolutionIsStale { resolved = nil }
        if resolved == nil {
            resolved = await resolveEndpoint()
        }
        guard let (endpoint, model, _) = resolved else {
            return (Self.ruleClean(trimmed, corrections: corrections), "rules")
        }

        // Coding gets the low-touch prompt: prose polish buys nothing and a reworded identifier costs
        // everything.
        let lowTouch = context.category == .coding
        lastLowTouch = lowTouch
        let words = trimmed.split(whereSeparator: \.isWhitespace).count
        let deadline = Self.deadlineMs(words: words, careful: settings.cleanup == .accurate)

        if settings.cleanup == .fast, words >= Self.splitWords {
            return (await inPieces(trimmed, endpoint: endpoint, model: model, context: context,
                                   lowTouch: lowTouch, corrections: corrections), endpoint.name)
        }

        switch await attempt(endpoint: endpoint, model: model, trimmed: trimmed,
                             context: context, lowTouch: lowTouch, deadline: deadline) {
        case .ok(let text):
            return (text, endpoint.name)
        case .deadline:
            // Not an endpoint failure, so `resolved` stands — the model is there, it was just slow. No
            // escalation either: a bigger model is slower, and slow was the problem.
            logLine("cleanup exceeded \(deadline)ms; using rules")
            return (Self.ruleClean(trimmed, corrections: corrections), "rules")
        case .failed(let error):
            logLine("LLM cleanup failed (\(error)); using rule-based fallback")
            resolved = nil
            return (Self.ruleClean(trimmed, corrections: corrections), "rules")
        case .rejected:
            // A guard refused. Disfluent speech retries once on the careful model, because rules would
            // ship it barely cleaned. Speech with nothing for the rules to strip is already clean, and
            // the careful model only echoes it back after 2-3 s of load and generation.
            let rules = Self.ruleClean(trimmed, corrections: corrections)
            guard settings.cleanup == .fast,
                  rules.lowercased() != trimmed.lowercased(),
                  let careful = await firstModel(at: endpoint, for: .accurate),
                  careful != model else {
                return (rules, "rules")
            }
            logLine("cleanup escalating to \(careful)")
            return await carefulPass(endpoint: endpoint, model: careful, trimmed: trimmed, context: context,
                                     lowTouch: lowTouch, words: words, corrections: corrections)
        }
    }

    private enum AttemptOutcome {
        case ok(String)
        // A guard refused the output. Unlike `deadline` and `failed`, a stronger model may pass.
        case rejected
        case deadline
        case failed(Error)
    }

    // One model's shot at the transcript: complete, sanitize, and run every guard.
    private func attempt(endpoint: Endpoint, model: String, trimmed: String, context: AppContext,
                         lowTouch: Bool, deadline: UInt64) async -> AttemptOutcome {
        do {
            var messages = Self.staticPrefix(vocabulary: settings.vocabulary, lowTouch: lowTouch)
            messages.append(["role": "user", "content": Self.userMessage(context: context, transcript: trimmed)])
            let cleaned = try await Self.beforeDeadline(ms: deadline) {
                try await self.complete(endpoint: endpoint, model: model, messages: messages)
            }
            // Empty output falls back to rule-cleaned text, not the bare transcript.
            let corrections = context.category != .coding
            let result = Self.sanitize(cleaned, fallback: Self.ruleClean(trimmed, corrections: corrections))
            if let why = Self.rejection(result, raw: trimmed, lowTouch: lowTouch,
                                        allowed: Self.allowedTerms(vocabulary: settings.vocabulary,
                                                                   draftTerms: context.draftTerms)) {
                logLine("cleanup \(why.rawValue) (\(result.count) of \(trimmed.count) chars)")
                return .rejected
            }
            // Whatever fillers the model left in, take out deterministically. The 0.6b also leaves
            // closed-class self-corrections in ("Tuesday, no, Wednesday"); never on the coding path.
            let stripped = Self.stripFillers(result, repeats: corrections ? .cautious : .off)
            return .ok(lowTouch ? stripped : Self.applySelfCorrections(stripped))
        } catch is DeadlineExceeded {
            return .deadline
        } catch {
            return .failed(error)
        }
    }

    private struct DeadlineExceeded: Error {}

    // The `/no_think` switch, on its own LINE at the end of the last user message. Internal so
    // `--self-check` can assert the placement; see `complete` for the measurements.
    static func withThinkingOff(_ messages: [[String: String]], model: String) -> [[String: String]] {
        guard model.lowercased().contains("qwen3"),
              let last = messages.indices.last, messages[last]["role"] == "user"
        else { return messages }
        var messages = messages
        messages[last]["content"] = (messages[last]["content"] ?? "") + "\n/no_think"
        return messages
    }

    // One careful-model attempt; rules ship if it fails.
    private func carefulPass(endpoint: Endpoint, model: String, trimmed: String, context: AppContext,
                             lowTouch: Bool, words: Int, corrections: Bool) async -> (text: String, provider: String) {
        // Careful budget plus a cold-load allowance: LocalEngine holds one resident model, so the
        // careful model swaps the fast one out and pays its load plus a full prefill.
        let outcome = await attempt(endpoint: endpoint, model: model, trimmed: trimmed,
                                    context: context, lowTouch: lowTouch,
                                    deadline: Self.deadlineMs(words: words, careful: true) + 6000)
        // Re-warm: without this the next ordinary dictation pays the fast model's reload and misses
        // its deadline.
        Task { await self.warmUp() }
        switch outcome {
        case .ok(let text):
            logLine("careful model cleaned it")
            return (text, endpoint.name)
        case .rejected:
            logLine("careful model rejected too; using rules")
        case .deadline:
            logLine("careful model exceeded its deadline; using rules")
        case .failed(let error):
            logLine("careful model failed (\(error)); using rules")
        }
        return (Self.ruleClean(trimmed, corrections: corrections), "rules")
    }

    // Fast cleans a long dictation a few sentences at a time on the model that is already loaded.
    // Swapping in the careful model cost a median 4.0 s over 62 real dictations of 40 words and up.
    private func inPieces(_ text: String, endpoint: Endpoint, model: String, context: AppContext,
                          lowTouch: Bool, corrections: Bool) async -> String {
        var out: [String] = []
        var modelIsUp = true
        let started = Date()
        for piece in Self.pieces(text) {
            let words = piece.split(whereSeparator: \.isWhitespace).count
            var result = Self.ruleClean(piece, corrections: corrections)
            // Five seconds for the whole text, then rules for what is left.
            if modelIsUp, words > Self.verbatimWords, Date().timeIntervalSince(started) < 5 {
                switch await attempt(endpoint: endpoint, model: model, trimmed: piece, context: context,
                                     lowTouch: lowTouch, deadline: Self.deadlineMs(words: words)) {
                case .ok(let cleaned):
                    // Stricter than the guards, because rules on one piece cost nothing: the small
                    // model drops clauses that are too short for a ratio to see.
                    if !Self.dropsAnyContent(cleaned, raw: result) { result = cleaned }
                case .rejected: break
                // The abandoned generation still holds the model, so the next piece would wait too.
                case .deadline:
                    logLine("a piece missed its deadline; using rules for the rest")
                    modelIsUp = false
                case .failed(let error):
                    logLine("LLM cleanup failed (\(error)); using rules for the rest")
                    resolved = nil
                    modelIsUp = false
                }
            }
            out.append(result)
        }
        // No model saw the whole text, so the rules that need all of it run here.
        let joined = Self.joined(out)
        return Self.bulleted(Self.numberedList(corrections ? Self.applySelfCorrections(joined) : joined))
    }

    // A piece the model made into a list keeps its own lines.
    static func joined(_ pieces: [String]) -> String {
        pieces.reduce("") { text, piece in
            if text.isEmpty { return piece }
            let afterList = text.split(separator: "\n").last?.hasPrefix("- ") == true
            return text + (afterList || piece.contains("\n") ? "\n" : " ") + piece
        }
    }

    // Whole sentences, grouped up to 30 words. A longer sentence is a piece of its own.
    static func pieces(_ text: String) -> [String] {
        var pieces: [String] = []
        var count = 0
        for sentence in text.replacingOccurrences(of: "(?<=[.!?])\\s+", with: "\n", options: .regularExpression)
            .split(separator: "\n").map(String.init) {
            let words = sentence.split(whereSeparator: \.isWhitespace).count
            if let last = pieces.last, count + words <= 30 {
                pieces[pieces.count - 1] = last + " " + sentence
                count += words
            } else {
                pieces.append(sentence)
                count = words
            }
        }
        return pieces
    }

    // At or above this many spoken words, Fast cleans in pieces. 12% of 500 real dictations.
    static let splitWords = 40

    // At or below this many spoken words the model is skipped; see the comment in `cleaned`.
    static let verbatimWords = 8

    // Cleanup's share of the latency budget; missing it ships ruleClean, so the budget is a guarantee
    // rather than an average. It scales with the transcript because a flat one is wrong both ways:
    // on qwen3-0.6b twelve words clean in 0.20s and 240 words in 1.51s, so a flat 450ms sent every
    // long dictation to the rules path. Fast's base is 900ms and not 400 because real cleanup runs
    // 280-729ms — a 400ms floor sat inside that spread and coin-flipped, four misses in five minutes
    // by 14-47ms each. Accurate carries the same headroom over a model several times the size
    // (qwen3-4b-2507 ~0.6s warm vs qwen3-0.6b ~0.2s), so both bases move together. The caps are
    // backstops for a pathological transcript, not tuned numbers.
    static func deadlineMs(words: Int, careful: Bool = false) -> UInt64 {
        careful
            ? min(6000, 2000 + 15 * UInt64(max(0, words)))
            : min(2500, 900 + 6 * UInt64(max(0, words)))
    }

    // Races `body` against the deadline and returns at whichever comes first. Not a task group: a
    // group waits for every child, and an on-device generation cannot be cancelled (see
    // `LocalEngine.complete`), so a slow one held the result until it finished. The loser is
    // cancelled, which stops an HTTP request; an on-device generation runs on and is dropped.
    private static func beforeDeadline<T>(ms: UInt64,
                                          _ body: @escaping () async throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            let once = ResumeOnce(continuation)
            let timer = Task {
                try await Task.sleep(nanoseconds: ms * 1_000_000)
                once.resume(with: .failure(DeadlineExceeded()))
            }
            let work = Task {
                do { once.resume(with: .success(try await body())) }
                catch { once.resume(with: .failure(error)) }
                timer.cancel()
            }
            Task {
                if (try? await timer.value) != nil { work.cancel() }
            }
        }
    }

    private final class ResumeOnce<T>: @unchecked Sendable {
        private let lock = NSLock()
        private var continuation: CheckedContinuation<T, Error>?

        init(_ continuation: CheckedContinuation<T, Error>) { self.continuation = continuation }

        func resume(with result: Result<T, Error>) {
            lock.lock()
            let pending = continuation
            continuation = nil
            lock.unlock()
            pending?.resume(with: result)
        }
    }

    // Called as a dictation starts: if the model was freed while idle, loading it now overlaps the
    // load with the speaking instead of spending the cleanup deadline on it. Only the prefix the last
    // dictation used: a short dictation released mid-warm waits for every warm queued ahead of it.
    func prepare() async {
        guard let resolved, resolved.endpoint.isInProcess else { return }
        if await LocalEngine.shared.loadedModel == resolved.model {
            await LocalEngine.shared.keepLoaded()
        } else {
            await warmUp(prefixes: [lastLowTouch])
        }
    }

    // Resolves the endpoint and fires a tiny completion so the model loads and both prompt prefixes
    // enter the KV cache at launch instead of on the first dictation.
    func warmUp() async {
        await warmUp(prefixes: [!lastLowTouch, lastLowTouch])
    }

    private func warmUp(prefixes: [Bool]) async {
        // Build the English word list now rather than inside the first dictation's deadline.
        _ = Self.englishWords
        if resolutionIsStale { resolved = nil }
        if resolved == nil { resolved = await resolveEndpoint() }
        guard let (endpoint, model, _) = resolved else { return }
        // No deadline here: this call is the one that loads the model. Only the resolved model —
        // LocalEngine holds ONE resident model, so warming the careful one would swap it back out and
        // hand the first real dictation a cold load. It also keeps ONE cached prompt sequence, so of
        // these warms only the last survives, and that is the prefix the last dictation used (lowTouch
        // before any). A fixed lowTouch-last order cost every general dictation after a warm-up
        // +330-420ms (measured 404-635ms vs 66-241ms), and 234 of 252 real dictations were general.
        for lowTouch in prefixes {
            var messages = Self.staticPrefix(vocabulary: settings.vocabulary, lowTouch: lowTouch)
            messages.append(["role": "user", "content": "App: Notes (general)\nTranscript: ok"])
            _ = try? await complete(endpoint: endpoint, model: model, messages: messages)
        }
        logLine("warmed up \(endpoint.name) / \(model)")
    }

    // MARK: - Endpoint resolution

    private func resolveEndpoint() async -> (Endpoint, String, AppSettings.Cleanup)? {
        let mode = settings.cleanup
        for endpoint in Self.endpoints {
            if let model = await firstModel(at: endpoint, for: mode) { return (endpoint, model, mode) }
        }
        return nil
    }

    private func models(at endpoint: Endpoint) async -> [String]? {
        if endpoint.isInProcess {
            let installed = LocalEngine.installedModels().map(\.id)
            return installed.isEmpty ? nil : installed
        }
        guard let url = URL(string: endpoint.baseURL + "/models") else { return nil }
        let request = URLRequest(url: url, timeoutInterval: 2)
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let models = json["data"] as? [[String: Any]] else { return nil }
        return models.compactMap { $0["id"] as? String }
    }

    // Auto-pick an instruct chat model sized by the mode. With the deadline, this is the whole
    // mechanical content of Fast vs Accurate.
    private func firstModel(at endpoint: Endpoint, for mode: AppSettings.Cleanup) async -> String? {
        guard let ids = await models(at: endpoint) else { return nil }
        return Self.pick(from: ids, for: mode)
    }

    // Shared with `accurateNeedsModel` so what is offered to download and what would resolve cannot
    // drift apart.
    static func pick(from ids: [String], for mode: AppSettings.Cleanup) -> String? {
        let chatIDs = ids.filter {
            let id = $0.lowercased()
            // Reasoning variants burn seconds thinking before every dictation. Small models stay
            // eligible — looksTruncated() catches the ones that summarize instead of cleaning.
            return !id.contains("embed") && !id.contains("whisper")
                && !id.contains("thinking") && !id.contains("reason") && !id.contains("-r1")
        }
        for family in mode == .fast ? Self.smallFamilies + Self.carefulFamilies : Self.carefulFamilies {
            if let match = chatIDs.first(where: { $0.lowercased().contains(family) }) { return match }
        }
        return chatIDs.first
    }

    // Accurate is on screen with nothing behind it: it would land on the model Fast already uses.
    // Not a crash — `pick` falls through — which is the invisible failure this makes visible.
    static var accurateNeedsModel: Bool {
        let ids = LocalEngine.installedModels().map(\.id)
        return !ids.isEmpty && pick(from: ids, for: .accurate) == pick(from: ids, for: .fast)
    }

    // Fast, smallest first. qwen3-0.6b (bench/results.md): 0.38s median, 0/25 over budget, paid for
    // by rewording long agent-prompt cases often enough that the low-touch guard fires.
    private static let smallFamilies = ["qwen3-0.6b", "qwen3-1.7b", "llama-3.2-1b", "gemma-3-1b"]

    // Accurate, and Fast's fallback when the machine has no small model. qwen3-4b-2507 ≈ 0.6s warm
    // and matches gpt-oss-20b (~2-3s) on quality, so it leads. Every size that matters is named
    // BEFORE the family containing it: a generic "qwen" matches the 0.6b, which silently collapses
    // Accurate onto Fast. Qwen3.5's DeltaNet runs ~14x slower on llama.cpp Metal.
    private static let carefulFamilies =
        ["qwen3-4b-2507", "qwen3-4b", "gpt-oss", "ministral", "qwen3-1.7b",
         "qwen", "llama", "mistral", "gemma"]

    // True when some provider answers with a usable model, so the UI can say so before asking.
    func hasModel() async -> Bool {
        if resolved == nil { resolved = await resolveEndpoint() }
        return resolved != nil
    }

    // Dictionary terms for a topic (e.g. "Kubernetes and cloud infra"). [] if no provider is reachable.
    func generateTerms(topic: String) async -> [String] {
        if resolved == nil { resolved = await resolveEndpoint() }
        guard let (endpoint, model, _) = resolved else { return [] }
        let messages: [[String: String]] = [
            ["role": "system", "content": "You output vocabulary lists for a dictation app's custom dictionary. Respond with ONLY a comma-separated list of terms — product names, tools, jargon, acronyms — with their canonical spelling and capitalization. No explanations, no numbering."],
            ["role": "user", "content": "List 30 technical terms, product names, and jargon someone would say while working with: \(topic)"],
        ]
        guard let output = try? await complete(endpoint: endpoint, model: model, messages: messages) else {
            resolved = nil
            return []
        }
        let cleaned = Self.sanitize(output, fallback: "")
        var seen = Set<String>()
        return cleaned
            .split(whereSeparator: { $0 == "," || $0.isNewline })
            .map { $0.trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: ".")) }
            .filter { !$0.isEmpty && $0.count <= 40 && seen.insert($0.lowercased()).inserted }
    }

    // MARK: - Chat call

    // A short answer from the model cleanup uses, for judgments outside cleanup. Nil without one.
    func ask(system: String, _ user: String) async -> String? {
        if resolutionIsStale || resolved == nil { resolved = await resolveEndpoint() }
        guard let (endpoint, model, _) = resolved else { return nil }
        return try? await complete(endpoint: endpoint, model: model,
                                   messages: [["role": "system", "content": system], ["role": "user", "content": user]])
    }

    private func complete(endpoint: Endpoint, model: String, messages: [[String: String]]) async throws -> String {
        // Qwen3 is a hybrid reasoner and the MLX runtimes ignore reasoning_effort and
        // chat_template_kwargs. Measured on qwen3-0.6b: without /no_think it burns ~1400 reasoning
        // tokens and 8s per dictation; with it, 1 token and 0.2s. Last message only, so the cached
        // prefix survives.
        //
        // On its OWN LINE, and that is not cosmetic: appended with a space it lands inside
        // "Transcript: <words>", and the low-touch path copies every spoken word out. Measured over 15
        // short terminal dictations: 10 of 15 wrong glued, 0 of 15 on its own line, same latency
        // (134ms vs 141ms). Adding a coding demonstration does not fix it (9 of 15 still bad).
        // Applied before the transport split, so both transports send the same prompt.
        let messages = Self.withThinkingOff(messages, model: model)

        if endpoint.isInProcess {
            return try await LocalEngine.shared.complete(id: model, messages: messages)
        }

        guard let url = URL(string: endpoint.baseURL + "/chat/completions") else {
            throw URLError(.badURL)
        }
        // Generous timeout: LM Studio JIT-loads big models on the first call (~20s cold).
        var request = URLRequest(url: url, timeoutInterval: 30)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")

        // Ignored by the MLX runtimes, honoured by the ones that support them (gpt-oss).
        let body: [String: Any] = [
            "model": model,
            "temperature": 0.2,
            "max_tokens": 2048,
            "messages": messages,
            "reasoning_effort": "low",
            "chat_template_kwargs": ["enable_thinking": false],
        ]
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            throw URLError(.badServerResponse)
        }
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choices = json["choices"] as? [[String: Any]],
              let message = choices.first?["message"] as? [String: Any] else {
            throw URLError(.cannotParseResponse)
        }
        let content = message["content"] as? String ?? ""
        guard content.isEmpty else { return content }
        // A /no_think turn can emit an empty think block, after which the server files the answer
        // under reasoning_content and leaves content empty (measured on qwen3-1.7b: a perfectly
        // cleaned transcript thrown away). A real reasoning trace is rejected by the length guard.
        return message["reasoning_content"] as? String ?? ""
    }
}
