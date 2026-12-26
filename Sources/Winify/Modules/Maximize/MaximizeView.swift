import SwiftUI

struct MaximizeView: View {
    @ObservedObject var model: Maximize

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                ModuleSummary(module: .maximize)
                Spacer()
                if !model.enabled {
                    Button("启用") { model.enabled = true }.buttonStyle(.borderedProminent).capsuleShape()
                }
            }.padding(.horizontal, 4)
            VStack(spacing: 0) {
                action("arrow.up.left.and.arrow.down.right", "单击绿灯", "填充当前桌面")
                Divider()
                action("arrow.down.right.and.arrow.up.left", "再次单击", "恢复上一个大小")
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
