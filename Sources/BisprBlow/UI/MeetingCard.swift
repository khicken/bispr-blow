import AppKit
import Combine
import SwiftUI

// "Meeting detected" card: its own panel, parked against the pill wherever the pill is, so it stands in
// for the dock while it is up. Click-through while empty, so the transparent panel never blocks the app
// underneath.
final class MeetingCardController {
    private let panel: NSPanel
    private var observer: AnyCancellable?

    @MainActor
    init(controller: DictationController) {
        panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 400, height: 110),
                        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = .statusBar
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        panel.ignoresMouseEvents = true
        let host = NSHostingView(rootView: MeetingCardView(controller: controller))
        host.sizingOptions = []
        host.frame = panel.contentRect(forFrameRect: panel.frame)
        panel.contentView = host
        observer = controller.$meetingOffer.sink { [weak self] on in
            guard let self else { return }
            // Twice: the hosting view moves the window when it first lays out.
            if on { self.place(); DispatchQueue.main.async { self.place() } }
            self.panel.ignoresMouseEvents = !on
        }
        panel.orderFrontRegardless()
    }

    // The card is centred in the panel with 14pt of room for the close button on each side and 19pt
    // above and below, so that margin is what the panel is shifted by to put the card against the pill.
    private func place() {
        guard let screen = NSScreen.main ?? NSScreen.screens.first else { return }
        let frame = RecordingPillController.layoutFrame(screen)
        let anchor = RecordingPillController.Anchor(rawValue: UserDefaults.standard.string(forKey: "pillAnchor") ?? "") ?? .bottomCentre
        let pillSize = PillView.size(for: .idle, anchor: anchor)
        let pill = NSRect(origin: anchor.origin(size: pillSize, in: frame), size: pillSize)
        let size = panel.frame.size
        let spot: NSPoint = switch anchor {
        case .bottomCentre: NSPoint(x: pill.midX - size.width / 2, y: pill.maxY + 4 - 19)
        case .leftCentre: NSPoint(x: pill.maxX + 4 - 14, y: pill.midY - size.height / 2)
        case .rightCentre: NSPoint(x: pill.minX - 4 + 14 - size.width, y: pill.midY - size.height / 2)
        }
        panel.setFrame(NSRect(x: min(max(spot.x, frame.minX), frame.maxX - size.width),
                              y: min(max(spot.y, frame.minY), frame.maxY - size.height),
                              width: size.width, height: size.height), display: true)
        panel.orderFrontRegardless()
    }
}

private struct MeetingCardView: View {
    @ObservedObject var controller: DictationController
    private static let cream = Color(red: 0.99, green: 0.99, blue: 0.9)

    var body: some View {
        ZStack {
            if controller.meetingOffer {
                card
                    .transition(.scale(scale: 0.92).combined(with: .opacity))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(.bjSoft, value: controller.meetingOffer)
    }

    private var card: some View {
        HStack(spacing: 14) {
            Image(systemName: "video.fill")
                .font(.bj(17, weight: .medium))
                .foregroundStyle(Color(red: 0.93, green: 0.75, blue: 0.3))
                .padding(.leading, 6)
            VStack(alignment: .leading, spacing: 3) {
                Text("Meeting detected").font(.bj(15, weight: .semibold)).foregroundStyle(.white)
                Text("Now").font(.bj(12)).foregroundStyle(.white.opacity(0.5))
            }
            Spacer(minLength: 8)
            Button { controller.startNotesFromOffer() } label: {
                HStack(spacing: 8) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 7).fill(.black)
                        Image(systemName: "waveform").font(.bj(12, weight: .semibold)).foregroundStyle(.white)
                    }
                    .frame(width: 28, height: 28)
                    Text("Start Notes").font(.bj(13, weight: .semibold)).foregroundStyle(.black)
                }
                .padding(.horizontal, 10).padding(.vertical, 7)
                .background(RoundedRectangle(cornerRadius: 11).fill(Self.cream))
            }
            .buttonStyle(.plain)
            .handCursor()
        }
        .padding(.horizontal, 16).padding(.vertical, 14)
        .frame(width: 372, height: 72)
        .background(
            RoundedRectangle(cornerRadius: 22).fill(Color(red: 0.13, green: 0.13, blue: 0.14))
                .overlay(RoundedRectangle(cornerRadius: 22).strokeBorder(.white.opacity(0.1), lineWidth: 1))
                .shadow(color: .black.opacity(0.35), radius: 8, y: 2)
        )
        .overlay(alignment: .topLeading) {
            Button { controller.meetingOffer = false } label: {
                Image(systemName: "xmark").font(.bj(10, weight: .semibold)).foregroundStyle(.white.opacity(0.75))
                    .frame(width: 24, height: 24)
                    .background(Circle().fill(Color(red: 0.2, green: 0.2, blue: 0.21))
                        .overlay(Circle().strokeBorder(.white.opacity(0.12), lineWidth: 1)))
            }
            .buttonStyle(.plain)
            .handCursor()
            .offset(x: -9, y: -9)
        }
    }
}
