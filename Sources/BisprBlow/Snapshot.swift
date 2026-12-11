import AppKit
import SwiftUI

// `--snapshot <dir>`: renders every dashboard page to PNG at 2x, in each built-in look, and exits.
// Dev only. The windows are never ordered in, so nothing appears on screen, and screen capture is
// not an option anyway (see `PillDemo`).
//
// `active` is read by the settings, history, theme and Keychain code before anything else touches
// them, so a run sees sample data in a scratch folder and a scratch defaults domain. It must never
// read or write the user's history, theme or session: this binary shares the installed app's suite.
enum Snapshot {
    static let active = CommandLine.arguments.contains("--snapshot")

    private static let suite = "com.bisprblow.snapshot"
    static let state = FileManager.default.temporaryDirectory
        .appendingPathComponent("bisprblow-snapshot", isDirectory: true)
    static let defaults: UserDefaults = {
        UserDefaults().removePersistentDomain(forName: suite)
        return UserDefaults(suiteName: suite)!
    }()

    private static let looks: [Appearance] = [.light, .dark, .aurora, .tide, .dune, .unhinged]
    private static let window = CGSize(width: 920, height: 640)

    @MainActor
    static func run() -> Never {
        guard let flag = CommandLine.arguments.firstIndex(of: "--snapshot"),
              CommandLine.arguments.count > flag + 1 else {
            print("usage: BisprBlow --snapshot <dir>")
            exit(2)
        }
        let out = URL(fileURLWithPath: CommandLine.arguments[flag + 1], isDirectory: true)
        let fm = FileManager.default
        try? fm.removeItem(at: state)
        try? fm.createDirectory(at: state, withIntermediateDirectories: true)
        try? fm.createDirectory(at: out, withIntermediateDirectories: true)

        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)

        let settings = AppSettings.shared
        let history = HistoryStore.shared
        settings.dictionary = ["Krishin", "worktree", "Vercel", "Northwind", "Kubernetes",
                               "Rohin", "Playwright", "Dockerfile", "zsh", "Sentry"]
        UpdateChecker.shared.stage(latest: "0.3")
        let controller = DictationController()

        // Signed out with no history: the first-run Home and the Team sign-in.
        for look in looks {
            settings.appearance = look
            let name = look.rawValue.lowercased()
            render(DashboardView(controller: controller, nav: nav(.home)), to: out, "\(name)-home-new")
        }

        for entry in sampleEntries() { history.add(entry) }
        CloudClient.shared.stage(
            session: CloudSession(accessToken: "snapshot", refreshToken: "snapshot",
                                  expiresAt: .distantFuture, userID: UUID(), email: "sam@example.com"),
            org: CloudOrg(id: UUID(), name: "Northwind", role: "owner"))

        for look in looks {
            settings.appearance = look
            let name = look.rawValue.lowercased()
            // Signed in with the board failing to load, which is the Try again state.
            render(DashboardView(controller: controller, nav: nav(.home)), to: out, "\(name)-home")
            render(DashboardView(controller: controller, nav: nav(.history)), to: out, "\(name)-history")
            render(DashboardView(controller: controller, nav: nav(.dictionary)), to: out, "\(name)-dictionary")
            render(DashboardView(controller: controller, nav: nav(.team)), to: out, "\(name)-team")
            render(DashboardView(controller: controller, nav: nav(.styles)), to: out, "\(name)-styles")
            render(DashboardView(controller: controller, nav: nav(.settings)), to: out, "\(name)-settings",
                   size: CGSize(width: window.width, height: 2600))
            render(ClearHistorySheet(history: history) {}, to: out, "\(name)-clear", size: nil)
            var custom = CustomTheme.starter
            custom.name = "Harbor"
            custom.dark = look.isDark
            render(ThemeEditor(theme: custom, isNew: true, save: { _, _ in }, close: {}),
                   to: out, "\(name)-theme-editor", size: nil)
        }

        defaults.removePersistentDomain(forName: suite)
        try? fm.removeItem(at: state)
        print("wrote \(out.path)")
        exit(0)
    }

    private static func nav(_ section: DashboardView.Section) -> DashboardNav {
        let nav = DashboardNav()
        nav.section = section
        return nav
    }

    // `size` nil renders at the view's own fitting size, which is how a sheet gets its frame.
    @MainActor
    private static func render<V: View>(_ view: V, to dir: URL, _ name: String,
                                        size: CGSize? = window) {
        let host = NSHostingView(rootView: view)
        let frame = CGRect(origin: .zero, size: size ?? host.fittingSize)
        host.frame = frame
        let win = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
        win.isReleasedWhenClosed = false
        win.contentView = host
        // Lets `appearIn`, the `.task`s and their failure states finish before the picture is taken.
        RunLoop.main.run(until: Date().addingTimeInterval(1.2))
        host.layoutSubtreeIfNeeded()
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(frame.width * 2), pixelsHigh: Int(frame.height * 2),
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return }
        rep.size = frame.size
        host.cacheDisplay(in: host.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?
            .write(to: dir.appendingPathComponent("\(name).png"))
        win.contentView = nil
        win.close()
    }

    // Thirty made-up dictations spread over the last ten days, oldest first so `add` leaves the
    // newest on top.
    private static func sampleEntries() -> [DictationEntry] {
        let lines = [
            ("Can you move the standup to 10:30 tomorrow?", "Slack"),
            ("Ship the pricing page once the copy is final.", "Linear"),
            ("Ask Krishin to review the worktree changes before lunch.", "Terminal"),
            ("Thanks, that works for me.", "Mail"),
            ("Run the Playwright tests against staging and send me the failures.", "Terminal"),
            ("Let's push the launch to Thursday so design has time to finish the onboarding screens and we can test the new checkout flow end to end.", "Notes"),
            ("Add a note about the pricing change.", "Notion"),
            ("Is the Vercel deploy green?", "Slack"),
            ("Rename the Dockerfile stage to build.", "Xcode"),
            ("Book a table for four at seven.", "Messages"),
        ]
        let now = Date()
        return (0..<30).reversed().map { i in
            let (text, app) = lines[i % lines.count]
            let words = Double(text.split(separator: " ").count)
            return DictationEntry(
                id: UUID(), date: now.addingTimeInterval(-Double(i) * 7.5 * 3600 - 300),
                raw: text, cleaned: text, appName: app, bundleID: "com.example.\(app.lowercased())",
                provider: "On-device", durationSeconds: words / 2.6)
        }
    }
}
