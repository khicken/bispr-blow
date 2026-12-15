import AppKit
import AVFoundation
import Combine
import SwiftUI

// Runs one async call to completion from a synchronous CLI entry point. `Task.detached` and not
// `Task`: `main()` on a `@main` type is MainActor-isolated, so a plain `Task` inherits that isolation
// and can only run when the main thread yields — which the semaphore never lets it do. It deadlocks
// outright and presents as a hung model with no log output.
final class ResultBox<V>: @unchecked Sendable { var value: V? }

func awaitSync<T: Sendable>(_ body: @escaping @Sendable () async -> T) -> T {
    let box = ResultBox<T>()
    let done = DispatchSemaphore(value: 0)
    Task.detached { box.value = await body(); done.signal() }
    done.wait()
    return box.value!
}

@main
enum Main {
    static func main() {
        if CommandLine.arguments.contains("--self-check") {
            SelfCheck.run()
            return
        }
        // Records call notes for 20 seconds and prints the transcript. Play a video or speak during it.
        // Launch with `open -n BisprBlow.app --args --notes-check` so Screen Recording trusts it.
        if CommandLine.arguments.contains("--notes-check") {
            let notes = NoteTaker()
            guard awaitSync({ await notes.start() }) else { logLine("notes-check: start failed"); exit(1) }
            Thread.sleep(forTimeInterval: 20)
            let file = awaitSync { await notes.stop() }
            logLine("notes-check: \(file.flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? "no file")")
            return
        }
        // Six seconds of annotate wherever the pointer is, then logs the markdown with its crops and
        // element names. Launched the same way as --notes-check.
        if CommandLine.arguments.contains("--annotate-check") {
            MainActor.assumeIsolated {
                let annotator = Annotator()
                guard annotator.start() else { logLine("annotate-check: no screen recording"); exit(1) }
                let from = Date()
                RunLoop.main.run(until: Date().addingTimeInterval(6))
                annotator.add("check", from: from, to: Date(), place: "")
                var md: String??
                Task { md = await annotator.finish(cleaner: LLMCleaner()) }
                while md == nil { RunLoop.main.run(until: Date().addingTimeInterval(0.2)) }
                for line in (md! ?? "nothing").split(separator: "\n") { logLine("annotate-check: \(line)") }
            }
            return
        }
        // Drives the real `AudioRecorder` for two seconds and reports what arrived. A dictation
        // needs the keyboard, so before this the capture path could only be tested by asking the
        // user — which is how an input-only mic capturing nothing shipped twice. Exercises the
        // selected device, so run it after changing the mic in Settings.
        if CommandLine.arguments.contains("--mic-check") {
            let recorder = AudioRecorder()
            print("device: \(AudioRecorder.currentInputDeviceName())")
            do {
                let started = Date()
                try recorder.start()
                print("startup: \(Int(Date().timeIntervalSince(started) * 1000))ms")
            } catch {
                print("FAIL — start threw: \(error.localizedDescription)")
                exit(1)
            }
            RunLoop.main.run(until: Date().addingTimeInterval(2))
            let frames = recorder.capturedFrames
            recorder.stop()
            print("frames: \(frames)")
            print(frames > 0 ? "PASS — see the `audio` line in the log for level"
                             : "FAIL — no audio captured")
            exit(frames > 0 ? 0 : 1)
        }
        // WAV files through the real `Transcriber` (feed, then finish), one JSON line each in
        // bench/asr's runner format, so the shipped path is benched rather than a copy of it. On a
        // RunLoop, not `awaitSync`: finishing reads the dictionary on the main actor.
        if let flag = CommandLine.arguments.firstIndex(of: "--transcribe") {
            let files = CommandLine.arguments[(flag + 1)...]
            var finished = false
            Task {
                await Parakeet.shared.load()
                guard await Parakeet.shared.isReady else { print("FAIL — Parakeet did not load"); exit(1) }
                let transcriber = Transcriber()
                for path in files {
                    guard let file = try? AVAudioFile(forReading: URL(fileURLWithPath: path)),
                          let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat,
                                                        frameCapacity: AVAudioFrameCount(file.length)),
                          (try? file.read(into: buffer)) != nil
                    else { print("FAIL — cannot read \(path)"); exit(1) }
                    await transcriber.startSession()
                    // In 100ms buffers, as capture delivers them, so the work done during speech
                    // runs during "speech" here too and `ms` is the wait after release.
                    let step = AVAudioFrameCount(buffer.format.sampleRate / 10)
                    for offset in stride(from: 0, to: Int(buffer.frameLength), by: Int(step)) {
                        let slice = AVAudioPCMBuffer(pcmFormat: buffer.format, frameCapacity: step)!
                        slice.frameLength = min(step, buffer.frameLength - AVAudioFrameCount(offset))
                        for channel in 0..<Int(buffer.format.channelCount) {
                            slice.floatChannelData![channel].update(
                                from: buffer.floatChannelData![channel] + offset, count: Int(slice.frameLength))
                        }
                        transcriber.feed(slice)
                        try? await Task.sleep(for: .milliseconds(100))
                    }
                    let start = Date()
                    let text = await transcriber.finishSession()?.text ?? "FAILED"
                    let line: [String: Any] = ["file": (path as NSString).lastPathComponent, "text": text,
                                               "ms": Int(Date().timeIntervalSince(start) * 1000)]
                    print(String(data: try! JSONSerialization.data(withJSONObject: line), encoding: .utf8)!)
                }
                finished = true
            }
            while !finished { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
            return
        }
        // Replays a release transition and measures the pill's drawn position every 8ms. Two
        // attempts at this animation shipped a regression when the only evidence was what the user
        // reported seeing. Same idea as `--mic-check`: make the thing observable first.
        if CommandLine.arguments.contains("--pill-demo") {
            PillDemo.run()
        }
        // Renders every dashboard page in each look to PNG, offscreen, from sample data.
        if Snapshot.active {
            Snapshot.run()
        }
        // bench/bench.py reads the real prompts from here so they can never drift from the app.
        // Both variants, keyed the way the bench selects them: {"default": [...], "lowTouch": [...]}.
        if CommandLine.arguments.contains("--print-prompt") {
            let prompts = [
                "default": LLMCleaner.staticPrefix(vocabulary: AppSettings.shared.vocabulary),
                "lowTouch": LLMCleaner.staticPrefix(vocabulary: AppSettings.shared.vocabulary,
                                                    lowTouch: true),
            ]
            let json = try! JSONSerialization.data(withJSONObject: prompts, options: [.prettyPrinted])
            print(String(data: json, encoding: .utf8)!)
            return
        }
        // The dictionary respeller alone, against the real dictionary, one line of stdin per case.
        // Vocabulary corruption has shipped twice and neither time was reachable from a test: the
        // damage happens after the model, so `--clean` hides it and `--finish` never calls this.
        if CommandLine.arguments.contains("--vocab") {
            let vocab = AppSettings.shared.vocabulary
            while let line = readLine(strippingNewline: true) {
                print(LLMCleaner.applyVocabulary(line, vocabulary: vocab))
            }
            return
        }
        // Everything `clean` does to a model's reply after the call, so bench/bench.py scores the
        // text that would land at the cursor.
        // stdin: {"raw", "cleaned", "lowTouch"?, "draftTerms"?} → stdout: {"text", "lossy", "reworded"}.
        if CommandLine.arguments.contains("--finish") {
            let input = (try? JSONSerialization.jsonObject(
                with: FileHandle.standardInput.readDataToEndOfFile())) as? [String: Any] ?? [:]
            let raw = input["raw"] as? String ?? ""
            let result = LLMCleaner.sanitize(input["cleaned"] as? String ?? "",
                                            fallback: LLMCleaner.ruleClean(raw))
            let lowTouch = input["lowTouch"] as? Bool ?? false
            // The same guard set the app runs, from the same function: these two lists had drifted,
            // and this one never ran `losesContent`, so the bench scored a laxer app than ships.
            let why = LLMCleaner.rejection(
                result, raw: raw, lowTouch: lowTouch,
                allowed: LLMCleaner.allowedTerms(vocabulary: AppSettings.shared.vocabulary,
                                                 draftTerms: input["draftTerms"] as? [String] ?? []))
            let out: [String: Any] = ["lossy": why != nil, "reworded": why == .reworded,
                                      "reason": why?.rawValue ?? NSNull(),
                                      "text": why != nil ? LLMCleaner.ruleClean(raw)
                                                         : LLMCleaner.stripFillers(result, repeats: .cautious)]
            print(String(data: try! JSONSerialization.data(withJSONObject: out), encoding: .utf8)!)
            return
        }
        // The whole cleanup path against a live endpoint — resolution, prompt, guards, escalation.
        // stdin: {"raw", "bundleID"?, "appName"?} → stdout: {"text", "provider"}.
        if CommandLine.arguments.contains("--clean") {
            let input = (try? JSONSerialization.jsonObject(
                with: FileHandle.standardInput.readDataToEndOfFile())) as? [String: Any] ?? [:]
            let context = AppContext(bundleID: input["bundleID"] as? String ?? "com.apple.terminal",
                                     appName: input["appName"] as? String ?? "Terminal",
                                     windowTitle: "")
            let cleaner = LLMCleaner()
            // Warm first, as the app does at launch: a cold model load eats the whole deadline, so
            // without this every long case reports a deadline miss instead of exercising the guards.
            let result: (text: String, provider: String) = awaitSync {
                await cleaner.warmUp()
                return await cleaner.clean(input["raw"] as? String ?? "", context: context)
            }
            let out: [String: Any] = ["text": result.text, "provider": result.provider]
            print(String(data: try! JSONSerialization.data(withJSONObject: out), encoding: .utf8)!)
            return
        }
        // The real releases/latest request and the real comparison, against a version given on the
        // command line. The banner cannot otherwise be seen without cutting a second release.
        if let index = CommandLine.arguments.firstIndex(of: "--update-check") {
            let current = CommandLine.arguments.count > index + 1
                ? CommandLine.arguments[index + 1] : "0.0.0"
            // A RunLoop and not `awaitSync`, which deadlocks here: UpdateChecker is @MainActor, so
            // the work needs the main thread that the semaphore is holding. Same shape as
            // --download-fast. Offline, URLSession gives up on its own and this reports no banner.
            print("current=\(current)")
            Task { @MainActor in
                await UpdateChecker.shared.check(against: current)
                print(UpdateChecker.shared.latest.map { "latest=\($0) — behind, the banner shows" }
                      ?? "up to date (or offline) — no banner")
                exit(0)
            }
            RunLoop.main.run()
            return
        }
        // Whether accounts are switched on, and where they point. Worth a seam because the answer
        // used to depend on a per-user `defaults write`, with nothing printed either way.
        if CommandLine.arguments.contains("--cloud-check") {
            print("ready=\(CloudConfig.ready)")
            print("url=\(CloudConfig.url?.absoluteString ?? "none")")
            print("key=\(CloudConfig.anonKey.isEmpty ? "none" : String(CloudConfig.anonKey.prefix(18)) + "…")")
            print("callback=\(CloudConfig.callbackURL)")
            print("session=\(CloudClient.storedSessionEmail().map { "signed in as \($0)" } ?? "signed out")")
            // Everything above is our own config and cannot tell you the project is unconfigured;
            // these are the probes that can. The tell is PGRST205: a table that exists but denies
            // the anon role answers `[]`, so a missing table and an RLS-denied one look nothing
            // alike. Anon-key GETs only — no session needed, and nothing here mails anybody.
            if let base = CloudConfig.url, CloudConfig.ready {
                // appendingPathComponent percent-encodes a `?`, which folds the query into the
                // table name and answers PGRST205 for a table that exists. Build the URL.
                let get: @Sendable (String, [URLQueryItem]) -> String = { path, query in
                    var components = URLComponents(url: base.appendingPathComponent(path),
                                                   resolvingAgainstBaseURL: false)!
                    if !query.isEmpty { components.queryItems = query }
                    var request = URLRequest(url: components.url!)
                    request.setValue(CloudConfig.anonKey, forHTTPHeaderField: "apikey")
                    let box = DispatchSemaphore(value: 0)
                    var body = "no answer"
                    URLSession.shared.dataTask(with: request) { data, _, _ in
                        if let data { body = String(decoding: data, as: UTF8.self) }
                        box.signal()
                    }.resume()
                    _ = box.wait(timeout: .now() + 10)
                    return body
                }
                let settings = get("auth/v1/settings", [])
                let enabled = ["google", "apple", "github", "email"].filter {
                    settings.contains("\"\($0)\":true")
                }
                print("providers=\(enabled.isEmpty ? "none" : enabled.joined(separator: ","))")
                // The real names, from db/schema.sql. An earlier list said teams and team_members,
                // which this schema has never had, so it reported MISSING for tables nobody will
                // create.
                for table in ["users", "orgs", "org_members", "invites",
                              "dictations", "dictation_texts", "leaderboard"] {
                    let body = get("rest/v1/\(table)", [
                        URLQueryItem(name: "select", value: "*"),
                        URLQueryItem(name: "limit", value: "1"),
                    ])
                    print("table.\(table)=\(body.contains("PGRST205") ? "MISSING" : "present")")
                }
            }
            return
        }
        // Sign-in end to end against the live project, driving the real CloudClient — the same
        // requestCode and signIn the sheet calls. Two invocations rather than one prompting for the
        // code: `--sign-in <email>` mails it, `--sign-in <email> <code>` spends it, since the code
        // arrives out of band. This mails a real person a real code; unlike --cloud-check it is not
        // a probe to run casually.
        if let flag = CommandLine.arguments.firstIndex(of: "--sign-in") {
            let rest = CommandLine.arguments.dropFirst(flag + 1)
            guard let email = rest.first else {
                print("usage: --sign-in <email> [code]")
                exit(2)
            }
            let code = rest.dropFirst().first
            Task { @MainActor in
                let cloud = CloudClient.shared
                do {
                    guard let code else {
                        try await cloud.requestCode(email: email)
                        print("code mailed to \(email) — re-run with it as the second argument")
                        exit(0)
                    }
                    try await cloud.signIn(email: email, code: code)
                    print("session=\(cloud.session?.email ?? "none")")
                    print("org=\(cloud.org.map { "\($0.name) (\($0.role))" } ?? "none")")
                    if cloud.org != nil {
                        let rows = try await cloud.leaderboard(period: "week")
                        print("leaderboard.rows=\(rows.count)")
                    }
                    exit(0)
                } catch {
                    print("failed: \(error.localizedDescription)")
                    exit(1)
                }
            }
            RunLoop.main.run()
            return
        }
        // For build.sh. The real load, not bare downloads: it clears links an installer test left
        // dangling, which a download would otherwise try to write through.
        if CommandLine.arguments.contains("--download-speech") {
            let ok = awaitSync { () -> Bool in
                await Parakeet.shared.load()
                return await Parakeet.shared.isReady
            }
            if !ok { print("FAIL — Parakeet did not load; see the log") }
            exit(ok ? 0 : 1)
        }
        // Drives the real `ModelDownloader` against Hugging Face and prints progress. The installer
        // no longer ships the Accurate weights, so this is the only way anyone gets them — and the
        // path had been read and never once run before this existed.
        if let flag = CommandLine.arguments.firstIndex(where: {
            $0 == "--download-accurate" || $0 == "--download-fast"
        }) {
            let downloader = CommandLine.arguments[flag] == "--download-fast"
                ? ModelDownloader.fast : ModelDownloader.shared
            print("downloading \(downloader.modelName)…")
            downloader.start { print("done"); exit(0) }
            Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { _ in
                if let failure = downloader.failure { print("failed: \(failure)"); exit(1) }
                if let fraction = downloader.fraction {
                    print(String(format: "%.1f%%", fraction * 100))
                    fflush(stdout)
                }
            }
            RunLoop.main.run()
            return
        }
        // Quit the app first: a running app holds its own copy of the dictionary and saves it over
        // whatever this adds.
        if CommandLine.arguments.contains("--import-wispr") {
            guard let words = WisprImport.learnedWords(alongside: AppSettings.shared.vocabulary) else {
                print("could not read \(WisprImport.database.path)")
                exit(1)
            }
            for word in WisprImport.add(words, to: .shared) { print(word) }
            return
        }
        // What a voice command would see in a running app, as JSON to a file. Launch it with
        // `open -n BisprBlow.app --args` so Accessibility trusts it as the app, not as a terminal.
        if let flag = CommandLine.arguments.firstIndex(of: "--dump-elements"), CommandLine.arguments.count > flag + 2 {
            let bundleID = CommandLine.arguments[flag + 1], output = CommandLine.arguments[flag + 2]
            guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first else { exit(1) }
            let started = Date()
            let opened = ScreenElements.openTree(app)
            let elements = ScreenElements.read(app: app)
            if opened { ScreenElements.closeTree(app) }
            let report: [String: Any] = ["trusted": AXIsProcessTrusted(), "ms": Int(Date().timeIntervalSince(started) * 1000),
                                         "labels": elements.map(\.label)]
            try? JSONSerialization.data(withJSONObject: report, options: .prettyPrinted).write(to: URL(fileURLWithPath: output))
            return
        }
        // Every model on disk, one id per line, so bench/bench.py can enumerate the in-process
        // engine the same way it enumerates LM Studio's /models.
        if CommandLine.arguments.contains("--list-models") {
            for model in LocalEngine.installedModels() { print(model.id) }
            return
        }
        // In-process completions for bench/bench.py, which otherwise only speaks HTTP and so cannot
        // measure the engine that replaces it. A LOOP over NDJSON rather than one completion per
        // invocation, and that is the point: a fresh process per case would reload the model every
        // time and report cold-load latency against a warm server. One process, model loaded once.
        // stdin: one {"model", "messages"} per line → stdout: one {"content", "ms"} per line.
        if CommandLine.arguments.contains("--complete") {
            while let line = readLine(strippingNewline: true) {
                guard !line.isEmpty,
                      let request = (try? JSONSerialization.jsonObject(
                        with: Data(line.utf8))) as? [String: Any],
                      let model = request["model"] as? String,
                      let messages = request["messages"] as? [[String: String]]
                else { continue }
                let started = Date()
                var out: [String: Any] = [:]
                let outcome: (String?, String?) = awaitSync {
                    do { return (try await LocalEngine.shared.complete(id: model, messages: messages), nil) }
                    catch { return (nil, "\(error)") }
                }
                if let content = outcome.0 { out["content"] = content }
                if let error = outcome.1 { out["error"] = error }
                out["ms"] = Int(Date().timeIntervalSince(started) * 1000)
                let data = try! JSONSerialization.data(withJSONObject: out)
                print(String(data: data, encoding: .utf8)!)
                fflush(stdout)
            }
            return
        }
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        // Menu-bar app with no Dock icon unless the user asked for one.
        app.setActivationPolicy(AppSettings.shared.showInDock ? .regular : .accessory)
        app.run()
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var controller: DictationController!
    private var pill: RecordingPillController!
    private var toast: ToastController!
    private var meetingCard: MeetingCardController!
    private var dashboard: DashboardWindowController!
    private var statusItem: NSStatusItem!
    private var tooltipUpdates: AnyCancellable?
    private var terminateSignal: DispatchSourceSignal?
    private var appearanceObserver: NSKeyValueObservation?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // `kill` and `killall` end the process without `applicationWillTerminate`, which leaves the
        // Globe key set to Do Nothing. Routed through a normal quit instead. A force quit or a crash
        // cannot be caught; the saved setting comes back on the next launch's quit.
        // Not on main: a hung main thread must still die, or build.sh's relaunch leaves two copies.
        signal(SIGTERM, SIG_IGN)
        terminateSignal = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .global())
        terminateSignal?.setEventHandler {
            DispatchQueue.main.async { NSApp.terminate(nil) }
            DispatchQueue.global().asyncAfter(deadline: .now() + 0.5) { exit(0) }
        }
        terminateSignal?.resume()
        watchSystemAppearance()
        controller = DictationController()
        dashboard = DashboardWindowController(controller: controller)
        pill = RecordingPillController(controller: controller) { [weak self] section in
            self?.dashboard.show(section)
        }
        toast = ToastController(controller: controller, model: pill.model)
        meetingCard = MeetingCardController(controller: controller)
        if CommandLine.arguments.contains("--meeting-card-demo") { controller.meetingOffer = true }

        setupMenuBar()
        setupQuitShortcut()
        // Starting the monitor is what decides whether the macOS fn action gets suppressed:
        // it only happens while fn is one of the user's bindings.
        controller.start()
        // Wiring only: cloud sync wakes on new history entries and a slow timer, and touches
        // the network only while someone is signed in with a sync switch on.
        SyncEngine.shared.start()
        // One shot at launch, and silent about every failure — see UpdateChecker.
        Task { await UpdateChecker.shared.check() }
        AppUpdater.shared.start()

        // First run: open the dashboard so permissions/setup are visible, and start at login by
        // default. Only here, so an existing install that turned it off stays off.
        if !UserDefaults.standard.bool(forKey: "hasLaunchedBefore") {
            UserDefaults.standard.set(true, forKey: "hasLaunchedBefore")
            AppSettings.shared.launchAtLogin = true
            dashboard.show()
        }
    }

    // Keeps `systemIsDark` true to the OS so the System theme follows it. KVO on
    // `effectiveAppearance` rather than AppleInterfaceThemeChanged: that one fires before the app
    // has taken the new appearance, so reading it back lands on the old value about half the time.
    private func watchSystemAppearance() {
        appearanceObserver = NSApp.observe(\.effectiveAppearance, options: [.initial, .new]) { app, _ in
            let dark = app.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            DispatchQueue.main.async {
                // Only for System — every other theme states its own answer, and assigning
                // regardless would republish (and repaint) on every OS flip for no reason.
                guard AppSettings.shared.appearance == .system,
                      AppSettings.shared.systemIsDark != dark else { return }
                AppSettings.shared.systemIsDark = dark
            }
        }
        // Seed it before the first draw: the observer's .initial callback is asynchronous, and a
        // window built in between would come up light on a dark Mac and then flick.
        AppSettings.shared.systemIsDark =
            NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        Theme.applyToNativeControls()
    }

    private func setupMenuBar() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = statusItem.button {
            // A copy, since the cached logo is shared with the dashboard.
            if let logo = Theme.logo("Logo_Menu")?.copy() as? NSImage {
                // Logo_Menu is Logo_Mono cropped to the artwork, so this centers the mark in the bar
                // instead of the square canvas leaving it high.
                logo.size = NSSize(width: 16 * 760 / 706, height: 16)
                logo.isTemplate = true  // adapts to menu bar light/dark
                button.image = logo
            } else {
                button.image = NSImage(systemSymbolName: "waveform", accessibilityDescription: "BisprBlow")
            }
        }

        statusItem.button?.target = self
        statusItem.button?.action = #selector(statusItemClicked)
        statusItem.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
        // Rebuilt when a shortcut is rebound, since the tooltip names it.
        tooltipUpdates = AppSettings.shared.$bindings.receive(on: RunLoop.main).sink { [weak self] _ in
            let settings = AppSettings.shared
            let hint = settings.holdHint
            let lock = settings.shortcuts(for: .pushToTalk).isEmpty ? "" : ", double-tap to lock"
            self?.statusItem.button?.toolTip = "BisprBlow · \(hint.prefix(1).lowercased())\(hint.dropFirst())\(lock)."
        }
    }

    // Built fresh on each click so the no-shortcut warning reflects the bindings as they are now.
    @MainActor private func makeStatusMenu() -> NSMenu {
        let menu = NSMenu()
        if AppSettings.shared.holdPhrase == nil {
            menu.addItem(withTitle: "Set a shortcut in Settings", action: nil, keyEquivalent: "").isEnabled = false
            menu.addItem(.separator())
        }
        let open = NSMenuItem(title: "Open Dashboard", action: #selector(openDashboardFromMenu), keyEquivalent: "d")
        let settings = NSMenuItem(title: "Settings…", action: #selector(openSettingsFromMenu), keyEquivalent: ",")
        let update = NSMenuItem(title: "Check for Updates…", action: #selector(checkForUpdatesFromMenu), keyEquivalent: "")
        for item in [open, settings, update] { item.target = self; menu.addItem(item) }
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit BisprBlow",
                     action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        return menu
    }

    @objc private func openDashboardFromMenu() { dashboard.show() }
    @objc private func openSettingsFromMenu() { dashboard.show(.settings) }
    @MainActor @objc private func checkForUpdatesFromMenu() { AppUpdater.shared.checkForUpdates() }

    @MainActor @objc private func statusItemClicked() {
        statusItem.menu = makeStatusMenu()      // attached for this click only
        statusItem.button?.performClick(nil)
        statusItem.menu = nil
    }

    // Nothing in the UI offers Quit, but ⌘Q should still work while a window is focused —
    // an accessory app gets no main menu, and therefore no key equivalent, unless one is set.
    private func setupQuitShortcut() {
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "Quit BisprBlow",
                        action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let item = NSMenuItem()
        item.submenu = appMenu
        let mainMenu = NSMenu()
        mainMenu.addItem(item)
        NSApp.mainMenu = mainMenu
    }

    // Both sign-in callbacks land here — `bisprblow://auth-callback` with the tokens in the
    // fragment (registered via CFBundleURLTypes). Google's goes back to the waiting
    // `signInWithGoogle`, which shows its own errors. An email link has no one waiting, so a
    // failure shows the dashboard anyway, since an expired link has to say so somewhere.
    func application(_ application: NSApplication, open urls: [URL]) {
        guard let callback = urls.first(where: { $0.scheme == CloudConfig.callbackScheme })
        else { return }
        if CloudClient.shared.finishGoogle(callback) {
            NSApp.activate()
            return
        }
        dashboard.show(.team)
        Task { @MainActor in
            do { try await CloudClient.shared.signIn(callback: callback) }
            catch {
                logLine("cloud: email link sign-in failed: \(error.localizedDescription)")
                CloudClient.shared.authNote = "Sign-in failed: \(error.localizedDescription)"
            }
        }
    }

    // `open BisprBlow.app` while running (or Dock/Launchpad click) reopens the dashboard.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        dashboard.show()
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        SystemFnKey.restore()
    }
}
