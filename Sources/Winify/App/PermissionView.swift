import FinderSync
import SwiftUI

struct PermissionView: View {
    @ObservedObject var model: WinifyModules
    let module: ModuleID
    @Environment(\.colorScheme) private var scheme

    @ViewState private var settingsUnavailable = false
    private var finder: FinderModules { model.finder }
    private var usesDisk: Bool { module == .newFile || module == .clipboard }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(diskCheckFailed ? "无法确认磁盘权限" : (module.ready(in: model) ? "权限已齐全" : "完成授权后启用"),
                  systemImage: module.ready(in: model) ? "checkmark.circle.fill" : "lock.shield")
                .font(.headline)
                .foregroundStyle(scheme == .dark ? Color(red: 0.65, green: 0.7, blue: 1) : Color.iris)
                .padding(.horizontal, 4)
            VStack(spacing: 0) {
                if usesDisk || module == .refresh {
                    row("puzzlepiece.extension", "访达扩展", finder.extensionEnabled, "去启用") {
                        FIFinderSyncController.showExtensionManagementInterface()
                    }
                }
                if usesDisk {
                    Divider()
                    row("externaldrive", "完全磁盘访问权限", finder.diskGranted, diskCheckFailed ? "重试" : "去授权") {
                        if diskCheckFailed { finder.refresh() }
                        else { settingsUnavailable = !FullDiskAccess.openSettings() }
                    }
                }
                if module != .newFile && module != .refresh {
                    if usesDisk { Divider() }
                    let trusted = accessibilityGranted
                    let retry = trusted && ((module == .clipboard && finder.canCreate && !finder.listening) ||
                        (module == .maximize && !model.maximize.listening) ||
                        (module == .mouse && !model.mouse.listening) ||
                        (module == .dock && !model.dock.listening) ||
                        ([.switcher, .inputSource].contains(module) && !model.switcher.listening))
                    let failed = module == .mouse ? "滚轮监听暂不可用" : [.maximize, .dock].contains(module) ? "鼠标监听暂不可用" : "快捷键暂不可用"
                    row("accessibility", retry ? failed : "辅助功能", trusted && !retry,
                        retry ? "重试" : "去授权") {
                        if !retry { requestAccessibility() }
                        model.autoQuit.refresh()
                        finder.refresh()
                        model.maximize.refresh()
                        model.mouse.refresh()
                        model.dock.refresh()
                        model.switcher.refresh()
                    }
                }
            }.padding(.horizontal, 14).panelSurface()
            if usesDisk && !finder.diskGranted {
                Text(diskHint)
                    .foregroundStyle(.secondary).font(.callout)
                    .fixedSize(horizontal: false, vertical: true).padding(.horizontal, 4)
            }
        }
    }

    private var accessibilityGranted: Bool {
        switch module {
        case .autoQuit: return model.autoQuit.trusted
        case .maximize: return model.maximize.trusted
        case .mouse: return model.mouse.trusted
        case .dock: return model.dock.trusted
        case .switcher, .inputSource: return model.switcher.trusted
        default: return finder.trusted
        }
    }

    private var diskCheckFailed: Bool {
        if case .unavailable = finder.diskStatus { return usesDisk }
        return false
    }

    private var diskHint: String {
        if case let .unavailable(code) = finder.diskStatus {
            return "无法检查磁盘访问权限（错误 \(code)）。模块已暂停，请稍后重试。"
        }
        let start = settingsUnavailable ? "打开系统设置，在" : "在"
        return start + "「隐私与安全 → 完全磁盘访问权限」中开启 Winify。列表中没有时，点「＋」从「应用程序」添加。按提示重新打开。"
    }

    private func row(_ icon: String, _ title: String, _ granted: Bool,
                     _ actionTitle: String, action: @escaping () -> Void) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon).foregroundStyle(.secondary).frame(width: 18)
            Text(title)
            Spacer()
            if granted {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                    .accessibilityLabel("已授权")
            } else {
                Button(actionTitle, action: action).buttonStyle(.borderedProminent).capsuleShape().controlSize(.small)
            }
        }.frame(height: 46)
    }
}
