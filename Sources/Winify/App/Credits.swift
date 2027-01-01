import SwiftUI

struct Credit: Identifiable {
    enum License: String {
        case mit = "MIT"
        case gpl = "GPL-3.0"
        case gplPlus = "GPL-3.0+"
        case apache = "Apache-2.0"
        case ccByNC = "CC BY-NC 4.0"
        case mmf = "MMF License"
        case unspecified = "未注明许可"
    }

    let title: String
    let id: String
    let revision: String
    let reference: String
    let license: License

    init(_ title: String, _ repo: String, _ revision: String, _ reference: String, _ license: License) {
        self.title = title
        self.id = repo
        self.revision = revision
        self.reference = reference
        self.license = license
    }

    var projectURL: URL { URL(string: "https://github.com/" + id)! }
    var sourceURL: URL {
        let file = license == .mmf ? "License" : "LICENSE"
        return projectURL.appendingPathComponent("blob/\(revision)/\(file)")
    }
    var resource: String? {
        switch license {
        case .mit: return String(id.split(separator: "/")[1])
        case .ccByNC: return "Mos"
        case .mmf: return "MMF"
        case .gpl, .gplPlus: return "GPL-3.0"
        case .apache: return "Apache-2.0"
        case .unspecified: return nil
        }
    }

    func text() -> String? {
        guard let resource else { return nil }
        #if WINIFY_TEST
        let url = URL(fileURLWithPath: "Resources/Licenses/\(resource).txt")
        #else
        guard let url = Bundle.main.url(forResource: resource, withExtension: "txt", subdirectory: "Licenses")
        else { return nil }
        #endif
        return try? String(contentsOf: url, encoding: .utf8)
    }

    static let projects: [Credit] = [
        Credit("Swift Quit", "onebadidea/swiftquit", "e79862878defee63c77012b45f1af74cdb02bf72",
               "关闭最后一个窗口后退出应用", .gpl),
        Credit("Mac Mouse Fix", "noah-nuebling/mac-mouse-fix", "3.1.0",
               "滚轮加速、惯性、修饰键与触控板模拟", .mmf),
        Credit("Swipewheel", "Saba-Burduli/swipewheel", "449704e9f7637cd267b0590d7fd7b364a20b11c6",
               "镜像触控板识别和滑动速度", .mit),
        Credit("Mos", "Caldis/Mos", "67df39816e76b30eb484bbac0dd510db317c7289",
               "iPhone 镜像滚动事件研究", .ccByNC),
        Credit("iphone-mirror-mcp", "nickatnight96/iphone-mirror-mcp", "14da7d5c244f1bac933874b67d9f9f3dde4ad757",
               "iPhone 镜像滚动手势对照实验", .mit),
        Credit("DotQuit", "nodemt/DotQuit", "4355c73abfa0e681ab2c924880cc965f3a771040",
               "窗口关闭后的延迟检查", .gpl),
        Credit("Woosh", "notdanna/woosh", "431f69312c9cf4242a3a0665f4358839445af5fe",
               "窗口缩放与关窗退出", .gplPlus),
        Credit("FindFix", "j0di3x/FindFix", "09562cdc8832eceed921987f4c77ad5220278245",
               "识别窗口绿灯与删除确认", .gpl),
        Credit("BetterGreenButton", "Myraas/BetterGreenButton", "078a7661238e3d5777b4b33302b5e6931df4feec",
               "不同应用的绿灯行为", .mit),
        Credit("Open Right Zoom", "Michele0303/open-right-zoom", "159ee9699473a9ac61f072b154f3ced0a3024761",
               "保存和恢复窗口尺寸", .mit),
        Credit("Macsimize", "apotenza92/macsimize", "37e4527158cc3ddaece074fc957327eb59a2689a",
               "拖动窗口时还原原始大小", .unspecified),
        Credit("FinderRight", "funny-dog/FinderRight", "1aecd33c2df4ce62bb462ca87bb7d6fccf2d1e3c",
               "新建文件模板与访达移动操作", .mit),
        Credit("newfile", "mariusgm/newfile", "0ee39ada56b1ad4628e1da3bec9806b3dae4c5d8",
               "文件模板与重名处理", .mit),
        Credit("Shear", "flewgg/Shear", "8acd42219d3965a359330672802419c7f66b873f",
               "访达剪切与粘贴快捷键", .gpl),
        Credit("MacRightClick", "guyue55/MacRightClick", "552effdd3054abcd74dd6dc30e213cd33838da6c",
               "跨磁盘移动文件的处理", .apache),
        Credit("FinderRefresh", "jimliddle/FinderRefresh", "fb1095ab02342176fd2675fe19c76f00aa0337df",
               "刷新访达目录的功能灵感", .unspecified)
    ]
}

struct CreditsView: View {
    @Environment(\.dismiss) private var dismiss
    @ViewState private var selection: Credit?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                if selection != nil {
                    CircleAction("chevron.left", "返回鸣谢") { selection = nil }
                } else {
                    Image(systemName: "heart.fill").foregroundStyle(Color.iris).font(.title2)
                }
                Text(selection?.title ?? "鸣谢").font(.title2.bold())
                Spacer()
                Button("完成") { dismiss() }.capsuleShape().keyboardShortcut(.cancelAction)
            }
            if let item = selection {
                HStack {
                    Text(item.license.rawValue).fontWeight(.medium)
                    Spacer()
                    Link("查看许可原文 ↗", destination: item.sourceURL)
                }
                ScrollView {
                    Text(verbatim: item.text() ?? "未能读取本地副本，请查看许可原文。")
                        .font(.system(size: 12)).lineSpacing(2).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(14)
                }.panelSurface()
            } else {
                Text("感谢这些项目的作者和贡献者。点击项目名访问仓库，点击许可查看全文。")
                    .foregroundStyle(.secondary).font(.callout).fixedSize(horizontal: false, vertical: true)
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(Credit.projects) { item in
                            if item.id != Credit.projects.first?.id { Divider() }
                            HStack {
                                VStack(alignment: .leading, spacing: 4) {
                                    Link(destination: item.projectURL) {
                                        HStack(spacing: 5) {
                                            Text(item.title).fontWeight(.semibold)
                                            Image(systemName: "arrow.up.right").font(.caption)
                                        }
                                    }
                                    Text(item.reference).foregroundStyle(.secondary).font(.callout)
                                }
                                Spacer()
                                if item.license == .unspecified {
                                    Text(item.license.rawValue).font(.callout).foregroundStyle(.secondary)
                                } else {
                                    Button(item.license.rawValue) { selection = item }
                                        .controlSize(.small).capsuleShape()
                                        .accessibilityLabel(item.title + " 的许可")
                                }
                            }.padding(.vertical, 11)
                        }
                    }.padding(.horizontal, 16)
                }.panelSurface()
            }
        }.padding(20).frame(width: 496, height: 500, alignment: .topLeading)
    }
}
