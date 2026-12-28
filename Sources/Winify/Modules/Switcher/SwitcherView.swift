import SwiftUI

struct SwitcherView: View {
    @ObservedObject var model: Switcher
    let module: ModuleID

    private var enabled: Bool {
        module == .inputSource ? model.inputEnabled : model.enabled
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                ModuleSummary(module: module)
                Spacer()
                if !enabled {
                    Button("启用") {
                        if module == .inputSource { model.inputEnabled = true }
                        else { model.enabled = true }
                    }.buttonStyle(.borderedProminent).capsuleShape()
                }
            }.padding(.horizontal, 4)
            VStack(spacing: 0) {
                if module == .inputSource {
                    row("当前输入法与 ABC 互切", "Shift", .toggleABC)
                    Divider()
                    row("切换同语言输入法", "⌘ Shift", .sameLanguage)
                    Divider()
                    row("切换语言", "⌥ Shift", .nextLanguage)
                    Divider()
                    row("循环所有输入法", "⌘ 空格", .cycleAll)
                        .help("开启时，⌘ 空格用于切换输入法。关闭后恢复原有快捷键。")
                } else {
                    row("切换窗口", "⌥ Tab")
                    Divider()
                    row("反向切换", "⇧ ⌥ Tab")
                    Divider()
                    row("确认选择", "松开 ⌥ 或按 Return")
                    Divider()
                    row("取消", "Esc")
                }
            }.padding(.horizontal, 15).panelSurface()
        }
    }

    private func row(_ title: String, _ key: String, _ action: InputShortcut? = nil) -> some View {
        HStack {
            Text(title)
            Spacer()
            Text(key).foregroundStyle(.secondary)
            if let action {
                Toggle(title, isOn: Binding(
                    get: { model.inputActions.contains(action) },
                    set: { on in
                        if on { model.inputActions.insert(action) }
                        else { model.inputActions.remove(action) }
                    }
                )).labelsHidden().toggleStyle(.switch).padding(.leading, 4)
            }
        }.frame(height: 42)
    }
}
