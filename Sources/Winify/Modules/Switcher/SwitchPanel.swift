import SwiftUI

struct SwitchStrip {
    static let width: CGFloat = 148
    static let height: CGFloat = 122
    let count: Int
    let capacity: Int

    init(count: Int, screenWidth: CGFloat) {
        self.count = count
        capacity = max(1, min(7, count, Int((screenWidth - 68) / Self.width)))
    }

    func visible(_ index: Int) -> Range<Int> {
        let left = max(0, min(count - capacity, index - capacity / 2))
        return left..<min(count, left + capacity)
    }
}

final class SwitchPanel {
    struct Item {
        let icon: NSImage
        let name: String
        let title: String
        let minimized: Bool
    }

    let panel: NSPanel
    private let items: [Item]
    private let choose: (Int) -> Void
    private let strip: SwitchStrip
    private var host: SwitchHost?

    convenience init(windows: [SwitchWindow], choose: @escaping (Int) -> Void) {
        var names = [pid_t: String]()
        let labels = DockPicker.labels(windows.map(\.title))
        let items = windows.enumerated().map { index, window in
            let app = window.app
            let pid = app.processIdentifier
            let name = names[pid] ?? DockWindows.title(nil, bundle: app.bundleURL, appName: app.localizedName)
            names[pid] = name
            return Item(icon: app.icon ?? NSWorkspace.shared.icon(forFile: "/Applications"),
                        name: name, title: labels[index], minimized: window.minimized)
        }
        self.init(items: items, choose: choose)
    }

    init(items: [Item], choose: @escaping (Int) -> Void) {
        self.items = items
        self.choose = choose
        let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
        let area = screen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1024, height: 720)
        strip = SwitchStrip(count: items.count, screenWidth: area.width)
        let width = SwitchStrip.width * CGFloat(strip.capacity) + 20
        let height = SwitchStrip.height + 20 + (strip.capacity < items.count ? 22 : 0)
        let frame = CGRect(x: floor(area.midX - width / 2), y: floor(area.midY - height / 2),
                           width: width, height: height)
        panel = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
                        backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.animationBehavior = .none
        panel.level = .popUpMenu
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary, .transient, .ignoresCycle]
    }

    func contains(_ point: CGPoint) -> Bool {
        guard let top = NSScreen.screens.first?.frame.maxY else { return false }
        return panel.isVisible && WindowLayout.convert(panel.frame, primaryTop: top).contains(point)
    }

    func show(_ index: Int) {
        let dark = panel.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let view = SwitchList(items: items, strip: strip, selected: index, choose: choose,
                              ink: Color(white: dark ? 0.97 : 0.08))
        if let host { host.rootView = view }
        else {
            let content = SwitchHost(rootView: view)
            content.sizingOptions = []
            content.frame = CGRect(origin: .zero, size: panel.frame.size)
            content.autoresizingMask = [.width, .height]
            host = content
            #if compiler(>=6.2)
            if #available(macOS 26, *) {
                let glass = NSGlassEffectView(frame: content.frame)
                glass.cornerRadius = 26
                glass.contentView = content
                panel.contentView = glass
            } else { panel.contentView = content }
            #else
            panel.contentView = content
            #endif
        }
        if !panel.isVisible { panel.orderFrontRegardless() }
    }

    func dismiss() { panel.orderOut(nil) }
}

private final class SwitchHost: NSHostingView<SwitchList> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

private struct SwitchList: View {
    let items: [SwitchPanel.Item]
    let strip: SwitchStrip
    let selected: Int
    let choose: (Int) -> Void
    let ink: Color
    @ViewState private var hovered: Int?

    var body: some View {
        #if compiler(>=6.2)
        if #available(macOS 26, *) { contents }
        else { legacy }
        #else
        legacy
        #endif
    }

    private var legacy: some View {
        contents.background(.regularMaterial, in: RoundedRectangle(cornerRadius: 26))
    }

    private var contents: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                ForEach(Array(strip.visible(selected)), id: \.self) { index in
                    let item = items[index]
                    Button { choose(index) } label: {
                        VStack(spacing: 4) {
                            Image(nsImage: item.icon).resizable().interpolation(.high).frame(width: 58, height: 58)
                                .overlay(alignment: .bottomTrailing) {
                                    if item.minimized {
                                        Circle().fill(Color(white: 0.34)).frame(width: 18, height: 18)
                                            .overlay(Circle().strokeBorder(.white.opacity(0.8), lineWidth: 1))
                                            .overlay(Capsule().fill(.white).frame(width: 9, height: 2))
                                            .accessibilityLabel("已最小化")
                                    }
                                }
                            Text(verbatim: item.title).font(.system(size: 13, weight: .medium))
                                .lineLimit(1).truncationMode(.middle).foregroundStyle(ink)
                            Text(verbatim: item.name).font(.system(size: 11)).foregroundStyle(ink.opacity(0.72)).lineLimit(1)
                        }
                        .padding(.horizontal, 10)
                        .frame(width: SwitchStrip.width - 4, height: SwitchStrip.height)
                        .background(Color.accentColor.opacity(selected == index ? 0.19 : hovered == index ? 0.09 : 0),
                                    in: RoundedRectangle(cornerRadius: 17))
                        .overlay(RoundedRectangle(cornerRadius: 17)
                            .strokeBorder(selected == index ? Color.accentColor : .clear, lineWidth: 2))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).padding(.horizontal, 2)
                    .onHover { inside in hovered = inside ? index : nil }
                }
            }
            if strip.capacity < items.count {
                Text("\(selected + 1) / \(items.count)").font(.caption).monospacedDigit()
                    .foregroundStyle(ink.opacity(0.72)).frame(height: 22)
            }
        }.padding(10)
    }
}
