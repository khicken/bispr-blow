import AppKit
import Combine
import SwiftUI

// "Meeting detected" card: its own panel at the top right, slides in when a meeting app takes the mic.
// Click-through while empty, so the transparent panel never blocks the app underneath.
final class MeetingCardController {
    private let panel: NSPanel
    private var observer: AnyCancellable?

    @MainActor
    init(controller: DictationController) {
        panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 400, height: 120),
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

    private func place() {
        guard let screen = NSScreen.main ?? NSScreen.screens.first else { return }
        let frame = screen.visibleFrame
        panel.setFrame(NSRect(x: frame.maxX - 408, y: frame.maxY - 128, width: 400, height: 120), display: true)
        panel.orderFrontRegardless()
    }
}

private struct MeetingCardView: View {
    @ObservedObject var controller: DictationController
    private static let cream = Color(red: 0.99, green: 0.99, blue: 0.9)

    var body: some View {
        ZStack(alignment: .topTrailing) {
            if controller.meetingOffer {
                card
                    .transition(.move(edge: .trailing).combined(with: .opacity))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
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
        .padding(.top, 12).padding(.leading, 14)
    }
}
