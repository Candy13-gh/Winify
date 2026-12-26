import SwiftUI

struct KeyboardView: View {
    @ObservedObject var model: KeyboardModule

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                ModuleSummary(module: .keyboard)
                Spacer()
                if !model.enabled {
                    Button("启用") { model.enabled = true }.buttonStyle(.borderedProminent).capsuleShape()
                } else if !model.ready {
                    Button("重试") { model.refresh() }.controlSize(.small).capsuleShape()
                }
            }.padding(.horizontal, 4)
            HStack {
                mapping("Ctrl", "⌘ Command")
                Divider().frame(height: 18)
                mapping("Win", "⌃ Control")
            }.surface()
            VStack(spacing: 0) {
                HStack {
                    Text("外接非苹果键盘").fontWeight(.semibold)
                    Spacer()
                    Text("互换").foregroundStyle(.secondary)
                }.frame(height: 39)
                Divider()
                if model.unavailable || model.rows.isEmpty {
                    Text(model.unavailable ? "无法读取键盘列表" : "未检测到可互换的键盘")
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView {
                        VStack(spacing: 0) {
                            ForEach(model.rows) { row in
                                HStack(spacing: 10) {
                                    Image(systemName: "keyboard").foregroundStyle(Color.iris)
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(row.name).lineLimit(1)
                                        Text("\(row.connection) · \(row.status.rawValue)")
                                            .font(.callout).foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    Toggle(row.name, isOn: Binding(get: { model.includes(row.id) },
                                        set: { model.setIncluded($0, id: row.id) }))
                                        .labelsHidden().toggleStyle(.switch).disabled(!model.enabled)
                                }.frame(height: 51)
                            }
                        }
                    }
                }
            }.padding(.horizontal, 15).panelSurface()
        }
    }

    private func mapping(_ key: String, _ result: String) -> some View {
        HStack(spacing: 10) {
            Text(key).fontWeight(.medium)
            Image(systemName: "arrow.right").foregroundStyle(.secondary)
            Text(result)
        }.frame(maxWidth: .infinity)
    }
}
