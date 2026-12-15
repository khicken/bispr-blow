import AppKit
import AVFoundation
import Combine

// Central state machine: shortcut gesture → record → transcribe → clean → insert → history.
@MainActor
final class DictationController: ObservableObject {
    enum State: Equatable {
        case idle
        case recording(locked: Bool)
        case processing
    }

    @Published private(set) var state: State = .idle {
        // Ends an annotation however its recording ended: with text, cancelled, or silent.
        didSet { if state == .idle, oldValue != .idle, annotating { Task { await finishAnnotation() } } }
    }
    // Mic level for the pill's wave, ~43 a second while recording. A subject, not @Published, so
    // views that observe the controller for its state do not redraw at that rate.
    let levels = PassthroughSubject<Float, Never>()
    @Published private(set) var lastError: String? {
        didSet { if let lastError { showNotice(lastError, for: 6) } }
    }
    // Transient message shown on the pill (e.g. manual-paste fallback).
    @Published private(set) var notice: String?
    var noticeHovered = false   // set by the toast; holds the auto-dismiss while the pointer is on it
    // A button on the current notice, when the notice is about something the app did on its own.
    // Only the learned-a-word message uses it: changing the user's dictionary without asking has to
    // offer the way back in the same breath.
    @Published private(set) var noticeAction: (label: String, run: () -> Void)?
    // Device name flashed on the pill — only when the input device changed since last time.
    // The current device is always visible in Settings.
    @Published private(set) var micFlash: String?
    // On while the pill's annotate button is: dictations become notes instead of being inserted.
    @Published private(set) var annotating = false
    private let annotator = Annotator()

    private var axPollTimer: Timer?

    private let monitor = ShortcutMonitor.shared
    private let recorder = AudioRecorder()
    private let transcriber = Transcriber()
    private let cleaner = LLMCleaner()
    private let history = HistoryStore.shared

    private var capturedContext: AppContext?
    private var recordingStartedAt = Date()
    private var sessionGeneration = 0
    // This dictation's transcriber start, awaited by a cancel so an analyzer still starting is cancelled too.
    private var startTask: Task<Void, Never>?
    // Set by the "dictate and send" binding: press Return once the text is in.
    private var sendEnter = false
    // Set by the "voice command" binding: act on the app that was in front at the press.
    private var commandApp: NSRunningApplication?
    // The Electron tree a voice command turned on, and the work that turns it off again.
    private var pendingTreeClose: [pid_t: DispatchWorkItem] = [:]
    private var treeApp: Task<NSRunningApplication?, Never>?
    private static let treeHold: TimeInterval = 120

    func start() {
        watchMeetings()
        monitor.onStart = { [weak self] action in
            Task { @MainActor in self?.beginRecording(action) }
        }
        monitor.onStop = { [weak self] _ in
            Task { @MainActor in self?.finishRecording() }
        }
        monitor.onCancel = { [weak self] in
            Task { @MainActor in self?.cancelRecording() }
        }
        monitor.onLock = { [weak self] in
            Task { @MainActor in self?.noteLocked() }
        }
        monitor.start()

        // Until Accessibility is granted, auto-insert and shortcut interception are degraded —
        // keep a persistent hint on the pill and clear it the moment the grant lands.
        if !AXIsProcessTrusted() {
            notice = Self.accessibilityHint
            noticeAction = Self.settingsAction(.accessibility)
            axPollTimer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in
                Task { @MainActor in
                    guard let self, AXIsProcessTrusted() else { return }
                    self.axPollTimer?.invalidate()
                    self.axPollTimer = nil
                    self.notice = nil
                    self.noticeAction = nil
                    self.showNotice("Ready. \(AppSettings.shared.holdHint)")
                }
            }
        }

        Self.preloadSounds()
        Task.detached(priority: .utility) {
            await Transcriber.prepareAssets()
        }
        Task.detached(priority: .utility) {
            await Parakeet.shared.load()
        }
        Task.detached(priority: .utility) { [cleaner] in
            await cleaner.warmUp()
            logLine("cleanup using \(await cleaner.activeDescription)")
        }
    }

    // `--pill-demo` only: replays a release transition with no mic, no model and no event tap, so
    // the pill's animation can be measured instead of described.
    func demoState(_ state: State) { self.state = state }

    // Reflect lock state in UI when the monitor transitions hold → locked.
    func noteLocked() {
        if case .recording = state { state = .recording(locked: true) } else { monitor.reset() }
    }

    // Stop button on the pill during a hands-free session.
    func stopHandsFree() {
        monitor.endLockedSession()
    }

    @Published private(set) var takingNotes = false
    private let noteTaker = NoteTaker()

    // The meeting app seen on the mic, how many 3s polls it has been gone, and whether the current
    // notes began inside it (only those end on their own; a note started by hand runs until stopped).
    private var meetingApp: String?
    private var meetingGone = 0
    private var notesInMeeting = false
    private var meetingTimer: Timer?
    // Drives the "Meeting detected" card; it clears itself after 20s, on a click, or when the call ends.
    @Published var meetingOffer = false
    private var offerExpiry: DispatchWorkItem?

    private func offerNotes() {
        meetingOffer = true
        offerExpiry?.cancel()
        let expiry = DispatchWorkItem { [weak self] in self?.meetingOffer = false }
        offerExpiry = expiry
        DispatchQueue.main.asyncAfter(deadline: .now() + 20, execute: expiry)
    }

    func startNotesFromOffer() {
        meetingOffer = false
        toggleNotes {}
    }

    // Offers notes when a meeting starts and ends them when it does. ~45s of no mic use counts as
    // leaving, so muting in a browser call does not cut the notes short.
    func watchMeetings() {
        meetingTimer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                if let app = MeetingDetector.active() {
                    self.meetingGone = 0
                    // Notes started by hand mid-call still end with the call.
                    if self.takingNotes { self.notesInMeeting = true }
                    if self.meetingApp == nil {
                        self.meetingApp = app
                        logLine("meeting detected: \(app)")
                        if !self.takingNotes { self.offerNotes() }
                    }
                } else if self.meetingApp != nil {
                    self.meetingGone += 1
                    guard self.meetingGone >= 15 else { return }
                    self.meetingApp = nil
                    self.meetingOffer = false
                    logLine("meeting ended, notes running \(self.takingNotes), in meeting \(self.notesInMeeting)")
                    if self.takingNotes, self.notesInMeeting { self.toggleNotes {}; self.showNotice("Meeting ended, notes saved") }
                }
            }
        }
    }

    // Pill button: records the call (you on the mic, everyone else on system audio) until pressed again.
    func toggleNotes(onSaved: @escaping () -> Void) {
        Task {
            if takingNotes {
                takingNotes = false
                guard await noteTaker.stop() != nil else { return showNotice("Notes failed") }
                NotificationCenter.default.post(name: .notesSaved, object: nil)
                onSaved()
            } else if await noteTaker.start() {
                takingNotes = true
                notesInMeeting = meetingApp != nil
                showNotice("Taking notes")
            } else {
                showNotice("Allow Screen Recording", for: 6)
            }
        }
    }

    // Pill button: an annotation is one hands-free recording with the screen captured alongside it.
    // The recording's stop button ends it, and `state` going idle hands it over.
    func toggleAnnotate() {
        guard state == .idle, !annotating else { return }
        guard annotator.start() else {
            showNotice("Allow Screen Recording", for: 6)
            return
        }
        annotating = true
        startHandsFree()
    }

    // Copies the annotation, and pastes it too when the app in front is where an agent takes input;
    // anywhere else a paste would land in the page being annotated.
    private func finishAnnotation() async {
        annotating = false
        guard let markdown = await annotator.finish(cleaner: cleaner) else {
            showNotice("Nothing said")
            return
        }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(markdown, forType: .string)
        let front = ContextDetector.current()
        let agentHost = front.category == .coding
            || ["anthropic", "openai", "cmux"].contains { front.bundleID.lowercased().contains($0) }
        // The clipboard already holds the annotation, so the restore after the paste keeps it there.
        if agentHost, TextInserter.insert(markdown) {
            showNotice("Pasted")
        } else {
            showNotice("Copied, ⌘V to paste")
        }
    }

    // Pill button: start a hands-free dictation into the focused app.
    func startHandsFree() {
        guard state == .idle else { return }
        monitor.beginLockedSession()
    }

    private static let accessibilityHint = "Allow Accessibility to insert text"

    private static func settingsAction(_ permission: Permission) -> (label: String, run: () -> Void) {
        ("Open Settings", { permission.openSettings() })
    }

    private func showNotice(_ message: String, for seconds: TimeInterval = 4,
                           action: (label: String, run: () -> Void)? = nil) {
        notice = message
        noticeAction = action
        func dismiss(after delay: TimeInterval) {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                guard let self, self.notice == message else { return }
                if self.noticeHovered { return dismiss(after: 1) }
                // The Accessibility hint stays until access is granted.
                let waitingOnAccess = self.axPollTimer != nil
                self.notice = waitingOnAccess ? Self.accessibilityHint : nil
                self.noticeAction = waitingOnAccess ? Self.settingsAction(.accessibility) : nil
                self.noticeHovered = false
            }
        }
        dismiss(after: action == nil ? seconds : max(seconds, 8))
    }

    private func beginRecording(_ action: ShortcutAction) {
        guard state == .idle else {
            monitor.reset()
            return
        }
        let micStatus = AVCaptureDevice.authorizationStatus(for: .audio)
        if micStatus == .denied || micStatus == .restricted {
            monitor.reset()
            showNotice("Microphone access is off. Allow it to dictate.", for: 8,
                       action: Self.settingsAction(.microphone))
            return
        }
        // Speaking again means the last dictation's edits are done, before this one's text can land beside them.
        CorrectionWatcher.cancel()
        Task.detached(priority: .utility) { [cleaner] in await cleaner.prepare() }
        Task.detached(priority: .utility) { _ = CaretJoin.lowercaseWords }
        ActivationTrace.mark("onStart")
        sessionGeneration += 1
        sendEnter = action == .pressEnter
        commandApp = action == .command ? NSWorkspace.shared.frontmostApplication : nil
        capturedContext = ContextDetector.current()
        // Chromium and Electron report no focused field until their tree is on. It is turned on now
        // and the field read again on release, so the key-down path does not wait for the tree.
        treeApp = nil
        if action != .command, capturedContext?.beforeCaret == nil,
           let app = NSWorkspace.shared.frontmostApplication {
            // The close is set now, so a cancelled dictation cannot leave the tree on.
            treeApp = Task {
                guard await self.holdTree(app) else { return nil }
                self.releaseTree(app, after: Self.treeHold)
                return app
            }
        }
        let device = AudioRecorder.currentInputDeviceName()
        if device != UserDefaults.standard.string(forKey: "lastMicName") {
            UserDefaults.standard.set(device, forKey: "lastMicName")
            micFlash = device
            // Fades on its own rather than living for the whole dictation: it is a passing
            // heads-up, and the current device is always in Settings.
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { [weak self] in
                if self?.micFlash == device { self?.micFlash = nil }
            }
        }
        Self.playSound(Self.startSound)
        recordingStartedAt = Date()
        lastError = nil
        state = .recording(locked: false)

        recorder.onLevel = { [weak self] level in
            DispatchQueue.main.async { self?.levels.send(level) }
        }
        recorder.onBuffer = { [weak self] buffer in
            self?.transcriber.feed(buffer)
        }

        // Whether the focused field's text reaches us is per-app and unmeasured. Its terms bias only
        // the Apple fallback recognizer; Parakeet uses the dictionary alone. Counts, never the text: the unified log is world-readable.
        if let context = capturedContext {
            logLine("""
                context app=\(context.appName.isEmpty ? "unknown" : context.appName) \
                category=\(context.category.rawValue) title=\(context.windowTitle.count)chars \
                draft=\(context.draft.count)chars caret=\(context.beforeCaret.map { "\($0.count)chars" } ?? "unread") \
                terms=\(context.draftTerms.count)
                """)
        }

        let generation = sessionGeneration
        recorder.resetCapturedFrames()
        startTask = Task {
            await transcriber.startSession(contextTerms: capturedContext?.draftTerms ?? [])
            ActivationTrace.mark("session")
            guard self.sessionGeneration == generation, case .recording = self.state else { return }
            do {
                try recorder.start()
            } catch {
                self.lastError = "Microphone unavailable: \(error.localizedDescription)"
                self.state = .idle
                self.monitor.reset()
                await self.transcriber.cancelSession()
                return
            }
            // The pill says "recording" from the moment the shortcut fires, but the mic only opens
            // here — anything spoken while the analyzer span up was captured by nothing. Reported
            // against the gesture edge, so "ms after shortcut" is `mic` minus `onStart`.
            ActivationTrace.mark("mic")
        }
    }

    private func finishRecording() {
        guard case .recording = state else { return }
        let duration = Date().timeIntervalSince(recordingStartedAt)
        recorder.stop()
        levels.send(0)
        state = .processing

        // Nothing was captured, so there is nothing to finalise — and finalising anyway hangs:
        // `finalizeAndFinishThroughEndOfInput` never returns on an analyzer that was never fed, which
        // left the pill spinning until the app was force-quit. Silence is a failure the user has to
        // be told about.
        guard recorder.capturedFrames > 0 else {
            logLine("dictation discarded: no audio captured")
            sessionGeneration += 1
            cancelTranscriber()
            if AVCaptureDevice.authorizationStatus(for: .audio) == .authorized {
                showNotice("No audio from \(AudioRecorder.currentInputDeviceName())")
            } else {
                showNotice("Microphone access is off. Allow it to dictate.", for: 8,
                           action: Self.settingsAction(.microphone))
            }
            state = .idle
            sendEnter = false
            return
        }

        let context = capturedContext ?? ContextDetector.current()
        let generation = sessionGeneration
        Task {
            let released = Date()
            let finished = await transcriber.finishSession()
            let transcribeMs = Date().timeIntervalSince(released) * 1000
            guard self.sessionGeneration == generation else { return }
            // The recognizer failed with the audio in hand. Say so: going quietly idle reads as
            // "it heard nothing", and the words are already gone.
            guard let (raw, heard) = finished else {
                self.showNotice("Couldn't transcribe that. Try again.")
                self.state = .idle
                return
            }
            guard !raw.isEmpty else {
                self.state = .idle
                return
            }
            if let app = self.commandApp {
                self.commandApp = nil
                await self.runCommand(raw, in: app)
                self.state = .idle
                return
            }
            var context = context
            if let app = await self.treeApp?.value ?? nil {
                self.treeApp = nil
                // Held across a burst: each rebuild of the tree costs the app, and keeping it costs it too.
                if await self.holdTree(app) { self.releaseTree(app, after: Self.treeHold) }
                if NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier {
                    context = ContextDetector.current()
                }
            }
            let llmStart = Date()
            let (cleaned, provider) = await self.cleaner.clean(raw, context: context)
            let llmMs = Date().timeIntervalSince(llmStart) * 1000
            logLine("""
                timings transcribe=\(Int(transcribeMs))ms llm=\(Int(llmMs))ms \
                spoke=\(Int(duration * 1000))ms provider=\(provider) \
                words=\(cleaned.split(separator: " ").count)
                """)
            guard self.sessionGeneration == generation else { return }
            if !cleaned.isEmpty {
                Self.playSound(Self.endSound)
                // Last step before the cursor, after every cleanup and style pass.
                let inserted = CaretJoin.fit(cleaned, before: context.beforeCaret,
                                             vocabulary: AppSettings.shared.vocabulary,
                                             isEnglish: CaretJoin.isEnglish)
                if self.annotating {
                    self.annotator.add(cleaned, from: self.recordingStartedAt, to: released,
                                       place: [context.appName, context.windowTitle].filter { !$0.isEmpty }.joined(separator: " · "))
                } else if TextInserter.insert(inserted, thenReturn: self.sendEnter) {
                    self.watchForCorrection(to: inserted, raw: raw, heard: heard)
                } else {
                    let needsAccess = !AXIsProcessTrusted()
                    self.showNotice(needsAccess ? "Copied. Press ⌘V to paste. Allow Accessibility to insert text."
                                                : "Copied. Press ⌘V to paste",
                                    for: needsAccess ? 8 : 4,
                                    action: needsAccess ? Self.settingsAction(.accessibility) : nil)
                }
                self.history.add(DictationEntry(
                    id: UUID(),
                    date: Date(),
                    raw: raw,
                    // What landed, minus the joining space: the row and its copy start at the words.
                    cleaned: inserted.hasPrefix(" ") ? String(inserted.dropFirst()) : inserted,
                    appName: context.appName,
                    bundleID: context.bundleID,
                    provider: provider,
                    durationSeconds: duration
                ))
            }
            self.state = .idle
            self.sendEnter = false
        }
    }

    private func cancelRecording() {
        CorrectionWatcher.cancel()
        guard case .recording = state else { return }
        sessionGeneration += 1
        recorder.stop()
        levels.send(0)
        sendEnter = false
        state = .idle
        cancelTranscriber()
    }

    // Skipped once a newer dictation has started: the transcriber holds one session at a time.
    private func cancelTranscriber() {
        let generation = sessionGeneration
        Task { [startTask] in
            await startTask?.value
            guard self.sessionGeneration == generation else { return }
            await self.transcriber.cancelSession()
        }
    }

    // One cue when the mic opens, one when the text lands. Fire and forget: a sound that waits on
    // anything is late.
    //
    // Not `Tink`: that is the tick macOS plays for a keystroke it refuses, so using it for
    // "recording started" told the user their shortcut had failed on every dictation — reported as
    // "the invalid key input sound". Anything the system has already assigned a meaning to is out for
    // the same reason (`Basso`, `Funk`, `Sosumi`, `Frog` are alert sounds). `Purr` is unclaimed and
    // audibly different from `Pop`, which is the whole job when two sounds are all that tell you
    // whether a dictation began or ended.
    //
    // Held as instances because `NSSound(named:)` reads from disk on first use and the start cue
    // fires on the pre-mic path; `preloadSounds` pays that at launch. `stop()` before `play()`
    // because a reused instance ignores `play()` while still playing.
    // Wispr Flow's own cues when it is installed, read from its bundle rather than shipped here.
    private static let wisprSounds = "/Applications/Wispr Flow.app/Contents/Resources/assets/sounds/"
    private static let startSound = NSSound(contentsOfFile: wisprSounds + "dictation-start.wav", byReference: true)
        ?? NSSound(named: "Purr")
    private static let endSound = NSSound(contentsOfFile: wisprSounds + "dictation-stop.wav", byReference: true)
        ?? NSSound(named: "Pop")

    static func preloadSounds() {
        _ = startSound
        _ = endSound
    }

    private static func playSound(_ sound: NSSound?) {
        guard AppSettings.shared.soundsEnabled else { return }
        sound?.stop()
        sound?.play()
    }

    // A word the user fixed by hand goes into the dictionary, so the next dictation spells it their
    // way. Said out loud on the pill with the way back attached: this changes a setting the user
    // owns, and doing that silently is how a dictionary starts respelling good words. Replayed over
    // history first for the same reason; the dictations still holding the mishear are the ones the
    // fix is for, so they are not evidence against it.
    private func watchForCorrection(to inserted: String, raw: String, heard evidence: Parakeet.Heard?) {
        CorrectionWatcher.watch(inserted: inserted) { [weak self] fix in
            let settings = AppSettings.shared
            // Fixed to a term already in the dictionary: the dictionary had it, so what failed was
            // hearing it. A heard-as lets Parakeet replace the mishear next time even when it is a real
            // word, which its English guard otherwise refuses ("Christian" for Krishin). Offered, never
            // learned silently: one deliberate "model" → "Modal" edit would otherwise teach exactly the
            // over-correction the guard exists to stop. Only when the recognizer wrote it, since a
            // word cleanup produced never reaches the rescorer, and only when the audio supports the
            // term: otherwise the user changed their mind, and nothing was misheard.
            let target = fix.corrected.trimmingCharacters(in: .punctuationCharacters.union(.whitespaces))
            if let term = settings.dictionary.first(where: { $0.caseInsensitiveCompare(target) == .orderedSame }) {
                let heard = fix.misheard.trimmingCharacters(in: .punctuationCharacters.union(.whitespaces))
                guard let evidence, raw.localizedCaseInsensitiveContains(heard), settings.canAddHeardAs(heard, for: term)
                else { return }
                Task {
                    let scores = await Parakeet.shared.scores(of: term, against: heard, in: evidence)
                    logLine("correction to a term: \(scores.map { "term=\($0.term) heard=\($0.heard)" } ?? "no evidence")")
                    guard let scores, Parakeet.supports(scores) else { return }
                    self?.showNotice("Hear “\(heard)” as \(term) next time?", for: 8,
                                     action: ("Learn", { settings.addHeardAs(heard, for: term) }))
                }
                return
            }
            let vocabulary = settings.vocabulary
            let known = Set(vocabulary.map { $0.lowercased() })
            let words = LLMCleaner.learnedWords(from: fix).filter { !known.contains($0.lowercased()) }
            guard !words.isEmpty else { return }
            let history = HistoryStore.shared.entries.map(\.cleaned)
                .filter { !$0.localizedCaseInsensitiveContains(fix.misheard) }
            Task {
                let safe = await Task.detached {
                    LLMCleaner.harmless(words, vocabulary: vocabulary, dictations: history)
                }.value
                logLine("correction learned=\(safe.count) skipped=\(words.count - safe.count)")
                guard !safe.isEmpty else { return }
                settings.addDictionaryWords(safe)
                self?.showNotice("Added \(safe.map { "\"\($0)\"" }.joined(separator: ", ")) to your dictionary", for: 6,
                                 action: ("Undo", { settings.dictionary.removeAll { safe.contains($0) } }))
            }
        }
    }

    // A close still pending for this app means the tree is ours and still on.
    private func holdTree(_ app: NSRunningApplication) async -> Bool {
        if let pending = pendingTreeClose.removeValue(forKey: app.processIdentifier) {
            pending.cancel()
            return true
        }
        return await Task.detached { ScreenElements.openTree(app) }.value
    }

    // The write goes off main: a hung app answers it after the 6s default.
    private func releaseTree(_ app: NSRunningApplication, after delay: TimeInterval) {
        let pid = app.processIdentifier
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated { _ = self?.pendingTreeClose.removeValue(forKey: pid) }
            DispatchQueue.global().async { ScreenElements.closeTree(app) }
        }
        pendingTreeClose[pid]?.cancel()
        pendingTreeClose[pid] = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    // The front app's screen is read, one element in it is acted on, and anything Jev is unsure of
    // is asked about rather than done. Labels stay out of the log: they are someone's screen.
    private func runCommand(_ spoken: String, in app: NSRunningApplication) async {
        guard AppSettings.shared.voiceCommands else {
            showNotice("Turn on Voice commands in Settings")
            return
        }
        let readStarted = Date()
        let pid = app.processIdentifier
        let opened = await holdTree(app)
        // After the command, or after the confirm notice expires, since "Do it" presses an element.
        var closeAfter: TimeInterval = 0
        defer { if opened { releaseTree(app, after: closeAfter) } }
        let elements = await Task.detached { ScreenElements.read(app: app) }.value
        let readMs = Int(Date().timeIntervalSince(readStarted) * 1000)
        if let target = VoiceCommand.appNamed(in: spoken, among: elements) {
            logLine("command app-switch read=\(readMs)ms")
            if !VoiceCommand.perform(target, spoken: spoken) { showNotice("Couldn't switch to \(target.label)") }
            return
        }
        do {
            let pickStarted = Date()
            let pick = try await VoiceCommand.pick(spoken, among: elements, appName: app.localizedName ?? "the app in front")
            logLine("command read=\(readMs)ms jev=\(Int(Date().timeIntervalSince(pickStarted) * 1000))ms choices=\(elements.count) confidence=\(pick.confidence)")
            guard pick.confidence >= VoiceCommand.confidentEnough, !VoiceCommand.needsConfirmation(pick.element) else {
                closeAfter = 9
                showNotice("\(pick.confidence >= VoiceCommand.confidentEnough ? "Press" : "Did you mean") \(pick.element.label)?", for: 8,
                           action: ("Do it", { [weak self] in
                               // The element belongs to the app the command was said in; elsewhere it presses nothing sensible.
                               guard NSWorkspace.shared.frontmostApplication?.processIdentifier == pid,
                                     VoiceCommand.perform(pick.element, spoken: spoken)
                               else { self?.showNotice("Couldn't do that: \(pick.element.label)"); return }
                           }))
                return
            }
            if !VoiceCommand.perform(pick.element, spoken: spoken) {
                showNotice("Couldn't do that: \(pick.element.label)")
            }
        } catch VoiceCommand.Failure.noKey {
            showNotice("Voice commands need a TypeSafe key in your Keychain")
        } catch VoiceCommand.Failure.keyRejected {
            showNotice("TypeSafe rejected the key in your Keychain")
        } catch {
            logLine("command failed error=\(error.localizedDescription)")
            showNotice("Couldn't reach Jev")
        }
    }
}
