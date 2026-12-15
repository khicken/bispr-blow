import AppKit
import ApplicationServices

struct AppContext {
    let bundleID: String
    let appName: String
    let windowTitle: String
    // Text already sitting in the field being dictated into. Steers both the recognizer and
    // cleanup toward the topic and register the user is mid-way through.
    var draft: String = ""
    // What the field calls itself — a placeholder, label or description ("Message #general").
    // Often the only thing a field exposes when empty, which is when `draft` has nothing to give.
    var fieldLabel: String = ""
    // Up to 200 characters left of the caret, untrimmed; nil when the field does not say where its
    // caret is. `CaretJoin` fits the dictation to it.
    var beforeCaret: String? = nil

    enum Category: String {
        case messaging, coding, writing, browser, general
    }

    var category: Category {
        let id = bundleID.lowercased()
        let title = windowTitle.lowercased()

        let messaging = ["com.apple.mobilesms", "com.tinyspeck.slackmacgap", "com.hnc.discord",
                         "net.whatsapp.whatsapp", "ru.keepcoder.telegram", "com.facebook.archon"]
        if messaging.contains(where: { id.contains($0) }) { return .messaging }

        let coding = ["com.apple.terminal", "com.googlecode.iterm2", "dev.warp.warp",
                      "com.mitchellh.ghostty", "com.microsoft.vscode", "com.todesktop", // Cursor
                      "com.apple.dt.xcode", "com.jetbrains", "dev.zed.zed", "com.sublimetext"]
        if coding.contains(where: { id.contains($0) }) { return .coding }
        if title.contains("claude code") || title.contains("claude") && id.contains("terminal") { return .coding }

        let writing = ["com.apple.mail", "com.microsoft.outlook", "com.apple.iwork.pages",
                       "notion.id", "com.apple.notes", "md.obsidian"]
        if writing.contains(where: { id.contains($0) }) { return .writing }

        let browsers = ["com.apple.safari", "com.google.chrome", "company.thebrowser.browser",
                        "org.mozilla.firefox", "com.brave.browser", "company.thebrowser.dia"]
        if browsers.contains(where: { id.contains($0) }) { return .browser }

        return .general
    }

    // Mail apps, and a mail site in a browser tab. Kept apart from `category` because Notes and Pages
    // share `.writing` with Mail, and the cleanup prompt keys off that.
    var isEmail: Bool {
        let id = bundleID.lowercased()
        if ["com.apple.mail", "com.microsoft.outlook", "com.readdle.smartemail", "com.superhuman"]
            .contains(where: { id.contains($0) }) { return true }
        let title = windowTitle.lowercased()
        return category == .browser && (title.contains("gmail") || title.contains("outlook"))
    }
}

enum ContextDetector {
    // Snapshot of the frontmost app. Capture at recording start — the recording pill is
    // non-activating, so the target app stays frontmost.
    static func current() -> AppContext {
        guard let app = NSWorkspace.shared.frontmostApplication else {
            return AppContext(bundleID: "", appName: "", windowTitle: "")
        }
        let title = focusedWindowTitle(pid: app.processIdentifier) ?? ""
        let field = focusedField(pid: app.processIdentifier)
        return AppContext(
            bundleID: app.bundleIdentifier ?? "",
            appName: app.localizedName ?? "",
            windowTitle: title,
            draft: field?.text ?? "",
            fieldLabel: field?.label ?? "",
            beforeCaret: field?.beforeCaret
        )
    }

    // The focused element, for anyone who needs to come back to it — the correction watcher reads it
    // after the text lands. nil rather than a guess when Accessibility is not trusted.
    static func focusedElement() -> (element: AXUIElement, pid: pid_t)? {
        guard AXIsProcessTrusted(),
              let app = NSWorkspace.shared.frontmostApplication else { return nil }
        let pid = app.processIdentifier
        return focused(pid: pid).map { ($0, pid) }
    }

    private static func focused(pid: pid_t) -> AXUIElement? {
        var focused: CFTypeRef?
        guard AXUIElementCopyAttributeValue(
            AXUIElementCreateApplication(pid),
            kAXFocusedUIElementAttribute as CFString, &focused) == .success,
            CFGetTypeID(focused) == AXUIElementGetTypeID()
        else { return nil }
        return (focused as! AXUIElement)
    }

    // Whole value of the focused text element, plus what the field calls itself. Every read here is
    // on the path that opens the microphone, already ~150ms of the user's silence, so the whole thing
    // is bounded: a slow app gives back whatever arrived before the budget ran out.
    static func focusedText(element: AXUIElement, limit: Int = 4000) -> String? {
        for attribute in [kAXRoleAttribute, kAXSubroleAttribute] {
            var value: CFTypeRef?
            AXUIElementCopyAttributeValue(element, attribute as CFString, &value)
            if value as? String == "AXSecureTextField" { return nil }
        }
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXValueAttribute as CFString, &value) == .success,
              let text = (value as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !text.isEmpty
        else { return nil }
        // Tail rather than head: the words nearest the cursor are the ones being written about.
        return text.count <= limit ? text : String(text.suffix(limit))
    }

    // The focused field's text and its own name. Never reads a secure field: a password must not
    // reach a prompt, a log, or history. Selected text is folded in and leads, because a selection is
    // the user pointing at the words they mean.
    private static func focusedField(pid: pid_t) -> (text: String, label: String, beforeCaret: String?)? {
        let deadline = Date().addingTimeInterval(0.12)
        guard let element = focused(pid: pid) else { return nil }
        guard let text = focusedText(element: element) else { return nil }
        let beforeCaret = textBeforeCaret(element: element)

        var selection = ""
        if Date() < deadline {
            var value: CFTypeRef?
            if AXUIElementCopyAttributeValue(
                element, kAXSelectedTextAttribute as CFString, &value) == .success,
                let selected = (value as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                selected.count > 1, selected.count <= 200 {
                selection = selected
            }
        }

        var label = ""
        if Date() < deadline {
            for attribute in [kAXPlaceholderValueAttribute, kAXTitleAttribute, kAXDescriptionAttribute] {
                var value: CFTypeRef?
                guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success,
                      let phrase = (value as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                      !phrase.isEmpty, phrase.count <= 120
                else { continue }
                label = phrase
                break
            }
        }
        return (selection.isEmpty ? text : selection + " " + text, label, beforeCaret)
    }

    // The text left of the caret (or of the selection's start, which
    // the dictation replaces). Asks the field for just that range first; some fields only answer for
    // their whole value, so that is the fallback. AX ranges count UTF-16 units, hence NSString.
    static func textBeforeCaret(element: AXUIElement, limit: Int = 200) -> String? {
        var rangeValue: CFTypeRef?
        guard AXUIElementCopyAttributeValue(
            element, kAXSelectedTextRangeAttribute as CFString, &rangeValue) == .success,
            let rangeValue, CFGetTypeID(rangeValue) == AXValueGetTypeID()
        else { return nil }
        var caret = CFRange()
        guard AXValueGetValue(rangeValue as! AXValue, .cfRange, &caret), caret.location >= 0
        else { return nil }
        if caret.location == 0 { return "" }

        let start = max(0, caret.location - limit)
        var wanted = CFRange(location: start, length: caret.location - start)
        if let param = AXValueCreate(.cfRange, &wanted) {
            var piece: CFTypeRef?
            if AXUIElementCopyParameterizedAttributeValue(
                element, kAXStringForRangeParameterizedAttribute as CFString, param, &piece) == .success,
                let piece = piece as? String, (piece as NSString).length == wanted.length {
                return piece
            }
        }
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXValueAttribute as CFString, &value) == .success,
              let whole = value as? NSString, caret.location <= whole.length
        else { return nil }
        return whole.substring(with: NSRange(location: start, length: caret.location - start))
    }

    private static func focusedWindowTitle(pid: pid_t) -> String? {
        let appElement = AXUIElementCreateApplication(pid)
        var window: CFTypeRef?
        guard AXUIElementCopyAttributeValue(appElement, kAXFocusedWindowAttribute as CFString, &window) == .success,
              let window else { return nil }
        var title: CFTypeRef?
        guard AXUIElementCopyAttributeValue(window as! AXUIElement, kAXTitleAttribute as CFString, &title) == .success
        else { return nil }
        return title as? String
    }

    // What sits under a screen point (top-left origin), as `button "Mute (m)"`, and the app and window
    // it is in. Annotate pairs this with the cropped screenshot: exact where pixels are ambiguous.
    // Only titles, descriptions and static text are read, never what is typed into a field.
    static func element(at point: CGPoint) -> (element: String, place: String)? {
        guard AXIsProcessTrusted() else { return nil }
        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system, 0.1)
        var hit: AXUIElement?
        guard AXUIElementCopyElementAtPosition(system, Float(point.x), Float(point.y), &hit) == .success,
              let hit else { return nil }
        func read(_ e: AXUIElement, _ a: String) -> CFTypeRef? {
            var v: CFTypeRef?
            return AXUIElementCopyAttributeValue(e, a as CFString, &v) == .success ? v : nil
        }
        let role = read(hit, kAXRoleDescriptionAttribute) as? String ?? ""
        var name = "", node = hit
        // A bare label or icon inside a button names nothing itself, so look up a few levels.
        for _ in 0..<4 {
            let words = [kAXTitleAttribute, kAXDescriptionAttribute].compactMap { read(node, $0) as? String }
                + (read(node, kAXRoleAttribute) as? String == kAXStaticTextRole ? [read(node, kAXValueAttribute) as? String ?? ""] : [])
            if let w = words.map({ $0.trimmingCharacters(in: .whitespacesAndNewlines) }).first(where: { !$0.isEmpty }) {
                name = w.count > 80 ? String(w.prefix(80)) + "…" : w
                break
            }
            guard let up = read(node, kAXParentAttribute), CFGetTypeID(up) == AXUIElementGetTypeID() else { break }
            node = up as! AXUIElement
        }
        var pid: pid_t = 0
        AXUIElementGetPid(hit, &pid)
        let app = NSRunningApplication(processIdentifier: pid)?.localizedName ?? ""
        let window = read(hit, kAXWindowAttribute).flatMap { read($0 as! AXUIElement, kAXTitleAttribute) as? String } ?? ""
        return ([role, name.isEmpty ? "" : "\"\(name)\""].filter { !$0.isEmpty }.joined(separator: " "),
                [app, window].filter { !$0.isEmpty }.joined(separator: " · "))
    }
}

extension AppContext {
    // The words already on screen, handed to the recognizer as bias — the general mechanism behind
    // mishearing. The recognizer picks between near homophones on acoustics plus a general-English
    // model, which has no idea the user is looking at code ("query" → "quarry", "prod" → "proud"),
    // and the right word is usually already in the buffer.
    //
    // Identifiers lead, because they are what `contextualStrings` exists for. Plain words follow: in
    // a code buffer the plain lowercase words ARE the domain vocabulary, which a "distinctive shapes
    // only" filter threw away. Only words common in any English are dropped, and the list stays
    // capped, since a long one dilutes every entry.
    var draftTerms: [String] {
        var seen = Set<String>()
        var identifiers: [String] = []
        var plain: [String] = []
        for token in (fieldLabel + " " + draft).split(whereSeparator: { $0.isWhitespace }) {
            let term = token.trimmingCharacters(in: CharacterSet(charactersIn: ".,;:!?\"'()[]{}"))
            guard term.count >= 3, term.count <= 30,
                  term.contains(where: \.isLetter),
                  seen.insert(term.lowercased()).inserted
            else { continue }
            if term.dropFirst().contains(where: \.isUppercase)
                || term.contains(".") || term.contains("_") || term.contains("-") {
                identifiers.append(term)
            } else if term.count >= 4, !Self.commonWords.contains(term.lowercased()) {
                plain.append(term)
            }
        }
        let head = Array(identifiers.prefix(Self.termCap))
        return head + plain.prefix(Self.termCap - head.count)
    }

    private static let termCap = 50

    // Words common in every kind of English, so biasing toward them says nothing about the topic.
    // Only function words and generic verbs: "cache", "query", "branch", "commit" are ordinary
    // English AND domain terms, and dropping them would remove exactly the words this is for.
    static let commonWords: Set<String> = [
        "about", "after", "again", "against", "actually", "all", "also", "always", "and", "another",
        "any", "anything", "are", "around", "back", "because", "been", "before", "being", "both",
        "but", "came", "can", "come", "could", "did", "does", "doing", "done", "down", "each",
        "even", "ever", "every", "few", "first", "for", "from", "get", "gets", "getting", "give",
        "going", "gone", "good", "got", "had", "has", "have", "having", "her", "here", "him", "his",
        "how", "into", "its", "itself", "just", "keep", "kind", "know", "last", "least", "less",
        "let", "like", "little", "long", "look", "lot", "made", "make", "makes", "many", "may",
        "maybe", "might", "more", "most", "much", "must", "need", "never", "next", "not", "nothing",
        "now", "off", "once", "one", "only", "onto", "other", "our", "out", "over", "own", "part",
        "put", "quite", "rather", "really", "right", "said", "same", "say", "see", "seen", "shall",
        "she", "should", "since", "some", "something", "still", "such", "sure", "take", "than",
        "that", "the", "their", "them", "then", "there", "these", "they", "thing", "things",
        "think", "this", "those", "though", "through", "time", "too", "took", "two", "under",
        "until", "use", "used", "using", "very", "want", "was", "way", "well", "went", "were",
        "what", "when", "where", "whether", "which", "while", "who", "why", "will", "with",
        "without", "would", "yes", "yet", "you", "your",
    ]
}
