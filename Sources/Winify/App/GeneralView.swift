import SwiftUI
import ServiceManagement

struct GeneralView: View {
    @AppStorage("hideAtLaunch") private var hideAtLaunch = false
    @ViewState private var login = false
    @ViewState private var error = ""
    @ViewState private var credits = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    Image(nsImage: Brand.appIcon).resizable().interpolation(.high)
                        .frame(width: 44, height: 44).accessibilityHidden(true)
                    Text("Winify").font(.title2.bold())
                    Text("v" + (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.1.1"))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("鸣谢") { credits = true }.capsuleShape()
                    CircleAction("power", "退出 Winify") { NSApp.winifyRequestQuit(nil) }
                }
                VStack(spacing: 14) {
                    Toggle("登录时启动 Winify", isOn: Binding(get: { login }, set: setLogin))
                    Divider()
                    Toggle("启动时隐藏主窗口", isOn: $hideAtLaunch)
                    if !error.isEmpty { Text(error).font(.callout).foregroundStyle(.secondary) }
                }.toggleStyle(.switch).surface()
            }
        }
        .sheet(isPresented: $credits) { CreditsView() }
        .onAppear { refreshLogin() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in refreshLogin() }
    }

    private func refreshLogin() {
        login = SMAppService.mainApp.status == .enabled
    }

    private func setLogin(_ value: Bool) {
        error = ""
        do {
            if value { try SMAppService.mainApp.register() }
            else { try SMAppService.mainApp.unregister() }
            if SMAppService.mainApp.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
        } catch { self.error = "登录项设置失败。请先把 Winify 放入“应用程序”。\n" + error.localizedDescription }
        refreshLogin()
    }
}
