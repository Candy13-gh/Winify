import SwiftUI

struct SwitcherView: View {
    @ObservedObject var model: Switcher

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                ModuleSummary(module: .switcher)
                Spacer()
                if !model.enabled {
                    Button("启用") { model.enabled = true }.buttonStyle(.borderedProminent).capsuleShape()
                }
            }.padding(.horizontal, 4)
            VStack(spacing: 0) {
                row("切换窗口", "⌥ Tab")
                Divider()
                row("反向切换", "⇧ ⌥ Tab")
                Divider()
                row("确认选择", "松开 ⌥ 或按 Return")
                Divider()
                row("取消", "Esc")
            }.padding(.horizontal, 15).panelSurface()
        }
    }

    private func row(_ title: String, _ key: String) -> some View {
        HStack {
            Text(title)
            Spacer()
            Text(key).foregroundStyle(.secondary)
        }.frame(height: 42)
    }
}
