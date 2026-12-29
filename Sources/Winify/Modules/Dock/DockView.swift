import SwiftUI

struct DockView: View {
    @ObservedObject var model: DockModule

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                ModuleSummary(module: .dock)
                Spacer()
                if !model.enabled {
                    Button("启用") { model.enabled = true }.buttonStyle(.borderedProminent).capsuleShape()
                }
            }.padding(.horizontal, 4)
            VStack(spacing: 0) {
                action("macwindow.on.rectangle", "悬停应用图标", "显示窗口列表")
                Divider()
                action("minus.square", "单击图标 · 单窗口", "最小化、恢复或切换")
                Divider()
                action("macwindow", "单击图标 · 多窗口", "显示窗口列表")
            }.padding(.horizontal, 15).panelSurface()
        }
    }

    private func action(_ icon: String, _ name: String, _ result: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon).foregroundStyle(Color.iris).frame(width: 18)
            Text(name)
            Spacer()
            Text(result).font(.callout).foregroundStyle(.secondary)
        }.frame(height: 44)
    }
}
