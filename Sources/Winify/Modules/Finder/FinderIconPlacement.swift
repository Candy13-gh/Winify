import AppKit
import Carbon

// In Finder's icon view, positions are icon centers in document coordinates.
struct FinderIconGrid {
    let visible: CGRect
    let size: CGFloat
    let occupied: [CGPoint]

    // Infer each axis independently from repeated gaps. In a sparse folder
    // use the default pitch, keeping the grid aligned with existing rows.
    private func axis(_ values: [CGFloat], first: CGFloat) -> (CGFloat, CGFloat) {
        let first = first.rounded()
        let coordinates = Set(values.map { Int($0.rounded()) }).sorted()
        let usual = Int(size) + 48
        var gaps = [Int: Int]()
        for (a, b) in zip(coordinates, coordinates.dropFirst()) where (Int(size) + 16...usual + 48).contains(b - a) {
            gaps[b - a, default: 0] += 1
        }
        let pitch = CGFloat(gaps.keys.max {
            gaps[$0] == gaps[$1] ? abs($0 - usual) > abs($1 - usual) : gaps[$0]! < gaps[$1]!
        } ?? usual)
        let offsets = coordinates.map { (CGFloat($0) - first).remainder(dividingBy: pitch) }
        let counts = Dictionary(grouping: offsets, by: { $0 }).mapValues(\.count)
        let offset = counts.keys.max { counts[$0] == counts[$1] ? abs($0) > abs($1) : counts[$0]! < counts[$1]! }
        return (first + (offset ?? 0), pitch)
    }

    func destinations(near point: CGPoint, count: Int) -> [CGPoint] {
        guard (1...32).contains(count), visible.contains(point), (16...512).contains(size),
              visible.width <= 16384, visible.height <= 16384 else { return [] }
        let (x0, dx) = axis(occupied.map(\.x), first: 10 + (size + 48) / 2)
        let (y0, dy) = axis(occupied.map(\.y), first: 14 + size / 2)
        let left = max(0, visible.minX) + size / 2
        let top = max(0, visible.minY) + size / 2
        let x1 = x0 + ceil((left - x0) / dx) * dx
        let y1 = y0 + ceil((top - y0) / dy) * dy
        var candidates = [CGPoint]()
        for y in stride(from: y1, through: min(32767, visible.maxY - size / 2 - 24), by: dy) {
            for x in stride(from: x1, through: min(32767, visible.maxX - size / 2), by: dx) {
                candidates.append(CGPoint(x: x, y: y))
            }
        }
        func distance(_ p: CGPoint) -> CGFloat {
            let x = p.x - point.x, y = p.y - point.y
            return x * x + y * y
        }
        candidates.sort { distance($0) < distance($1) }
        var free = [CGPoint]()
        for p in candidates {
            if occupied.contains(where: { abs($0.x - p.x) < dx - 2 && abs($0.y - p.y) < dy - 2 }) { continue }
            free.append(p)
            if free.count == count { return free }
        }
        return [] // Don't scatter a batch across an already full window.
    }
}

// Only reposition confirmed outputs of a background menu action. Finder
// still performs the file operation, including conflict handling and undo.
struct FinderIconPlacement {
    typealias Descriptor = NSAppleEventDescriptor
    let folder: URL
    let point: CGPoint
    let time: TimeInterval
    let ae: FinderEvents

    init?(folder: URL, point: CGPoint?, time: TimeInterval, pid: pid_t) {
        guard let point, point.x.isFinite, point.y.isFinite, !FinderMove.isDesktop(folder) else { return nil }
        self.folder = folder
        self.point = point
        self.time = time
        ae = FinderEvents(pid: pid)
    }

    private struct View {
        let container: Descriptor
        let items: Descriptor
        let size: CGFloat
        let paths: [String]
    }

    private func view() throws -> View? {
        // Resolve the front window's target once. Never write through a
        // reference to "window 1", which could change during the operation.
        // Bound the entire layout lookup so a slow view cannot hold up Paste.
        var ae = self.ae
        ae.deadline = ProcessInfo.processInfo.systemUptime + 0.12
        let window = try ae.specifier(0x62726F77, form: OSType(formAbsolutePosition), key: Descriptor(int32: 1)) // brow
        let target = try ae.get(ae.property(0x66767467, of: window)) // fvtg
        guard FinderMove.matchesDestination(try ae.get(target, as: typeFileURL).fileURLValue, folder: folder),
              try ae.get(ae.property(0x70766577, of: window)).enumCodeValue == 0x69636E76 else { return nil } // pvew = icnv
        let options = try ae.property(0x69636F70, of: window) // icop
        let order = try ae.get(ae.property(0x69617272, of: options)).enumCodeValue // iarr
        guard order == 0x6E617272 || order == 0x67726461 else { return nil } // narr, grda
        let size = try ae.get(ae.property(0x6C766973, of: options)).int32Value // lvis
        let count = ae.event(kAECoreSuite, kAECountElements)
        count.setParam(target, forKeyword: keyDirectObject)
        count.setParam(Descriptor(typeCode: cObject), forKeyword: keyAEObjectClass)
        guard let total = try ae.send(count).paramDescriptor(forKeyword: keyDirectObject)?.int32Value,
              (0...1024).contains(total) else { return nil }
        var ordinal = OSType(kAEAll)
        guard let all = Descriptor(descriptorType: DescType(typeAbsoluteOrdinal), bytes: &ordinal, length: 4)
        else { return nil }
        let items = try ae.specifier(cObject, form: OSType(formAbsolutePosition), key: all, container: target)
        let urls = try ae.get(ae.property(0x7055524C, of: items)) // pURL
        var paths = [String]()
        for i in 0..<Int(total) {
            guard let text = urls.atIndex(i + 1)?.stringValue, let url = URL(string: text), url.isFileURL else { return nil }
            paths.append(url.path)
        }
        guard paths.count == urls.numberOfItems else { return nil }
        return View(container: target, items: items, size: CGFloat(size), paths: paths)
    }

    struct Paste {
        let placement: FinderIconPlacement
        let before: Set<String>
        let count: Int

        func outputs(_ selection: [URL]) -> Bool {
            selection.count == count && Set(selection.map(\.path)).count == count && selection.allSatisfy {
                !before.contains($0.path) && FinderMove.matchesDestination($0.deletingLastPathComponent(), folder: placement.folder)
            }
        }

        func finish() async {
            for _ in 0..<12 {
                try? await Task.sleep(for: .milliseconds(55))
                guard placement.active else { return }
                do {
                    let ae = placement.ae
                    guard let list = try ae.send(ae.selectionRequest()).paramDescriptor(forKeyword: keyDirectObject),
                          list.numberOfItems == count else { continue }
                    let urls = (1...count).compactMap { list.atIndex($0)?.fileURLValue }
                    if outputs(urls) {
                        _ = try placement.place(urls)
                        return
                    }
                } catch { return }
            }
        }
    }

    private var active: Bool {
        FinderMove.uninterrupted(since: time) && NSWorkspace.shared.frontmostApplication?.processIdentifier == ae.pid
    }

    func preparePaste(count: Int) -> Paste? {
        let finder = Descriptor(processIdentifier: ae.pid)
        guard (1...32).contains(count), active,
              AEDeterminePermissionToAutomateTarget(finder.aeDesc, kAECoreSuite, kAEGetData, false) == noErr,
              let current = try? view() else { return nil }
        return Paste(placement: self, before: Set(current.paths), count: count)
    }

    // AX uses global top-left screen coordinates. The document group moves
    // inside the viewport when scrolled. Discard hits outside the file area.
    private func canvas() -> (CGRect, CGPoint)? {
        let root = AXUIElementCreateApplication(ae.pid)
        AXUIElementSetMessagingTimeout(root, 0.05)
        var hit: AXUIElement?
        guard AXUIElementCopyElementAtPosition(root, Float(point.x), Float(point.y), &hit) == .success,
              var node = hit else { return nil }
        var document: CGRect?
        for _ in 0..<10 {
            let role = FinderMove.attribute(node, kAXRoleAttribute) as? String
            if role == kAXScrollAreaRole {
                guard let frame = GreenButton.frame(of: node), frame.contains(point),
                      let focused = FinderMove.attribute(root, kAXFocusedWindowAttribute),
                      let window = FinderMove.attribute(node, kAXWindowAttribute), CFEqual(window, focused)
                else { return nil }
                var origin = frame.origin
                if let doc = document, doc.width >= frame.width - 20, doc.height >= frame.height - 20 {
                    origin = doc.origin
                }
                return (frame.offsetBy(dx: -origin.x, dy: -origin.y),
                        CGPoint(x: point.x - origin.x, y: point.y - origin.y))
            }
            if role == kAXGroupRole || role == "AXLayoutArea" { document = GreenButton.frame(of: node) }
            guard let parent = FinderMove.attribute(node, kAXParentAttribute),
                  CFGetTypeID(parent) == AXUIElementGetTypeID() else { return nil }
            node = parent as! AXUIElement
        }
        return nil
    }

    private func decode(_ value: Descriptor?) -> CGPoint? {
        guard let value, value.descriptorType == typeQDPoint, value.data.count == 4 else { return nil }
        return value.data.withUnsafeBytes {
            CGPoint(x: Int($0.loadUnaligned(fromByteOffset: 2, as: Int16.self)),
                    y: Int($0.loadUnaligned(as: Int16.self)))
        }
    }

    func place(_ files: [URL]) throws -> Bool {
        guard active, let (visible, local) = canvas() else { return false }
        return try place(files, visible: visible, local: local)
    }

    func place(_ files: [URL], visible: CGRect, local: CGPoint) throws -> Bool {
        guard !files.isEmpty, let current = try view() else { return false }
        let outputs = Set(files.map(\.path))
        guard outputs.isSubset(of: Set(current.paths)) else { return false }
        let positions = try ae.get(ae.property(OSType(pPosition), of: current.items))
        guard positions.numberOfItems == current.paths.count else { return false }
        var occupied = [CGPoint]()
        for (i, path) in current.paths.enumerated() where !outputs.contains(path) {
            guard let p = decode(positions.atIndex(i + 1)) else { return false }
            occupied.append(p)
        }
        let grid = FinderIconGrid(visible: visible, size: current.size, occupied: occupied)
        let places = grid.destinations(near: local, count: files.count)
        guard places.count == files.count else { return false }
        for (file, p) in zip(files, places) {
            guard active, let y = Int16(exactly: p.y), let x = Int16(exactly: p.x) else { return false }
            let item = try ae.specifier(cObject, form: OSType(formName), key: Descriptor(string: file.lastPathComponent),
                                        container: current.container)
            // The Finder dictionary uses QuickDraw points (vertical, horizontal).
            var coordinates = [y, x]
            guard let position = Descriptor(descriptorType: DescType(typeQDPoint), bytes: &coordinates, length: 4)
            else { return false }
            try ae.set(ae.property(OSType(pPosition), of: item), to: position)
        }
        return true
    }
}
