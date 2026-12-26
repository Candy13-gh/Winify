import SwiftUI
import UniformTypeIdentifiers

struct AutoQuitView: View {
    @ObservedObject var model: AutoQuit
    @ViewState private var editingDelay = ""
    @FocusState private var focused: Bool
    @ViewState private var proposedDelay: Double?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                ModuleSummary(module: .autoQuit)
                Spacer()
                if !model.rules.enabled {
                    Button("启用") { model.rules.enabled = true }
                        .buttonStyle(.borderedProminent).capsuleShape()
                }
            }.padding(.horizontal, 4)
            VStack(alignment: .leading, spacing: 7) {
                HStack {
                    Text("退出延迟").fontWeight(.semibold)
                    Spacer()
                    TextField("300", text: $editingDelay).focused($focused)
                        .multilineTextAlignment(.trailing).monospacedDigit()
                        .textFieldStyle(.roundedBorder).frame(width: 66)
                        .onSubmit { saveDelay(); focused = false }
                        .onChange(of: focused) { if !$0 { saveDelay() } }
                        .accessibilityLabel("退出延迟，毫秒")
                    Text("毫秒").foregroundStyle(.secondary)
                }
                Slider(value: Binding(get: { proposedDelay ?? Double(model.rules.delay) }, set: { value in
                    focused = false
                    let rounded = Int((value / 50).rounded()) * 50
                    proposedDelay = Double(rounded)
                    editingDelay = String(rounded)
                }), in: 0...5000, onEditingChanged: { editing in
                    if !editing, let value = proposedDelay {
                        model.rules.delay = Int(value)
                        proposedDelay = nil
                    }
                }).accessibilityLabel("退出延迟")
                HStack {
                    Text("立即")
                    Spacer()
                    Text("5 秒")
                }.font(.system(size: 11)).foregroundStyle(.secondary)
            }.surface()
            VStack(spacing: 6) {
                HStack {
                    Text("应用范围").fontWeight(.semibold)
                    Spacer()
                    Picker("作用范围", selection: $model.rules.mode) {
                        Text("仅限列表").tag(QuitRules.Mode.include)
                        Text("排除列表").tag(QuitRules.Mode.exclude)
                    }.labelsHidden().pickerStyle(.segmented).frame(width: 184)
                }
                Divider()
                AppRuleList(rules: $model.rules)
                    .id(model.rules.mode)
            }.surface()
        }
        .onAppear { editingDelay = String(model.rules.delay) }
        .onChange(of: model.rules.delay) { editingDelay = String($0) }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.willCloseNotification)) { note in
            guard let window = note.object as? NSWindow, window.title == ModuleID.autoQuit.title else { return }
            if focused { saveDelay(); focused = false }
        }
    }

    private func saveDelay() {
        guard proposedDelay == nil else { return }
        let ms = Int(editingDelay.trimmingCharacters(in: .whitespaces)) ?? model.rules.delay
        model.rules.delay = QuitRules.clamp(ms)
        editingDelay = String(model.rules.delay)
    }
}

// Each scope owns a separate selection. Only changes to the list update the
// persisted rules, so selecting a row never restarts window monitoring.
struct AppRuleList: View {
    @Binding var rules: QuitRules
    @ViewState private var selectedID: AppRule.ID?
    @ViewState private var rejected = false
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        VStack(spacing: 6) {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(rules.current) { app in
                            row(app)
                        }
                    }
                }
                .overlay {
                    if rules.current.isEmpty {
                        VStack(spacing: 6) {
                            Image(systemName: "macwindow.badge.plus").font(.system(size: 21)).foregroundStyle(Color.iris)
                            Text(rules.mode == .include ? "添加需要自动退出的应用" : "添加需要继续在后台运行的应用")
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .onChange(of: selectedID) { id in
                    if let id { proxy.scrollTo(id) }
                }
            }
            Divider()
            HStack(spacing: 8) {
                CircleAction("plus", "添加应用", action: choose)
                CircleAction("minus", "从名单移除所选应用") {
                    guard let selectedID else { return }
                    rules.current.removeAll { $0.id == selectedID }
                    self.selectedID = nil
                }.disabled(selectedID == nil)
                Spacer()
            }
        }
        .alert("无法添加此应用", isPresented: $rejected) {
            Button("好", role: .cancel) {}
        } message: { Text("Winify 会跳过自身、受保护的系统应用和缺少应用标识的程序。") }
    }

    private func row(_ app: AppRule) -> some View {
        let selected = selectedID == app.id
        return Button {
            selectedID = app.id
        } label: {
            HStack(spacing: 9) {
                Image(nsImage: NSWorkspace.shared.icon(forFile: app.path))
                    .resizable().frame(width: 24, height: 24).accessibilityHidden(true)
                Text(app.name).lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 7).padding(.vertical, 3)
            .rowSelection(selected, scheme: scheme, radius: 8)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .help(app.path)
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.applicationBundle]
        panel.allowsMultipleSelection = true
        panel.prompt = "添加"
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        guard panel.runModal() == .OK else { return }
        let entries = panel.urls.compactMap { AppRule(url: $0) }
        let existing = Set(rules.current.map(\.id))
        let target = entries.first { !existing.contains($0.id) } ?? entries.first
        rules.add(entries)
        if let target { selectedID = target.id }
        rejected = entries.count != panel.urls.count
    }
}
