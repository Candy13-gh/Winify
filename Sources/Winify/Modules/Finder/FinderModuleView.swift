import SwiftUI

struct FinderModuleView: View {
    @ObservedObject var model: FinderModules
    let module: ModuleID
    private var enabled: Binding<Bool> {
        switch module {
        case .newFile: return $model.newFile
        case .clipboard: return $model.clipboard
        case .refresh: return $model.refreshMenu
        case .autoQuit, .maximize, .mouse, .dock, .keyboard, .switcher, .inputSource: return .constant(false)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                ModuleSummary(module: module)
                Spacer()
                if !enabled.wrappedValue {
                    Button("启用") { enabled.wrappedValue = true }.buttonStyle(.borderedProminent).capsuleShape()
                }
            }.padding(.horizontal, 4)
            switch module {
            case .newFile:
                FileTypesView(model: model)
            case .clipboard:
                VStack(spacing: 0) {
                    instruction("scissors", "剪切、复制、粘贴", "⌘X  /  ⌘C  /  ⌘V")
                    Divider()
                    instruction("pencil", "重命名", "单个或批量重命名")
                    Divider()
                    instruction("trash", "删除", "移至废纸篓，按住 ⇧ 点击可彻底删除")
                }.padding(.horizontal, 15).panelSurface()
            case .refresh:
                Label("右击文件夹空白处或桌面，选择「刷新」。", systemImage: "arrow.clockwise").surface()
            case .autoQuit, .maximize, .mouse, .dock, .keyboard, .switcher, .inputSource: EmptyView()
            }
        }
    }

    private func instruction(_ icon: String, _ title: String, _ detail: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon).foregroundStyle(Color.iris).frame(width: 18)
            Text(title)
            Spacer()
            Text(detail).font(.callout).foregroundStyle(.secondary)
        }.frame(height: 44)
    }
}

private struct FileTypesView: View {
    @ObservedObject var model: FinderModules
    @Environment(\.colorScheme) private var scheme
    @ViewState private var selection: String?
    @ViewState private var editing = false
    @ViewState private var original: String?
    @ViewState private var suffix = ""
    @ViewState private var title = ""
    @ViewState private var resetting = false

    private var index: Int? { model.types.firstIndex { $0.id == selection } }
    private var draft: NewFileType? { NewFileType.custom(suffix, title: title) }
    private var duplicate: Bool { model.types.contains { $0.id != original && $0.id == draft?.id } }

    var body: some View {
        VStack(spacing: 8) {
            HStack {
                Text("新建文件子菜单").fontWeight(.semibold)
                Spacer()
                Button("恢复默认") { resetting = true }.controlSize(.small).capsuleShape()
                    .disabled(model.types == NewFileType.defaults)
            }
            Divider()
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(model.types) { type in
                            Button { selection = type.id } label: {
                                HStack(spacing: 10) {
                                    Image(systemName: type.symbol).frame(width: 20).foregroundStyle(Color.iris)
                                    Text(type.title).lineLimit(1)
                                    Spacer()
                                    Text("." + type.suffix).foregroundStyle(.secondary).lineLimit(1)
                                }
                                .padding(.horizontal, 9).frame(height: 33)
                                .rowSelection(type.id == selection, scheme: scheme, radius: 8)
                                .contentShape(Rectangle())
                            }.buttonStyle(.plain).accessibilityAddTraits(selection == type.id ? .isSelected : [])
                        }
                    }
                }.overlay {
                    if model.types.isEmpty { Text("点 ＋ 添加文件类型").foregroundStyle(.secondary) }
                }.onChange(of: model.types) { _ in
                    if let selection { proxy.scrollTo(selection) }
                }
            }
            Divider()
            HStack(spacing: 8) {
                CircleAction("plus", "添加文件类型") { edit(nil) }.disabled(model.types.count >= 64)
                CircleAction("minus", "移除所选类型") {
                    guard let index else { return }
                    var next = model.types
                    next.remove(at: index)
                    selection = next.isEmpty ? nil : next[min(index, next.count - 1)].id
                    model.setTypes(next)
                }.disabled(index == nil)
                CircleAction("pencil", "编辑所选类型") { edit(index.map { model.types[$0] }) }.disabled(index == nil)
                Spacer()
                CircleAction("chevron.up", "上移") { move(-1) }.disabled((index ?? 0) == 0)
                CircleAction("chevron.down", "下移") { move(1) }.disabled((index ?? model.types.count) >= model.types.count - 1)
            }
        }.surface()
        .onAppear { selection = model.types.first?.id }
        .sheet(isPresented: $editing) { editor }
        .alert("恢复默认文件类型？", isPresented: $resetting) {
            Button("取消", role: .cancel) {}
            Button("恢复默认", role: .destructive) {
                selection = NewFileType.defaults.first?.id
                model.setTypes(NewFileType.defaults)
            }
        } message: { Text("当前列表将替换为 TXT、Markdown、Word、Excel 和 PowerPoint。已创建的文件不受影响。") }
    }

    private var editor: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(original == nil ? "添加文件类型" : "编辑文件类型").font(.headline)
            Form {
                TextField("扩展名", text: $suffix, prompt: Text("例如 csv"))
                TextField("显示名称", text: $title, prompt: Text("留空自动命名"))
            }
            Group {
                if duplicate { Text("列表中已有此扩展名。") }
                else if let draft {
                    Text("新建" + draft.title + "." + draft.suffix + (draft.usesTemplate ? "  ·  空白模板" : "  ·  空文件"))
                } else { Text("扩展名以字母或数字开头，名称不能含 / 或 :。") }
            }.font(.callout).foregroundStyle(.secondary).lineLimit(2)
            HStack {
                Spacer()
                Button("取消") { editing = false }.keyboardShortcut(.cancelAction)
                Button(original == nil ? "添加" : "保存") {
                    guard let draft, !duplicate else { return }
                    var next = model.types
                    if let i = next.firstIndex(where: { $0.id == original }) { next[i] = draft }
                    else { next.append(draft) }
                    selection = draft.id
                    model.setTypes(next)
                    editing = false
                }.disabled(draft == nil || duplicate).keyboardShortcut(.defaultAction)
            }
        }.padding(20).frame(width: 388)
    }

    private func edit(_ type: NewFileType?) {
        original = type?.id
        suffix = type?.suffix ?? ""
        title = type?.title ?? ""
        editing = true
    }

    private func move(_ offset: Int) {
        guard let index, model.types.indices.contains(index + offset) else { return }
        var next = model.types
        next.swapAt(index, index + offset)
        model.setTypes(next)
    }
}
