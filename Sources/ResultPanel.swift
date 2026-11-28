import AppKit
import SwiftUI

@MainActor
final class ResultModel: ObservableObject {
    enum Status: Equatable {
        case waiting            // file saved, waiting for Drive to hand back its ID
        case ready(String)      // link copied
        case noLink             // saved, but Drive never produced an ID
    }

    @Published var status = Status.waiting
    @Published var file: URL?

    var link: String? {
        if case .ready(let link) = status { return link }
        return nil
    }
}

struct ResultView: View {
    @ObservedObject var model: ResultModel
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 10) {
                statusIcon.frame(width: 22, height: 22)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(size: 14, weight: .semibold))
                    Text(subtitle)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                Button(action: close) {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .bold))
                        .frame(width: 24, height: 24)
                        .background(Color.primary.opacity(0.1), in: Circle())
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
            }

            Grid(horizontalSpacing: 8, verticalSpacing: 8) {
                GridRow {
                    action("Open", "arrow.up.right.square", enabled: model.link != nil) {
                        if let link = model.link, let url = URL(string: link) { NSWorkspace.shared.open(url) }
                    }
                    action("Preview", "play.fill", enabled: model.file != nil) {
                        if let file = model.file { NSWorkspace.shared.open(file) }
                    }
                }
                GridRow {
                    action("Copy Link", "link", enabled: model.link != nil) {
                        if let link = model.link { copyToClipboard(link) }
                    }
                    action("Show in Finder", "folder", enabled: model.file != nil) {
                        if let file = model.file { NSWorkspace.shared.activateFileViewerSelecting([file]) }
                    }
                }
            }
        }
        .padding(14)
        .frame(width: 300)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous)
            .strokeBorder(Color.white.opacity(0.25), lineWidth: 1))
        .shadow(color: .black.opacity(0.28), radius: 14, y: 6)
        .padding(22)
    }

    @ViewBuilder private var statusIcon: some View {
        switch model.status {
        case .waiting: ProgressView().controlSize(.small)
        case .ready: Image(systemName: "checkmark.circle.fill").font(.system(size: 20)).foregroundStyle(.green)
        case .noLink: Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 18)).foregroundStyle(.orange)
        }
    }

    private var title: String {
        switch model.status {
        case .waiting: return "Saving to Drive…"
        case .ready: return "Link copied to clipboard"
        case .noLink: return "Saved, but no Drive link"
        }
    }

    private var subtitle: String {
        switch model.status {
        case .waiting: return model.file?.lastPathComponent ?? ""
        case .ready: return "Plays for viewers as soon as Drive finishes uploading."
        case .noLink: return "Is the save folder inside Google Drive, and is Drive running?"
        }
    }

    private func action(_ title: String, _ symbol: String, enabled: Bool, perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            Label(title, systemImage: symbol)
                .font(.system(size: 12, weight: .medium))
                .frame(maxWidth: .infinity)
                .frame(height: 32)
                .background(Color.primary.opacity(0.1), in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.45)
    }
}

func copyToClipboard(_ text: String) {
    let pasteboard = NSPasteboard.general
    pasteboard.clearContents()
    pasteboard.setString(text, forType: .string)
}

@MainActor
final class ResultPanelController {
    let model = ResultModel()
    private let panel: FloatingPanel
    private let host: FirstMouseHostingView<ResultView>

    init() {
        var dismiss: (() -> Void)?
        host = FirstMouseHostingView(rootView: ResultView(model: model, close: { dismiss?() }))
        panel = FloatingPanel(size: host.fittingSize)
        panel.contentView = host
        dismiss = { [weak panel] in panel?.orderOut(nil) }
    }

    var windowID: CGWindowID { CGWindowID(panel.windowNumber) }

    func show(file: URL) {
        model.file = file
        model.status = .waiting
        let size = host.fittingSize
        let area = (NSScreen.main ?? NSScreen.screens[0]).visibleFrame
        panel.setFrame(NSRect(x: area.minX + 4, y: area.minY + 4, width: size.width, height: size.height),
                       display: true)
        panel.orderFrontRegardless()
    }

    func hide() { panel.orderOut(nil) }
}
