import Foundation
import Carbon.HIToolbox

struct KeyboardSource: Equatable {
    static let abc = "com.apple.keylayout.ABC"
    let id: String
    let language: String?

    init(id: String, primary: String?) {
        self.id = id
        let base = primary?.split(whereSeparator: { $0 == "-" || $0 == "_" }).first?.lowercased()
        language = base == "und" ? nil : base
    }
}

struct InputHistory {
    var lastNonABC: String?
    var lastByLanguage: [String: String] = [:]

    mutating func remember(_ source: KeyboardSource) {
        if source.id != KeyboardSource.abc { lastNonABC = source.id }
        if let language = source.language { lastByLanguage[language] = source.id }
    }

    func target(_ action: InputShortcut, from current: KeyboardSource,
                in sources: [KeyboardSource]) -> String? {
        switch action {
        case .cycleAll:
            return next(after: current.id, in: sources.map(\.id))
        case .toggleABC:
            if current.id == KeyboardSource.abc {
                return (sources.first { $0.id == lastNonABC } ??
                        sources.first { $0.id != KeyboardSource.abc })?.id
            }
            return sources.first { $0.id == KeyboardSource.abc }?.id
        case .sameLanguage:
            guard let language = current.language else { return nil }
            return next(after: current.id, in: sources.filter { $0.language == language }.map(\.id))
        case .nextLanguage:
            guard let language = current.language else { return nil }
            var seen = Set<String>()
            let languages = sources.compactMap(\.language).filter { seen.insert($0).inserted }
            guard let next = next(after: language, in: languages) else { return nil }
            let group = sources.filter { $0.language == next }
            return (group.first { $0.id == lastByLanguage[next] } ?? group.first)?.id
        }
    }

    private func next(after current: String, in values: [String]) -> String? {
        guard values.count > 1, let index = values.firstIndex(of: current) else { return nil }
        return values[(index + 1) % values.count]
    }
}

// All TIS calls run on the main thread, outside the event tap. Resolve the
// enabled list afresh so a removed layout is never re-enabled by a shortcut.
final class InputSources {
    private var history = InputHistory()
    private var lastStep: (from: String, to: String, history: InputHistory)?
    private var observer: NSObjectProtocol?

    init() {
        rememberCurrent()
        let changed = Notification.Name(kTISNotifySelectedKeyboardInputSourceChanged as String)
        observer = DistributedNotificationCenter.default().addObserver(forName: changed, object: nil,
            queue: .main) { [weak self] _ in self?.rememberCurrent() }
    }

    deinit {
        if let observer { DistributedNotificationCenter.default().removeObserver(observer) }
    }

    private static func property(_ source: TISInputSource, _ key: CFString) -> AnyObject? {
        guard let raw = TISGetInputSourceProperty(source, key) else { return nil }
        return Unmanaged<AnyObject>.fromOpaque(raw).takeUnretainedValue()
    }

    private static func describe(_ source: TISInputSource) -> KeyboardSource? {
        guard let id = property(source, kTISPropertyInputSourceID) as? String else { return nil }
        let languages = property(source, kTISPropertyInputSourceLanguages) as? [String]
        return KeyboardSource(id: id, primary: languages?.first)
    }

    private func rememberCurrent() {
        if let source = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue(),
           let current = Self.describe(source) { history.remember(current) }
    }

    func perform(_ result: InputShortcuts.Result) {
        let step = lastStep
        lastStep = nil
        guard let source = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue(),
              let current = Self.describe(source),
              let list = TISCreateInputSourceList(nil, false)?.takeRetainedValue() else { return }
        var sources = [KeyboardSource]()
        var byID = [String: TISInputSource]()
        for case let item as TISInputSource in list as NSArray {
            guard Self.property(item, kTISPropertyInputSourceCategory) as? String == kTISCategoryKeyboardInputSource as String,
                  Self.property(item, kTISPropertyInputSourceIsSelectCapable) as? Bool == true,
                  let entry = Self.describe(item), byID[entry.id] == nil else { continue }
            sources.append(entry)
            byID[entry.id] = item
        }
        guard byID[current.id] != nil else { return }
        if result.restoreStep {
            // Never overwrite an intervening system or manual source change.
            guard let step, current.id == step.to, let previous = byID[step.from],
                  TISSelectInputSource(previous) == noErr else { return }
            history = step.history
            return
        }
        guard let action = result.action else { return }
        history.remember(current)
        guard let id = history.target(action, from: current, in: sources),
              let target = byID[id], TISSelectInputSource(target) == noErr else { return }
        if action == .sameLanguage || action == .nextLanguage {
            lastStep = (current.id, id, history)
        }
    }
}
