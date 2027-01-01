import SwiftUI

struct MouseView: View {
    @ObservedObject var model: Mouse

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                ModuleSummary(module: .mouse)
                Spacer()
                if model.enabled {
                    Button("恢复默认") { model.settings = MouseSettings() }
                        .controlSize(.small).capsuleShape().disabled(model.settings == MouseSettings())
                } else {
                    Button("启用") { model.enabled = true }.buttonStyle(.borderedProminent).capsuleShape()
                }
            }.padding(.horizontal, 4)
            VStack(spacing: 11) {
                HStack {
                    Text("反转鼠标滚轮方向")
                    Spacer()
                    Toggle("反转鼠标滚轮方向", isOn: $model.settings.reverse).labelsHidden().toggleStyle(.switch)
                }
                Divider()
                HStack {
                    Text("平滑滚动")
                    Spacer()
                    Picker("平滑滚动", selection: $model.settings.smoothness) {
                        ForEach(MouseSettings.Smoothness.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }.labelsHidden().pickerStyle(.segmented).frame(width: 200)
                }
                Divider()
                HStack {
                    Text("iPhone 镜像中模拟触控板")
                    Spacer()
                    Toggle("iPhone 镜像中模拟触控板", isOn: $model.settings.simulateTrackpad)
                        .labelsHidden().toggleStyle(.switch)
                }
                Divider()
                HStack(spacing: 12) {
                    Text("滚动速度")
                    Slider(value: $model.settings.speed, in: 0.5...2, step: 0.1).accessibilityLabel("滚动速度")
                    Text(String(format: "%.1f×", model.settings.speed)).monospacedDigit()
                        .frame(width: 44, alignment: .trailing)
                }
            }.surface()
            VStack(spacing: 0) {
                Text("按住修饰键滚动").fontWeight(.semibold)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.bottom, 10)
                Divider()
                modifierRow("command", "Command", $model.settings.command)
                Divider()
                modifierRow("shift", "Shift", $model.settings.shift)
                Divider()
                modifierRow("option", "Option", $model.settings.option)
                Divider()
                modifierRow("control", "Control", $model.settings.control)
            }.surface()
        }
    }

    private func modifierRow(_ symbol: String, _ title: String, _ binding: Binding<MouseSettings.Action>) -> some View {
        HStack(spacing: 10) {
            Image(systemName: symbol).foregroundStyle(Color.iris).frame(width: 18)
            Text(title)
            Spacer()
            Picker(title, selection: binding) {
                ForEach(MouseSettings.Action.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }.labelsHidden().frame(width: 132)
        }.frame(height: 38)
    }
}
