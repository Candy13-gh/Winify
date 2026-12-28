import SwiftUI
import Combine

final class WinifyModules: ObservableObject {
    let autoQuit: AutoQuit
    let finder: FinderModules
    let maximize: Maximize
    let mouse: Mouse
    let dock: DockModule
    let keyboard: KeyboardModule
    let switcher: Switcher
    private var timer: Timer?
    private var changes = Set<AnyCancellable>()

    func start() {
        autoQuit.refresh()
        finder.start()
        maximize.start()
        mouse.start()
        dock.start()
        keyboard.start()
        switcher.start()
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            guard let self else { return }
            self.finder.refresh(periodic: true)
            self.maximize.refresh()
            self.mouse.refresh()
            self.dock.refresh()
            self.keyboard.refresh(periodic: true)
            self.switcher.refresh()
            if self.autoQuit.trusted != self.finder.trusted { self.autoQuit.refresh() }
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        autoQuit.stop()
        finder.stop()
        maximize.stop()
        mouse.stop()
        dock.stop()
        keyboard.stop()
        switcher.stop()
    }

    init(autoQuit: AutoQuit = AutoQuit(), defaults: UserDefaults = .standard,
         keyboards: @escaping () -> [KeyboardDevice]? = KeyboardDevice.connected) {
        self.autoQuit = autoQuit
        finder = FinderModules(defaults: defaults)
        maximize = Maximize(defaults: defaults)
        mouse = Mouse(defaults: defaults)
        dock = DockModule(defaults: defaults)
        keyboard = KeyboardModule(defaults: defaults, devices: keyboards)
        switcher = Switcher(defaults: defaults)
        autoQuit.objectWillChange.merge(with: finder.objectWillChange, maximize.objectWillChange,
                                       mouse.objectWillChange, dock.objectWillChange, keyboard.objectWillChange)
            .merge(with: switcher.objectWillChange)
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &changes)
    }
}

// Only implemented modules belong in the catalog.
enum ModuleID: String, CaseIterable, Identifiable {
    case autoQuit, newFile, clipboard, refresh, maximize, mouse, dock, keyboard, switcher, inputSource
    var id: Self { self }

    var title: String {
        switch self {
        case .autoQuit: return "关窗退出"
        case .newFile: return "新建文件"
        case .clipboard: return "常用操作"
        case .refresh: return "刷新"
        case .maximize: return "绿灯最大化"
        case .mouse: return "鼠标优化"
        case .dock: return "Dock 强化"
        case .keyboard: return "修饰键互换"
        case .switcher: return "窗口切换"
        case .inputSource: return "输入法切换"
        }
    }

    var detail: String {
        switch self {
        case .autoQuit: return "关闭最后一个窗口后退出应用"
        case .newFile: return "在访达或桌面右键新建文件"
        case .clipboard: return "剪切、复制、粘贴、重命名和删除文件"
        case .refresh: return "在访达或桌面右键刷新当前目录"
        case .maximize: return "点击绿灯最大化或还原窗口"
        case .mouse: return "调整滚轮方向、速度和组合键"
        case .dock: return "点击应用图标最小化、恢复或选择窗口"
        case .keyboard: return "互换外接非苹果键盘的 Ctrl 和 ⌘"
        case .switcher: return "用 ⌥ Tab 切换窗口，包含最小化窗口"
        case .inputSource: return "轻点 Shift 切换 ABC，组合键切换输入法"
        }
    }

    func ready(in model: WinifyModules) -> Bool {
        switch self {
        case .autoQuit: return model.autoQuit.trusted
        case .newFile: return model.finder.canCreate
        case .clipboard: return model.finder.canOperate
        case .refresh: return model.finder.extensionEnabled
        case .maximize: return model.maximize.listening
        case .mouse: return model.mouse.listening
        case .dock: return model.dock.listening
        case .keyboard: return model.keyboard.ready
        case .switcher, .inputSource: return isAdded(in: model) && model.switcher.listening
        }
    }

    func isAdded(in model: WinifyModules) -> Bool {
        switch self {
        case .autoQuit: return model.autoQuit.rules.enabled
        case .newFile: return model.finder.newFile
        case .clipboard: return model.finder.clipboard
        case .refresh: return model.finder.refreshMenu
        case .maximize: return model.maximize.enabled
        case .mouse: return model.mouse.enabled
        case .dock: return model.dock.enabled
        case .keyboard: return model.keyboard.enabled
        case .switcher: return model.switcher.enabled
        case .inputSource: return model.switcher.inputEnabled
        }
    }

    func setAdded(_ enabled: Bool, in model: WinifyModules) {
        switch self {
        case .autoQuit: model.autoQuit.rules.enabled = enabled
        case .newFile: model.finder.newFile = enabled
        case .clipboard: model.finder.clipboard = enabled
        case .refresh: model.finder.refreshMenu = enabled
        case .maximize: model.maximize.enabled = enabled
        case .mouse: model.mouse.enabled = enabled
        case .dock: model.dock.enabled = enabled
        case .keyboard: model.keyboard.enabled = enabled
        case .switcher: model.switcher.enabled = enabled
        case .inputSource: model.switcher.inputEnabled = enabled
        }
    }

    static func added(in model: WinifyModules) -> [Self] {
        allCases.filter { $0.isAdded(in: model) }
    }
}

struct Dashboard: View {
    @ObservedObject var model: WinifyModules
    let open: (WinifyPanel) -> Void
    @ViewState private var selected: ModuleID?
    @ViewState private var adding = false
    @Environment(\.colorScheme) private var scheme
    private var added: [ModuleID] { ModuleID.added(in: model) }
    private var activeCount: Int { added.filter { $0.ready(in: model) }.count }
    private var available: [ModuleID] { ModuleID.allCases.filter { !$0.isAdded(in: model) } }

    var body: some View {
        VStack(spacing: 10) {
            HStack {
                Text("我的模块").font(.system(size: 15, weight: .semibold))
                Spacer()
                Text("\(activeCount)/\(ModuleID.allCases.count)")
                    .monospacedDigit().foregroundStyle(.secondary)
                    .help("已启用模块数 / 可用模块总数")
                    .accessibilityLabel("已启用 \(activeCount) 个模块，共 \(ModuleID.allCases.count) 个")
            }.padding(.horizontal, 4)

            Group {
                if added.isEmpty {
                    VStack(spacing: 9) {
                        Image(systemName: "square.stack.3d.up")
                            .font(.system(size: 30, weight: .light)).foregroundStyle(.secondary)
                        Text("还没有添加模块").fontWeight(.medium)
                        Text("点左下角的 ＋ 添加模块").font(.callout).foregroundStyle(.secondary)
                    }.frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView {
                        VStack(spacing: 3) {
                            ForEach(added) { module in
                                row(module)
                            }
                        }.padding(5)
                    }
                }
            }
            .panelSurface()

            HStack(spacing: 8) {
                CircleAction("plus", "添加模块") { adding = true }
                    .disabled(available.isEmpty)
                    .help(available.isEmpty ? "已添加全部模块" : "添加模块")
                    .popover(isPresented: $adding, arrowEdge: .bottom) {
                        ModulePicker(modules: available) { module in
                            adding = false
                            module.setAdded(true, in: model)
                            selected = module
                        }
                    }
                CircleAction("minus", "停用所选模块并保留设置") {
                    guard let selected else { return }
                    selected.setAdded(false, in: model)
                }.disabled(selected == nil)
                Spacer()
                CircleAction("gearshape", "通用设置") { open(.general) }
            }.padding(.horizontal, 2)
        }
        .padding(.horizontal, 14).padding(.top, 12).padding(.bottom, 13)
        .onAppear { selectIfNeeded(added) }
        .onChange(of: added) { modules in
            selectIfNeeded(modules)
            if available.isEmpty { adding = false }
        }
    }

    private func selectIfNeeded(_ modules: [ModuleID]) {
        if let selected, modules.contains(selected) { return }
        selected = modules.first
    }

    private func row(_ module: ModuleID) -> some View {
        let active = selected == module
        let accent = scheme == .dark ? Color(red: 0.63, green: 0.69, blue: 1) : Color.iris
        return HStack(spacing: 10) {
            Button {
                selected = module
            } label: {
                ModuleSummary(module: module)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityAddTraits(active ? .isSelected : [])
            if !module.ready(in: model) {
                CircleAction("exclamationmark", module.title + (module == .keyboard ? "异常，查看设置" : "未启用，管理权限"), small: true,
                             color: scheme == .dark ? Color(red: 1, green: 0.37, blue: 0.38)
                                                    : Color(red: 0.87, green: 0.09, blue: 0.13)) {
                    selected = module
                    open(module == .keyboard ? .module(module) : .permissions(module))
                }
            }
            CircleAction("gearshape", module.title + "设置", small: true,
                         color: active ? accent : Color(white: scheme == .dark ? 0.76 : 0.37)) {
                selected = module
                open(.module(module))
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 11)
        .rowSelection(active, scheme: scheme, radius: 11)
    }
}

struct ModulePicker: View {
    let modules: [ModuleID]
    let choose: (ModuleID) -> Void
    @ViewState private var hovered: ModuleID?
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("选择模块").font(.headline)
                .padding(.horizontal, 10).padding(.vertical, 6)
            ForEach(modules) { module in
                Button {
                    choose(module)
                } label: {
                    ModuleSummary(module: module)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(10)
                        .rowSelection(hovered == module, scheme: scheme, radius: 11)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .onHover { inside in hovered = inside ? module : nil }
                .accessibilityHint("添加此模块，权限齐全后启用")
            }
        }.padding(8).frame(width: 356)
    }
}
