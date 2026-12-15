import AppKit
import Foundation
import ServiceManagement

struct TeamMember: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    var role: String
}

// UserDefaults-backed settings.
final class AppSettings: ObservableObject {
    static let shared = AppSettings()
    // Named explicitly, not `.standard`: run as a bare binary the process has no bundle id, so
    // `.standard` would be a different domain than the app's and the bench would read a different
    // dictionary than the one in use.
    private let defaults: UserDefaults = {
        if Snapshot.active { return Snapshot.defaults }
        LegacyMigration.run()
        return UserDefaults(suiteName: "com.bisprblow.app") ?? .standard
    }()

    // The only thing the user gets to say about cleanup: how much of the pause after they let go it
    // may spend. Which server is running and which model id it holds are things the app works out.
    enum Cleanup: String, CaseIterable, Identifiable {
        case fast = "Fast"
        case accurate = "Accurate"
        var id: String { rawValue }

        // What you get, on the row next to the name. The names already say which is quicker; what a
        // user cannot guess is which of their dictations each one suits.
        var detail: String {
            switch self {
            case .fast: "Best for a sentence or two"
            case .accurate: "Best for long, rambling dictations"
            }
        }
    }

    @Published var cleanup: Cleanup {
        didSet { defaults.set(cleanup.rawValue, forKey: "cleanup") }
    }
    // Core Audio UID of the chosen mic; empty follows the system default input.
    @Published var inputDeviceUID: String {
        didSet { defaults.set(inputDeviceUID, forKey: "inputDeviceUID") }
    }
    // Custom vocabulary — names/jargon the recognizer mishears; injected into cleanup calls.
    @Published var dictionary: [String] {
        didSet {
            defaults.set(dictionary, forKey: "dictionary")
            let terms = Set(dictionary.map { $0.lowercased() })
            let kept = heardAs.filter { terms.contains($0.key) }
            if kept.count != heardAs.count { heardAs = kept }
        }
    }
    // What a dictionary term gets misheard as, keyed by the term lowercased: typed on the Dictionary
    // page or learned from a correction. Parakeet's rescorer may replace these even though they are
    // real words ("Christian" for Krishin), which its English guard otherwise refuses.
    @Published var heardAs: [String: [String]] {
        didSet { defaults.set(heardAs, forKey: "heardAs") }
    }
    @Published var teamMembers: [TeamMember] {
        didSet {
            if let data = try? JSONEncoder().encode(teamMembers) {
                defaults.set(data, forKey: "teamMembers")
            }
        }
    }
    // Display names from the cloud team roster. Kept apart from `teamMembers` so the hand-typed
    // list is never rewritten by a sync, and stored so the names still count before the roster
    // has loaded at launch.
    @Published var rosterNames: [String] {
        didSet { defaults.set(rosterNames, forKey: "rosterNames") }
    }
    // A click when the mic opens and one when the text lands. The only feedback that reaches you
    // while you are looking at the app you are dictating into rather than at the pill.
    @Published var soundsEnabled: Bool {
        didSet { defaults.set(soundsEnabled, forKey: "launchSoundEnabled") }
    }
    // The pill's buttons, left to right. A button missing from the list has been taken off the pill.
    @Published var pillButtons: [PillButton] {
        didSet { defaults.set(pillButtons.map(\.rawValue), forKey: "pillButtons") }
    }
    // Keep the pill on screen while idle. Off, it only appears once you start dictating — the
    // window still opens from the menu bar item, so nothing becomes unreachable.
    @Published var alwaysShowPill: Bool {
        didSet { defaults.set(alwaysShowPill, forKey: "alwaysShowPill") }
    }
    // A Dock icon as well as the menu bar item. Off by default: it is a background app that you
    // drive from a shortcut, and a Dock icon for it is a second way to do nothing.
    @Published var showInDock: Bool {
        didSet {
            defaults.set(showInDock, forKey: "showInDock")
            Self.applyDockPolicy(showInDock)
        }
    }
    // Changing the activation policy deactivates the app and takes its windows off screen, which
    // threw the user out of the Settings page they were toggling from. The window is only hidden,
    // not closed, so bringing it back keeps the tab and scroll position.
    private static func applyDockPolicy(_ show: Bool) {
        guard let app = NSApp else { return }
        let windows = app.windows.filter { $0.isVisible && $0.canBecomeMain }
        let key = app.keyWindow
        app.setActivationPolicy(show ? .regular : .accessory)
        guard !windows.isEmpty else { return }
        DispatchQueue.main.async {
            app.activate()
            windows.forEach { $0.orderFrontRegardless() }
            (key ?? windows.first)?.makeKeyAndOrderFront(nil)
        }
    }
    // Start with the machine. The real state lives in the login-item registration, so this reads
    // back from `SMAppService` — a user can revoke it in System Settings and never touch us.
    @Published var launchAtLogin: Bool {
        didSet {
            guard launchAtLogin != (SMAppService.mainApp.status == .enabled) else { return }
            // Throws when there is no bundle to register (the CLI seams), which is exactly the
            // case where a login item means nothing.
            do {
                if launchAtLogin { try SMAppService.mainApp.register() }
                else { try SMAppService.mainApp.unregister() }
            } catch {
                logLine("login item \(launchAtLogin ? "register" : "unregister") failed: \(error)")
                launchAtLogin = SMAppService.mainApp.status == .enabled
            }
        }
    }
    // How a dictation is written in each kind of app. Persisted per context; see `WritingStyle`.
    @Published var styles: [StyleContext: WritingStyle] {
        didSet { WritingStyle.save(styles, to: defaults) }
    }
    // Raise the system input volume back to a healthy level before each dictation. Off by
    // default: it writes a system setting, so the user opts in rather than discovers it.
    @Published var restoreMicVolume: Bool {
        didSet { defaults.set(restoreMicVolume, forKey: "restoreMicVolume") }
    }
    // Off by default: a voice command sends the front app's on-screen labels to TypeSafe.
    @Published var voiceCommands: Bool {
        didSet { defaults.set(voiceCommands, forKey: "voiceCommands") }
    }
    // One request to api.github.com at launch, asking whether a newer release is out. On by
    // default: an update nobody hears about is the same as no update, and an opt-in check that
    // nobody finds is dead code. Off, nothing is asked and nothing is sent.
    @Published var checkForUpdates: Bool {
        didSet {
            defaults.set(checkForUpdates, forKey: "checkForUpdates")
            Task { @MainActor in AppUpdater.shared.applySettings() }
        }
    }
    // Which look the app draws in. Every colour, image and type face comes from the matching
    // `Palette`, so this is the only stored piece of a theme.
    @Published var appearance: Appearance {
        didSet {
            defaults.set(appearance.rawValue, forKey: "appearance")
            Theme.applyToNativeControls()
        }
    }
    // Whether macOS is in dark mode. Published rather than read from `NSApp` at draw time: `Theme`
    // is a table of statics with no view to observe, and a view only repaints when something it
    // observes changes, so System mode would keep the palette it launched with. `App.swift` keeps
    // this current.
    @Published var systemIsDark: Bool = false
    // Back up dictation stats — counts and timings, never text — to the signed-in account.
    // Off by default: the app's promise is that nothing leaves the machine unless asked.
    @Published var syncStats: Bool {
        didSet { defaults.set(syncStats, forKey: "syncStats") }
    }
    // Also back up what was said, readable only by its author. Its own opt-in, so "my stats but
    // not my words" is a real setting rather than a hope.
    @Published var syncTexts: Bool {
        didSet { defaults.set(syncTexts, forKey: "syncTexts") }
    }
    // An override for the compiled-in Supabase project, read once at launch. Empty is the normal
    // case and means "use the project in `CloudConfig`" — it is not an off switch.
    let cloudURL: String
    let cloudAnonKey: String
    // Bindings per action, keyed by `ShortcutAction.rawValue` — a String key so the whole
    // thing is JSON-encodable without a CodingKey dance.
    @Published var bindings: [String: [Shortcut]] {
        didSet {
            if let data = try? JSONEncoder().encode(bindings) {
                defaults.set(data, forKey: "bindings")
            }
            ShortcutMonitor.shared.reload()
        }
    }

    // MARK: - Shortcuts

    func shortcuts(for action: ShortcutAction) -> [Shortcut] { bindings[action.rawValue] ?? [] }

    // Every binding the monitor has to watch for.
    var allBindings: [(ShortcutAction, Shortcut)] {
        ShortcutAction.allCases.flatMap { action in shortcuts(for: action).map { (action, $0) } }
    }

    // Whether the macOS Globe-key action has to be suppressed while we run.
    var fnIsBound: Bool { allBindings.contains { $0.1.usesFn } }

    func add(_ shortcut: Shortcut, to action: ShortcutAction) {
        bindings = Self.adding(shortcut, to: action, in: bindings)
    }

    func remove(_ shortcut: Shortcut, from action: ShortcutAction) {
        bindings[action.rawValue] = shortcuts(for: action).filter { $0 != shortcut }
    }

    func resetToDefault(_ action: ShortcutAction) {
        var next = bindings.mapValues { $0.filter { !action.defaults.contains($0) } }
        next[action.rawValue] = action.defaults
        bindings = next
    }

    // Pure so the self-check can exercise it: get this wrong and every existing install silently
    // loses its theme.
    static func appearance(stored: String?) -> Appearance {
        guard let stored else { return .system }
        // World was retired with its photographs; Aurora is its successor. A deleted custom theme
        // has no stored match and lands on System.
        return Appearance(rawValue: stored)
            ?? (stored == "World" ? .aurora : .system)
    }

    // Pure so the self-check can exercise it. Adding a binding *steals* it from every other
    // action: two actions on one key means only the first one ever fires, silently.
    static func adding(_ shortcut: Shortcut, to action: ShortcutAction,
                       in bindings: [String: [Shortcut]]) -> [String: [Shortcut]] {
        var next = bindings.mapValues { $0.filter { $0 != shortcut } }
        next[action.rawValue, default: []].append(shortcut)
        return next
    }

    // Display name of the binding that starts a dictation, for user-facing copy.
    var dictationShortcutName: String? {
        (shortcuts(for: .pushToTalk).first
            ?? shortcuts(for: .handsFree).first
            ?? shortcuts(for: .pressEnter).first)?.display
    }

    // "Hold fn" or "Press ⌥Space" — the verb follows the kind of binding. nil when nothing is
    // bound to a dictation action at all.
    var holdPhrase: String? {
        dictationShortcutName.map { name in
            shortcuts(for: .pushToTalk).isEmpty ? "Press \(name)" : "Hold \(name)"
        }
    }

    // "Hold fn to dictate", or a nudge when the user has unbound everything.
    var holdHint: String {
        holdPhrase.map { "\($0) to dictate" } ?? "Set a dictation shortcut in Settings"
    }

    // Built-in terms, merged under the user's dictionary and never shown.
    static let builtInWords = ["Bispr Blow", "BisprBlow", "Northwind", "Claude", "Anthropic",
                               "ChatGPT", "OpenAI", "GitHub", "Supabase"]

    // Terms the cleanup model should correct toward: dictionary, team member names, then built-ins,
    // so the user's casing wins.
    var vocabulary: [String] {
        Self.mergedVocabulary(dictionary, teamMembers.map(\.name), rosterNames, Self.builtInWords)
    }

    // Groups in priority order, trimmed and unique ignoring case; the first spelling wins.
    nonisolated static func mergedVocabulary(_ groups: [String]...) -> [String] {
        var seen = Set<String>()
        return groups.joined()
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && seen.insert($0.lowercased()).inserted }
    }

    // Whether `heard` can be recorded as a mishear of `term`: the term is in the dictionary, and
    // `heard` is not empty, not already listed, and not itself a term — an alias that is another
    // term lets the rescorer swap one right word for another.
    func canAddHeardAs(_ heard: String, for term: String) -> Bool {
        let spoken = heard.trimmingCharacters(in: .whitespaces).lowercased()
        let terms = Set(vocabulary.map { $0.lowercased() })
        return dictionary.contains { $0.caseInsensitiveCompare(term) == .orderedSame }
            && !spoken.isEmpty && !terms.contains(spoken)
            && !(heardAs[term.lowercased()] ?? []).contains { $0.lowercased() == spoken }
    }

    func addHeardAs(_ heard: String, for term: String) {
        guard canAddHeardAs(heard, for: term) else { return }
        heardAs[term.lowercased(), default: []].append(heard.trimmingCharacters(in: .whitespaces))
    }

    func addDictionaryWords(_ words: [String]) {
        var seen = Set(dictionary.map { $0.lowercased() })
        for word in words.map({ $0.trimmingCharacters(in: .whitespacesAndNewlines) }) where !word.isEmpty {
            // Re-adding a stored word with different casing is the user fixing the casing
            // ("claude" → "Claude"), not a duplicate to drop silently.
            if let existing = dictionary.firstIndex(where: { $0.lowercased() == word.lowercased() }) {
                if dictionary[existing] != word { dictionary[existing] = word }
            } else if seen.insert(word.lowercased()).inserted {
                dictionary.append(word)
            }
        }
    }

    private init() {
        cleanup = Cleanup(rawValue: defaults.string(forKey: "cleanup") ?? "") ?? .fast
        inputDeviceUID = defaults.string(forKey: "inputDeviceUID") ?? ""
        dictionary = defaults.stringArray(forKey: "dictionary") ?? []
        heardAs = defaults.dictionary(forKey: "heardAs") as? [String: [String]] ?? [:]
        if let data = defaults.data(forKey: "teamMembers"),
           let saved = try? JSONDecoder().decode([TeamMember].self, from: data) {
            teamMembers = saved
        } else {
            teamMembers = []
        }
        rosterNames = defaults.stringArray(forKey: "rosterNames") ?? []
        soundsEnabled = defaults.object(forKey: "launchSoundEnabled") as? Bool ?? true
        alwaysShowPill = defaults.object(forKey: "alwaysShowPill") as? Bool ?? true
        pillButtons = defaults.stringArray(forKey: "pillButtons")?.compactMap(PillButton.init(rawValue:))
            ?? PillButton.allCases
        showInDock = defaults.bool(forKey: "showInDock")
        launchAtLogin = SMAppService.mainApp.status == .enabled
        syncStats = defaults.bool(forKey: "syncStats")
        syncTexts = defaults.bool(forKey: "syncTexts")
        cloudURL = defaults.string(forKey: "cloudURL") ?? ""
        cloudAnonKey = defaults.string(forKey: "cloudAnonKey") ?? ""
        styles = WritingStyle.load(from: defaults)
        restoreMicVolume = defaults.bool(forKey: "restoreMicVolume")
        voiceCommands = defaults.bool(forKey: "voiceCommands")
        checkForUpdates = defaults.object(forKey: "checkForUpdates") as? Bool ?? true
        appearance = Self.appearance(stored: defaults.string(forKey: "appearance"))
        if let data = defaults.data(forKey: "bindings"),
           let saved = try? JSONDecoder().decode([String: [Shortcut]].self, from: data) {
            bindings = saved
        } else {
            bindings = ShortcutAction.allCases.reduce(into: [:]) { $0[$1.rawValue] = $1.defaults }
        }
    }
}
