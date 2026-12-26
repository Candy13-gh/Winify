import SwiftUI

// A single dismissible panel in the host. It never starts a nested event
// loop, takes keyboard focus or prevents the next Finder request.
@MainActor enum FinderNotice {
    static let panel: NSPanel = {
        let panel = NSPanel(contentRect: .zero, styleMask: [.titled, .closable, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.title = "Winify"
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.level = .floating
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        return panel
    }()

    static func show(_ title: String, _ detail: String) {
        let content = NSHostingView(rootView:
            HStack(alignment: .top, spacing: 14) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange).font(.title)
                VStack(alignment: .leading, spacing: 7) {
                    Text(title).font(.headline)
                    Text(detail).foregroundStyle(.secondary)
                        .lineLimit(10).fixedSize(horizontal: false, vertical: true)
                    HStack {
                        Spacer()
                        Button("好") { panel.orderOut(nil) }.controlSize(.regular)
                    }
                }
            }.padding(18).frame(width: 370, alignment: .leading)
        )
        panel.contentView = content
        panel.setContentSize(content.fittingSize)
        if !panel.isVisible { panel.center() }
        panel.orderFrontRegardless()
    }
}
