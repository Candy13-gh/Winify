import SwiftUI

// The system Dock label is a 26 pt capsule with a regular 14 pt caption.
// Size the panel with the same typeface and insets as the hosted SwiftUI rows.
enum DockMetrics {
    static let font = NSFont.systemFont(ofSize: 14, weight: .regular)
    static let line: CGFloat = 26
    static let inset: CGFloat = 5
    static let padding: CGFloat = 9
    static let separator: CGFloat = 1
    static let iconSpacing: CGFloat = 6
    static let closeTarget: CGFloat = 24
    static let closeInset = padding + (WindowAppIcon.Size.compact.rawValue - closeTarget) / 2
    static let radius: CGFloat = line / 2
    static let maxRows = 10

    static func body(title: String, labels: [String]) -> CGSize {
        func width(_ text: String) -> CGFloat {
            (text as NSString).size(withAttributes: [.font: font]).width
        }
        let longest = labels.map { width($0) + WindowAppIcon.Size.compact.rawValue + iconSpacing }.max() ?? 0
        let content = max(width(title), longest + closeTarget)
        return CGSize(width: min(360, max(146, ceil(content) + 2 * (padding + inset))),
                      height: inset + line * CGFloat(min(labels.count, maxRows) + 1) + separator)
    }
}

enum DockHover: Equatable {
    case row(Int)
    case close(Int)

    var index: Int {
        switch self {
        case .row(let index), .close(let index): return index
        }
    }
}

final class DockPicker {
    static func labels(_ titles: [String]) -> [String] {
        let clean = titles.map { $0.split(whereSeparator: \.isNewline).joined(separator: " ")
                .trimmingCharacters(in: .whitespaces) }
        let counts = Dictionary(grouping: clean, by: { $0 }).mapValues(\.count)
        return clean.enumerated().map { index, name in
            if name.isEmpty { return "窗口 \(index + 1)" }
            return counts[name] == 1 ? name : "\(name)（\(index + 1)）"
        }
    }

    let panel: NSPanel
    private let target: DockWindows
    private let worker: DispatchQueue
    private var placement: DockPlacement?
    private var screenFrame = CGRect.zero
    private var priorFrame: CGRect?
    private(set) var visibleIndices: [Int]
    private var closing = Set<Int>()
    private var completion: ((DockSelection?) -> Void)?
    private var monitors: [Any] = []
    private var timer: Timer?
    private let fadeDuration: TimeInterval
    private var exit: (start: TimeInterval, alpha: CGFloat)?

    init(_ target: DockWindows, worker: DispatchQueue = .global(qos: .userInitiated),
         reduceMotion: Bool = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion) {
        fadeDuration = reduceMotion ? 0 : 0.15
        self.worker = worker
        visibleIndices = Array(target.windows.indices)
        self.target = target
        panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                        backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.acceptsMouseMovedEvents = true
        panel.animationBehavior = .none
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.popUpMenu.rawValue + 1)
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary, .transient, .ignoresCycle]
    }

    // The event tap and global monitor both see screen coordinates from CG.
    func keepsOpen(at point: CGPoint, flags: CGEventFlags) -> Bool {
        panel.isVisible && !target.app.isTerminated && DockClick.plain(flags) && target.icon.contains(point)
    }

    func consumesClick(at point: CGPoint, flags: CGEventFlags) -> Bool {
        visibleIndices.count > 1 && keepsOpen(at: point, flags: flags)
    }

    func show(_ completion: @escaping (DockSelection?) -> Void) {
        let screens = NSScreen.screens
        guard let top = screens.first?.frame.maxY else { completion(nil); return }
        let icon = WindowLayout.convert(target.icon, primaryTop: top)
        guard let screen = screens.first(where: { $0.frame.contains(CGPoint(x: icon.midX, y: icon.midY)) })
        else { completion(nil); return }
        configure(icon: icon, screen: screen.visibleFrame, completion: completion)
        panel.orderFrontRegardless()

        let events: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown, .keyDown]
        if let monitor = NSEvent.addGlobalMonitorForEvents(matching: events, handler: { [weak self] event in
            if event.type == .leftMouseDown, let click = event.cgEvent,
               self?.keepsOpen(at: click.location, flags: click.flags) == true { return }
            if event.type != .keyDown || event.keyCode == 53 { self?.dismiss() }
        }) { monitors.append(monitor) }
        if let monitor = NSEvent.addLocalMonitorForEvents(matching: events, handler: { [weak self] event in
            if event.type == .keyDown {
                if event.keyCode == 53 { self?.dismiss(); return nil }
            } else if event.window !== self?.panel { self?.dismiss() }
            return event
        }) { monitors.append(monitor) }

        // Track only while open. Crossing to another tile must not eat its click.
        let watch = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
            self?.track(NSEvent.mouseLocation)
        }
        RunLoop.main.add(watch, forMode: .common)
        timer = watch
    }

    @discardableResult
    func configure(icon: CGRect, screen: CGRect, hover: DockHover? = nil,
                   completion: @escaping (DockSelection?) -> Void = { _ in }) -> DockPlacement {
        self.completion = completion
        screenFrame = screen
        return render(icon: icon, hover: hover)
    }

    @discardableResult
    private func render(icon: CGRect, hover: DockHover? = nil) -> DockPlacement {
        // Capture the mapping for this view. A delayed click must never be
        // redirected to the row that shifted into a closed window's place.
        let indices = visibleIndices
        let windows = indices.map { target.windows[$0] }
        let title = DockWindows.title(target.dockTitle, bundle: target.app.bundleURL, appName: target.app.localizedName)
        let labels = Self.labels(windows.map(\.title))
        var size = DockMetrics.body(title: title, labels: labels)
        if let placement {
            size.width = placement.frame.width - (placement.edge == .bottom ? 0 : DockPlacement.tip)
        }
        let placement = DockPlacement(icon: icon, screen: screenFrame, body: size)
        self.placement = placement
        let dark = panel.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let list = DockList(title: title, appIcon: WindowAppIcon.image(for: target.app),
                            labels: labels, windows: windows,
                            placement: placement, ink: Color(white: dark ? 0.96 : 0.12),
                            hover: hover) { [weak self] selection in
            switch selection {
            case .activate(let row): self?.dismiss(.activate(indices[row]))
            case .close(let row): self?.close(indices[row])
            }
        }
        panel.setFrame(placement.frame, display: false)
        let content = DockHostingView(rootView: list)
        #if compiler(>=6.2)
        if #available(macOS 26, *) {
            panel.contentView = Self.glass(around: content, placement: placement)
        } else {
            panel.contentView = content
        }
        #else
        panel.contentView = content
        #endif
        return placement
    }

    #if compiler(>=6.2)
    // Let AppKit merge the glass surfaces. A material behind the list
    // would obscure the backdrop that the glass is supposed to refract.
    @available(macOS 26, *)
    private static func glass(around content: NSView, placement: DockPlacement) -> NSView {
        let bounds = CGRect(origin: .zero, size: placement.frame.size)
        // Match the material across all three pieces without fading the content.
        let workspace = NSWorkspace.shared
        let strongerContrast = workspace.accessibilityDisplayShouldReduceTransparency ||
            workspace.accessibilityDisplayShouldIncreaseContrast
        let style: NSGlassEffectView.Style = strongerContrast ? .regular : .clear
        let container = NSGlassEffectContainerView(frame: bounds)
        container.spacing = 4
        let group = NSView(frame: bounds)
        let depth = DockPlacement.tip
        var body = bounds
        let point: CGPoint
        let direction: CGVector
        switch placement.edge {
        case .bottom:
            body.origin.y += depth
            body.size.height -= depth
            point = CGPoint(x: placement.arrow, y: body.minY)
            direction = CGVector(dx: 0, dy: -1)
        case .left:
            body.origin.x += depth
            body.size.width -= depth
            point = CGPoint(x: body.minX, y: bounds.height - placement.arrow)
            direction = CGVector(dx: -1, dy: 0)
        case .right:
            body.size.width -= depth
            point = CGPoint(x: body.maxX, y: bounds.height - placement.arrow)
            direction = CGVector(dx: 1, dy: 0)
        }
        // Two overlapping rounded pieces taper to the tip. Keep each view
        // axis aligned so AppKit can lay it out and fuse it into the body.
        func addTip(radius: CGFloat, offset: CGFloat) {
            let center = CGPoint(x: point.x + direction.dx * offset, y: point.y + direction.dy * offset)
            let part = NSGlassEffectView(frame: CGRect(x: center.x - radius, y: center.y - radius,
                                                       width: 2 * radius, height: 2 * radius))
            part.style = style
            part.cornerRadius = radius
            group.addSubview(part)
        }
        addTip(radius: 10, offset: -6)
        addTip(radius: 3.5, offset: depth - 3.5)
        let glass = NSGlassEffectView(frame: body)
        glass.style = style
        glass.cornerRadius = DockMetrics.radius
        content.frame = glass.bounds
        content.autoresizingMask = [.width, .height]
        glass.contentView = content
        group.addSubview(glass)
        container.contentView = group
        return container
    }
    #endif

    private func close(_ index: Int) {
        guard panel.isVisible, visibleIndices.contains(index), closing.insert(index).inserted else { return }
        worker.async { [weak self, target] in
            target.perform(.close(index))
            DispatchQueue.main.async { [weak self] in
                self?.closing.remove(index)
                self?.refreshAfterClose(index, attempt: 0)
            }
        }
    }

    // Some apps animate the close or briefly keep the old AX window alive.
    // Retry the read only, never the press.
    private func refreshAfterClose(_ index: Int, attempt: Int) {
        guard panel.isVisible, visibleIndices.contains(index) else { return }
        worker.async { [weak self, target] in
            let open = target.openIndices()
            DispatchQueue.main.async { [weak self] in
                guard let self, self.panel.isVisible, let placement = self.placement else { return }
                if let open {
                    let remaining = self.visibleIndices.filter(open.contains)
                    if remaining != self.visibleIndices {
                        self.visibleIndices = remaining
                        guard !remaining.isEmpty else { self.dismiss(); return }
                        self.priorFrame = placement.frame
                        self.render(icon: placement.icon)
                    }
                }
                if self.visibleIndices.contains(index), attempt < 5 {
                    let delay = 0.08 * Double(1 << attempt)
                    DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                        self?.refreshAfterClose(index, attempt: attempt + 1)
                    }
                }
            }
        }
    }

    private func cancelExit() {
        guard let exit else { return }
        panel.alphaValue = exit.alpha
        self.exit = nil
    }

    // Drive the fade from the existing pointer timer. No delayed completion
    // can hide the panel after the pointer returns or switches Dock tiles.
    func track(_ point: CGPoint, now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        guard !target.app.isTerminated, panel.isVisible, let placement else { dismiss(); return }
        switch placement.region(point) {
        case .inside:
            priorFrame = nil
            cancelExit()
        case .otherTile: dismiss()
        case .outside:
            // Shrinking away from a stationary pointer is not a mouse exit.
            if priorFrame?.contains(point) == true { cancelExit(); return }
            priorFrame = nil
            guard let exit else {
                // Keep the existing grace period for crossing the gap to the list.
                exit = (now + 0.16, panel.alphaValue)
                return
            }
            let elapsed = now - exit.start
            guard elapsed > 0 else { return }
            guard elapsed < fadeDuration else { dismiss(); return }
            let t = elapsed / fadeDuration
            panel.alphaValue = exit.alpha * (1 - t * t * (3 - 2 * t))
        }
    }

    func dismiss(_ selection: DockSelection? = nil) {
        timer?.invalidate()
        timer = nil
        monitors.forEach(NSEvent.removeMonitor)
        monitors.removeAll()
        let done = completion
        completion = nil
        panel.orderOut(nil)
        cancelExit()
        done?(selection)
    }
}

// Geometry in AppKit screen coordinates. Keep the arrow aligned when the
// bubble needs to slide inwards near a screen corner.
struct DockPlacement {
    enum Edge { case bottom, left, right }
    enum Region { case inside, otherTile, outside }
    static let tip: CGFloat = 7
    static let bottomGap: CGFloat = 3
    let icon: CGRect
    let frame: CGRect
    let edge: Edge
    let arrow: CGFloat

    init(icon: CGRect, screen: CGRect, body: CGSize) {
        self.icon = icon
        let left = icon.minX - screen.minX, right = screen.maxX - icon.maxX
        let bottom = icon.minY - screen.minY
        edge = bottom <= min(left, right) ? .bottom : (left < right ? .left : .right)
        func clamp(_ value: CGFloat, _ low: CGFloat, _ high: CGFloat) -> CGFloat {
            max(low, min(value, high))
        }
        if edge == .bottom {
            let x = clamp(icon.midX - body.width / 2, screen.minX + 4, screen.maxX - body.width - 4)
            frame = CGRect(x: x, y: icon.maxY + Self.bottomGap, width: body.width, height: body.height + Self.tip)
            arrow = clamp(icon.midX - x, 22, body.width - 22)
        } else {
            let width = body.width + Self.tip
            let y = clamp(icon.midY - body.height / 2, screen.minY + 4, screen.maxY - body.height - 4)
            frame = CGRect(x: edge == .left ? icon.maxX : icon.minX - width, y: y,
                           width: width, height: body.height)
            arrow = clamp(frame.maxY - icon.midY, 22, body.height - 22)
        }
    }

    func region(_ point: CGPoint) -> Region {
        if frame.contains(point) || icon.contains(point) { return .inside }
        switch edge {
        case .bottom:
            // Keep the route from the tile to the pointer open across the gap.
            if point.y >= icon.maxY && point.y < frame.minY &&
                point.x >= icon.minX && point.x < icon.maxX { return .inside }
            if point.y <= icon.maxY && (point.x < icon.minX || point.x >= icon.maxX) { return .otherTile }
        case .left, .right:
            let inDock = edge == .left ? point.x <= icon.maxX : point.x >= icon.minX
            if inDock && (point.y < icon.minY || point.y >= icon.maxY) { return .otherTile }
        }
        return .outside
    }
}

private final class DockHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

// Draw a single outline for the glass, including the curved pointer. Rotate
// the bottom edge into place for a vertical Dock.
private struct DockBubble: Shape {
    let edge: DockPlacement.Edge
    let arrow: CGFloat

    func path(in rect: CGRect) -> Path {
        let vertical = edge != .bottom
        let w = vertical ? rect.height : rect.width
        let h = vertical ? rect.width : rect.height
        let base = h - DockPlacement.tip
        let top: CGFloat = 0, l: CGFloat = 0, r = w
        let radius = DockMetrics.radius
        let a = min(r - radius - 8, max(l + radius + 8, arrow))
        var path = Path()
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            switch edge {
            case .bottom: return CGPoint(x: x, y: y)
            case .left: return CGPoint(x: h - y, y: x)
            case .right: return CGPoint(x: y, y: x)
            }
        }
        path.move(to: p(l + radius, top))
        path.addLine(to: p(r - radius, top))
        path.addQuadCurve(to: p(r, top + radius), control: p(r, top))
        path.addLine(to: p(r, base - radius))
        path.addQuadCurve(to: p(r - radius, base), control: p(r, base))
        path.addLine(to: p(a + 8, base))
        path.addCurve(to: p(a, h), control1: p(a + 5, base), control2: p(a + 2, h))
        path.addCurve(to: p(a - 8, base), control1: p(a - 2, h), control2: p(a - 5, base))
        path.addLine(to: p(l + radius, base))
        path.addQuadCurve(to: p(l, base - radius), control: p(l, base))
        path.addLine(to: p(l, top + radius))
        path.addQuadCurve(to: p(l + radius, top), control: p(l, top))
        path.closeSubpath()
        return path
    }
}

private struct DockList: View {
    let title: String
    let appIcon: NSImage
    let labels: [String]
    let windows: [DockWindows.Window]
    let placement: DockPlacement
    let ink: Color
    @ViewState var hover: DockHover? = nil
    let select: (DockSelection) -> Void
    @Environment(\.displayScale) private var scale

    var body: some View {
        #if compiler(>=6.2)
        if #available(macOS 26, *) {
            contents
        } else {
            legacyBubble
        }
        #else
        legacyBubble
        #endif
    }

    private var contents: some View {
        VStack(spacing: 0) {
            Group {
                if labels.count > DockMetrics.maxRows {
                    ScrollViewReader { proxy in
                        ScrollView { rows }
                            .onAppear { proxy.scrollTo(labels.count - 1, anchor: .bottom) }
                    }
                }
                else { rows }
            }
            .frame(height: DockMetrics.line * CGFloat(min(labels.count, DockMetrics.maxRows)))
            ink.opacity(0.2).frame(height: 1 / scale).frame(height: DockMetrics.separator, alignment: .bottom)
                .padding(.horizontal, DockMetrics.padding)
            Text(verbatim: title).font(Font(DockMetrics.font)).foregroundStyle(ink).lineLimit(1)
                .padding(.horizontal, DockMetrics.padding).frame(maxWidth: .infinity).frame(height: DockMetrics.line)
        }
        .padding(.horizontal, DockMetrics.inset).padding(.top, DockMetrics.inset)
    }

    private var legacyBubble: some View {
        let bubble = DockBubble(edge: placement.edge, arrow: placement.arrow)
        return contents
            .padding(.bottom, placement.edge == .bottom ? DockPlacement.tip : 0)
            .padding(.leading, placement.edge == .left ? DockPlacement.tip : 0)
            .padding(.trailing, placement.edge == .right ? DockPlacement.tip : 0)
            .frame(width: placement.frame.width, height: placement.frame.height)
            .clipShape(bubble)
            .background { surface(bubble) }
    }

    private func surface(_ bubble: DockBubble) -> some View {
        // Keep the pointer and body on one continuous material surface.
        bubble.fill(.regularMaterial)
            .overlay(bubble.fill(LinearGradient(colors: [.white.opacity(0.13), .clear, .black.opacity(0.035)],
                                                startPoint: .top, endPoint: .bottom)))
            .overlay(bubble.stroke(LinearGradient(colors: [.white.opacity(0.65), .white.opacity(0.12)],
                                                  startPoint: .top, endPoint: .bottom), lineWidth: 2)
                .clipShape(bubble))
            .overlay(bubble.stroke(.primary.opacity(0.2), lineWidth: 0.7))
    }

    private var rows: some View {
        VStack(spacing: 0) {
            ForEach(labels.indices, id: \.self) { index in
                HStack(spacing: 0) {
                    Button { select(.activate(index)) } label: {
                        HStack(spacing: DockMetrics.iconSpacing) {
                            WindowAppIcon(image: appIcon, size: .compact, minimized: windows[index].minimized)
                                .fixedSize()
                            Text(verbatim: labels[index]).lineLimit(1).truncationMode(.middle)
                        }
                        .font(Font(DockMetrics.font))
                        .padding(.leading, DockMetrics.padding)
                        .padding(.trailing, DockMetrics.padding - DockMetrics.closeInset)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .frame(height: DockMetrics.line)
                        .foregroundStyle(hover?.index == index ? Color.white : ink)
                        .contentShape(Rectangle())
                    }
                    let showClose = hover?.index == index && windows[index].canClose
                    DockCloseLight(label: labels[index], showCross: hover == .close(index)) {
                        select(.close(index))
                    }
                    .opacity(showClose ? 1 : 0)
                    .allowsHitTesting(showClose)
                    .accessibilityHidden(!showClose)
                    .onHover { inside in
                        guard windows[index].canClose else { return }
                        if inside { hover = .close(index) }
                        else if hover == .close(index) { hover = .row(index) }
                    }
                    .padding(.trailing, DockMetrics.closeInset)
                }
                .buttonStyle(.plain)
                .contentShape(Rectangle())
                .background(hover?.index == index ? Color.accentColor : .clear, in: RoundedRectangle(cornerRadius: 10))
                .onHover { inside in
                    // Entering from the right can deliver the button event first.
                    if inside {
                        if hover?.index != index { hover = .row(index) }
                    } else if hover?.index == index { hover = nil }
                }
            }
        }
    }
}

private struct DockCloseLight: View {
    let label: String
    let showCross: Bool
    let close: () -> Void

    var body: some View {
        let red = Color(.sRGB, red: 1, green: 95.0 / 255, blue: 87.0 / 255)
        let ink = Color(.sRGB, red: 0.38, green: 0.04, blue: 0.03)
        Button(action: close) {
            Circle().fill(red)
                .overlay(Circle().strokeBorder(ink.opacity(0.22), lineWidth: 0.5))
                .frame(width: 14, height: 14)
                .overlay {
                    if showCross {
                        Image(systemName: "xmark").font(.system(size: 8, weight: .bold)).foregroundStyle(ink)
                    }
                }
                .frame(width: DockMetrics.closeTarget, height: DockMetrics.line)
                .contentShape(Rectangle())
        }
        .accessibilityLabel("关闭窗口 \(label)")
    }
}
