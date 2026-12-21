using System.ComponentModel;
using System.Diagnostics;
using System.Globalization;
using System.IO;
using System.IO.Compression;
using System.Net.Http;
using System.Reflection;
using System.Security.Cryptography;
using System.Text.Json;

namespace BisprBlow;

public enum UpdateStage { None, Downloading, Ready }

// Asks GitHub at launch and every few hours whether a newer release exists and fetches it in the
// background and installs it on quit. The zip lands in %LOCALAPPDATA%\BisprBlow\update, is checked
// against the SHA-256 the release lists, and is unpacked to update\<version>. "Relaunch to update"
// then restarts into it; otherwise quitting installs it. The install is apply.ps1, because a running exe
// and its DLLs cannot be overwritten: it waits for this process to exit, copies the staged folder over
// the install folder, and starts the app again when asked to. Models and settings live under
// %LOCALAPPDATA% and %APPDATA%, never in the install folder, and the copy deletes nothing.
//
// When it cannot install (no digest, a bad download, an install folder it cannot write such as Program
// Files) the button opens the release page instead.
//
// Every failure is silence. Offline is the normal case for this app, and an app whose pitch is that
// nothing leaves your machine cannot answer a dropped connection with an error.
public sealed class UpdateChecker : INotifyPropertyChanged
{
    public static readonly UpdateChecker Shared = new();

    public event PropertyChangedEventHandler? PropertyChanged;

    void Notify(string name) => PropertyChanged?.Invoke(this, new PropertyChangedEventArgs(name));

    // Set only while it is genuinely newer than this build, so the banner's existence *is* the
    // answer and no view has to compare anything.
    string? latest;
    public string? Latest { get => latest; private set { latest = value; Notify(nameof(Latest)); } }

    // The zip's link and its SHA-256 as the release listing gives them. Set before `Latest`.
    public string? DownloadUrl { get; private set; }
    public byte[]? Digest { get; private set; }
    long size;
    // The version `Latest` was compared against, which a staged build must also beat.
    string against = "";

    UpdateStage stage;
    public UpdateStage Stage { get => stage; private set { stage = value; Notify(nameof(Stage)); } }

    int percent;
    public int Percent { get => percent; private set { percent = value; Notify(nameof(Percent)); } }

    // The version unpacked in `staged`, which can trail `Latest` if a newer release lands meanwhile.
    public string? StagedVersion { get; private set; }
    string? staged;
    Task? staging;
    bool applying;

    public static readonly Uri ReleasePage = new("https://github.com/khicken/bispr-blow/releases/latest");
    static readonly Uri Api = new("https://api.github.com/repos/khicken/bispr-blow/releases/latest");
    const string ZipName = "BisprBlow-Windows.zip";
    const string Exe = "BisprBlow.exe";
    public static readonly string Folder = Path.Combine(AppPaths.Local, "update");
    // Without the trailing separator: `"C:\a b\"` reads as an escaped quote to powershell.exe and robocopy.
    static string InstallDir => Path.TrimEndingDirectorySeparator(System.AppContext.BaseDirectory);

    // What build.ps1 stamped from the tag the build sits on, minus the "+commit" the SDK appends. A binary
    // with no version is never behind anything.
    public static string? Current =>
        typeof(UpdateChecker).Assembly.GetCustomAttribute<AssemblyInformationalVersionAttribute>()
            ?.InformationalVersion.Split('+')[0] is { Length: > 0 } version ? version : null;

    // The scheduled check (the caller honours the setting) and the tray item. The download runs on without
    // being awaited; `Stage` reports it.
    public async Task CheckAndStageAsync()
    {
        if (Current is not { } current) return;
        await CheckAsync(current);
        _ = StageAsync();
    }

    // Takes the version to compare so `--update-check <version>` can drive the real request: a build has
    // the version of its own tag, so otherwise this path could only be exercised by cutting a second release.
    public async Task CheckAsync(string current)
    {
        try
        {
            using var request = new HttpRequestMessage(HttpMethod.Get, Api);
            request.Headers.Add("Accept", "application/vnd.github+json");
            // GitHub refuses a request with no User-Agent.
            request.Headers.Add("User-Agent", "BisprBlow");
            using var response = await CloudClient.Http.SendAsync(request);
            if (!response.IsSuccessStatusCode) return;
            using var json = JsonDocument.Parse(await response.Content.ReadAsStringAsync());
            if (json.RootElement.GetProperty("tag_name").GetString() is not { } tag || !IsNewer(tag, current)) return;
            // The mac job publishes the release before the windows job attaches the zip, and a release
            // from before the Windows app has none at all. No zip means nothing to install yet.
            var asset = json.RootElement.GetProperty("assets").EnumerateArray()
                .FirstOrDefault(a => a.GetProperty("name").GetString() == ZipName);
            if (asset.ValueKind != JsonValueKind.Object) return;
            DownloadUrl = asset.GetProperty("browser_download_url").GetString();
            Digest = asset.TryGetProperty("digest", out var digest) && digest.ValueKind == JsonValueKind.String
                ? ParseDigest(digest.GetString()) : null;
            size = asset.TryGetProperty("size", out var bytes) && bytes.TryGetInt64(out var n) ? n : 0;
            against = current;
            Latest = Number(tag);
            Log.Line($"update: {current} -> {Latest} available");
        }
        catch (Exception e) when (e is HttpRequestException or TaskCanceledException or JsonException
                                      or KeyNotFoundException or InvalidOperationException) { }
    }

    // Downloads, verifies and unpacks `Latest`, once: a second call while one runs gets the same task.
    // Called from the UI thread (or the CLI's only thread), so the fields need no lock.
    public Task StageAsync()
    {
        if (staging is { IsCompleted: false }) return staging;
        if (Latest is not { } version || DownloadUrl is not { } url) return Task.CompletedTask;
        // A newer one waits for the next launch: fetching it now would delete the one ready to install.
        if (Stage == UpdateStage.Ready) return Task.CompletedTask;
        if (Digest is not { } digest)
        {
            Log.Line("update: the release lists no digest for the zip, not downloading");
            return Task.CompletedTask;
        }
        if (!InstallIsWritable())
        {
            Log.Line($"update: cannot write to {InstallDir}, not downloading");
            return Task.CompletedTask;
        }
        Percent = 0;
        Stage = UpdateStage.Downloading;
        return staging = Task.Run(() => DownloadAsync(version, url, digest));
    }

    async Task DownloadAsync(string version, string url, byte[] digest)
    {
        var target = Path.Combine(Folder, version);
        var zip = Path.Combine(Folder, ZipName);
        var incoming = target + ".incoming";
        try
        {
            // Anything else here is a partial file or an older version's folder; a whole folder for this
            // version is one a crash or a failed install left behind, and is still good.
            Directory.CreateDirectory(Folder);
            foreach (var dir in Directory.GetDirectories(Folder).Where(d => Path.GetFileName(d) != version))
                try { Directory.Delete(dir, true); } catch (Exception e) when (e is IOException or UnauthorizedAccessException) { }
            if (File.Exists(zip)) File.Delete(zip);
            if (Fits(target, version)) { MarkReady(version, target); return; }
            if (Directory.Exists(target)) Directory.Delete(target, true);

            // A connection that stops sending is cancelled after a minute without a byte, not waited on forever.
            using var stalled = new CancellationTokenSource(Stall);
            await ModelDownloader.FetchAsync(url, zip, got =>
            {
                stalled.CancelAfter(Stall);
                var now = size > 0 ? (int)Math.Min(99, got * 100 / size) : 0;
                if (now != Percent) Percent = now;
            }, stalled.Token);
            byte[] hash;
            await using (var file = File.OpenRead(zip)) hash = await SHA256.HashDataAsync(file);
            if (!hash.AsSpan().SequenceEqual(digest))
            {
                Log.Line($"update: {version} does not match the release's digest, discarded");
                return;
            }
            // Throws on an entry that would land outside `incoming` (zip slip).
            ZipFile.ExtractToDirectory(zip, incoming);
            if (!Fits(incoming, version))
            {
                Log.Line($"update: {version} has no {Exe} at the zip root, or it reports another version, discarded");
                return;
            }
            // The rename is what marks it whole, so a crash mid-unpack never looks ready.
            Directory.Move(incoming, target);
            MarkReady(version, target);
        }
        catch (Exception e) when (e is HttpRequestException or IOException or InvalidOperationException
                                      or UnauthorizedAccessException or InvalidDataException or OperationCanceledException)
        {
            Log.Line($"update: staging {version} failed: {e.Message}");
        }
        finally
        {
            try { File.Delete(zip); } catch (Exception e) when (e is IOException or UnauthorizedAccessException) { }
            try { if (Directory.Exists(incoming)) Directory.Delete(incoming, true); }
            catch (Exception e) when (e is IOException or UnauthorizedAccessException) { }
            if (Stage == UpdateStage.Downloading) Stage = UpdateStage.None;
        }
    }

    static readonly TimeSpan Stall = TimeSpan.FromSeconds(60);

    // The exe must say it is the release it came from and be newer than this one. A build stamped below
    // its tag would otherwise install, still read as behind, and download itself again on every launch.
    bool Fits(string dir, string version)
    {
        var exe = Path.Combine(dir, Exe);
        return File.Exists(exe) && BuildMatches(FileVersionInfo.GetVersionInfo(exe).ProductVersion, version, against);
    }

    internal static bool BuildMatches(string? productVersion, string version, string current) =>
        productVersion?.Split('+')[0] is { Length: > 0 } built && Number(built) == version && IsNewer(built, current);

    void MarkReady(string version, string path)
    {
        staged = path;
        StagedVersion = version;
        Stage = UpdateStage.Ready;
        Log.Line($"update: {version} staged in {path}");
    }

    static bool InstallIsWritable()
    {
        var probe = Path.Combine(InstallDir, $".write-test-{Guid.NewGuid():N}");
        try
        {
            File.WriteAllText(probe, "");
            File.Delete(probe);
            return true;
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { return false; }
    }

    // Starts apply.ps1 for the staged update; the caller then quits. False when nothing is staged, it is
    // already started, or PowerShell would not start, and then the app must not quit for it. With
    // `relaunch` it waits up to 3 s for the script's first line, because a policy that blocks scripts
    // still starts powershell.exe, and quitting then would leave the user with no app. On quit there is
    // nothing better to do than try.
    public bool Apply(bool relaunch)
    {
        if (Stage != UpdateStage.Ready || staged is null || applying) return false;
        var script = Path.Combine(Folder, "apply.ps1");
        var started = Path.Combine(Folder, "started");
        try
        {
            File.Delete(started);
            File.WriteAllText(script, Script);
            var start = new ProcessStartInfo(Path.Combine(Environment.SystemDirectory, "WindowsPowerShell", "v1.0", "powershell.exe"))
            {
                UseShellExecute = false,
                CreateNoWindow = true,
                WorkingDirectory = Folder,
            };
            foreach (var arg in ScriptArguments(script, Environment.ProcessId, staged, InstallDir, relaunch))
                start.ArgumentList.Add(arg);
            using var process = Process.Start(start)!;
            if (relaunch && !Appears(started))
            {
                try { process.Kill(); } catch (Exception e) when (e is InvalidOperationException or Win32Exception) { }
                Log.Line("update: the install script did not start, so the app stays open");
                Stage = UpdateStage.None;
                return false;
            }
            applying = true;
            Log.Line($"update: installing {StagedVersion} on exit{(relaunch ? ", then relaunching" : "")}");
            return true;
        }
        catch (Exception e) when (e is Win32Exception or IOException or UnauthorizedAccessException)
        {
            Log.Line($"update: could not start the install: {e.Message}");
            return false;
        }
    }

    static bool Appears(string path)
    {
        for (var i = 0; i < 30 && !File.Exists(path); i++) Thread.Sleep(100);
        return File.Exists(path);
    }

    // ArgumentList quotes each element for the command line, so a path with spaces stays one argument.
    internal static List<string> ScriptArguments(string script, int pid, string staging, string install, bool relaunch) =>
    [
        "-NoProfile", "-ExecutionPolicy", "Bypass", "-WindowStyle", "Hidden", "-File", script,
        "-AppPid", pid.ToString(CultureInfo.InvariantCulture),
        "-Staging", Path.TrimEndingDirectorySeparator(staging),
        "-Install", Path.TrimEndingDirectorySeparator(install),
        "-Relaunch", relaunch ? "1" : "0",
    ];

    // ASCII only: Windows PowerShell reads a BOM-less script in the system code page. Its first line is
    // the sign `Apply` waits for. It holds the app's single-instance mutex through the copy, so a launch
    // meanwhile exits as a second copy. The install is backed up, then the update is copied with the exe
    // and its main DLL last, so a copy that stops part way still has the old exe and version. Any failed
    // pass restores the backup and keeps the staged copy for the next quit. Robocopy into the install
    // folder never uses /MIR, so it deletes nothing; exit codes under 8 are success.
    const string Script = """
        param([int]$AppPid, [string]$Staging, [string]$Install, [int]$Relaunch)
        Set-Content -LiteralPath (Join-Path $PSScriptRoot 'started') -Value ''
        $log = Join-Path $PSScriptRoot 'update.log'
        $backup = Join-Path $PSScriptRoot 'backup'
        $robocopy = "$env:SystemRoot\System32\robocopy.exe"
        function Say([string]$text) { Add-Content -LiteralPath $log -Value ((Get-Date -Format 'yyyy-MM-dd HH:mm:ss') + ' ' + $text) }
        function Robo { & $robocopy @args /R:10 /W:1 /NP /NFL /NDL /NJH /NJS | Out-Null; $LASTEXITCODE }
        function Launch { if ($Relaunch -ne 0) { Start-Process -FilePath (Join-Path $Install 'BisprBlow.exe') -WorkingDirectory $Install } }
        Say "waiting for $AppPid to quit, then $Staging -> $Install"
        Wait-Process -Id $AppPid -Timeout 30 -ErrorAction SilentlyContinue
        if (Get-Process -Id $AppPid -ErrorAction SilentlyContinue) { Say 'the app is still running, nothing copied'; Launch; exit 1 }
        $mutex = New-Object System.Threading.Mutex($false, 'Local\com.bisprblow.app')
        try { $owned = $mutex.WaitOne(30000) }
        catch { $owned = ($_.Exception -is [System.Threading.AbandonedMutexException]) -or ($_.Exception.InnerException -is [System.Threading.AbandonedMutexException]) }
        if (-not $owned) { Say 'another copy of the app is running, nothing copied'; exit 1 }
        $code = Robo $Install $backup /MIR /XD models
        if ($code -ge 8) { Say "backup failed (robocopy $code), nothing copied" }
        else {
            $code = Robo $Staging $Install /E /XF BisprBlow.exe BisprBlow.dll
            if ($code -lt 8) { $code = Robo $Staging $Install BisprBlow.exe BisprBlow.dll }
            if ($code -lt 8) {
                Say "copied (robocopy $code)"
                # The version Windows lists under installed apps, when the installer put this copy there.
                $listed = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\{6A0C7F0E-5B0B-4E0B-9C1D-7B1A5B0E2F31}_is1'
                if (Test-Path -LiteralPath $listed) { Set-ItemProperty -LiteralPath $listed -Name DisplayVersion -Value (Split-Path -Leaf $Staging) }
                Remove-Item -LiteralPath $Staging -Recurse -Force -ErrorAction SilentlyContinue
                Remove-Item -LiteralPath $backup -Recurse -Force -ErrorAction SilentlyContinue
            } else {
                $back = Robo $backup $Install /E
                Say "copy failed (robocopy $code), restored the backup (robocopy $back), staged copy kept"
            }
        }
        $mutex.ReleaseMutex()
        $mutex.Dispose()
        Launch
        """;

    // "sha256:<64 hex>" as GitHub lists an asset's digest. Anything else is no digest.
    internal static byte[]? ParseDigest(string? text)
    {
        const string prefix = "sha256:";
        if (text is null || !text.StartsWith(prefix, StringComparison.OrdinalIgnoreCase) || text.Length != prefix.Length + 64)
            return null;
        try { return Convert.FromHexString(text.AsSpan(prefix.Length)); }
        catch (FormatException) { return null; }
    }

    public void OpenRelease()
    {
        try { Process.Start(new ProcessStartInfo(ReleasePage.AbsoluteUri) { UseShellExecute = true }); }
        catch (Win32Exception) { }
    }

    // Numerically per component, so 0.10.0 beats 0.9.0 — a string compare gets that backwards, and
    // the first release past .9 is exactly when nobody would be looking. Anything unparseable
    // compares as not newer: a tag we do not understand is not worth nagging about.
    public static bool IsNewer(string latest, string current)
    {
        static int[]? Parts(string text)
        {
            var fields = Number(text).Split('.');
            var numbers = new int[fields.Length];
            for (var i = 0; i < fields.Length; i++)
                if (!int.TryParse(fields[i], NumberStyles.None, CultureInfo.InvariantCulture, out numbers[i])) return null;
            return numbers;
        }
        if (Parts(latest) is not { } now || Parts(current) is not { } old) return false;
        for (var i = 0; i < Math.Max(now.Length, old.Length); i++)
        {
            var (a, b) = (i < now.Length ? now[i] : 0, i < old.Length ? old[i] : 0);
            if (a != b) return a > b;
        }
        return false;
    }

    // "v0.2.0" and "0.2.0" are the same release; the tag carries the v and the assembly version cannot.
    public static string Number(string tag) => tag.StartsWith('v') ? tag[1..] : tag;
}
