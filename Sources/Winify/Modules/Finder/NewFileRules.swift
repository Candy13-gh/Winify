import Foundation

struct NewFileType: Codable, Identifiable, Equatable {
    let suffix: String
    let title: String
    var id: String { suffix }

    static let defaults = [
        NewFileType("txt", "文本文档"), NewFileType("md", "Markdown 文档"),
        NewFileType("docx", "Word 文档"), NewFileType("xlsx", "Excel 工作簿"),
        NewFileType("pptx", "PowerPoint 演示文稿")
    ]

    private init(_ suffix: String, _ title: String) {
        self.suffix = suffix
        self.title = title
    }

    static func custom(_ raw: String, title: String = "") -> Self? {
        var ext = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if ext.first == "." { ext.removeFirst() }
        guard ext.range(of: #"^[a-z0-9][a-z0-9_+-]*(\.[a-z0-9][a-z0-9_+-]*)*$"#, options: .regularExpression) != nil,
              ext.count <= 32 else { return nil }
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard name.utf8.count <= 144, !name.contains("/"), !name.contains(":"),
              name.rangeOfCharacter(from: .controlCharacters) == nil else { return nil }
        if !name.isEmpty { return Self(ext, name) }
        return defaults.first { $0.suffix == ext } ?? Self(ext, ext.uppercased() + " 文件")
    }

    static func valid(_ types: [Self]) -> Bool {
        types.count <= 64 && Set(types.map(\.id)).count == types.count &&
        types.allSatisfy { custom($0.suffix, title: $0.title) == $0 }
    }

    var symbol: String {
        switch suffix {
        case "docx": return "doc.richtext"
        case "xlsx": return "tablecells"
        case "pptx": return "rectangle.on.rectangle"
        case "txt", "md": return "doc.text"
        default: return "doc"
        }
    }

    var usesTemplate: Bool { ["docx", "xlsx", "pptx"].contains(suffix) }

    func create(in folder: URL) throws -> URL {
        guard folder.isFileURL, Self.valid([self]) else { throw CocoaError(.fileWriteInvalidFileName) }
        let contents: Data
        if usesTemplate {
            #if WINIFY_TEST
            let template = URL(fileURLWithPath: "Resources/Templates/Blank." + suffix)
            #else
            guard let template = Bundle.main.url(forResource: "Blank", withExtension: suffix, subdirectory: "Templates")
            else { throw CocoaError(.fileNoSuchFile) }
            #endif
            contents = try Data(contentsOf: template)
        } else {
            contents = Data()
        }
        return try Self.write(contents, named: "新建" + title, suffix: suffix, in: folder)
    }

    static func saveText(_ text: String, in folder: URL) throws -> URL {
        guard !text.isEmpty, folder.isFileURL else { throw CocoaError(.fileWriteInvalidFileName) }
        return try write(Data(text.utf8), named: "粘贴的文本", suffix: "txt", in: folder)
    }

    static func savePNG(_ data: Data, in folder: URL) throws -> URL {
        guard folder.isFileURL, !data.isEmpty else { throw CocoaError(.fileWriteInvalidFileName) }
        return try write(data, named: "粘贴的图片", suffix: "png", in: folder)
    }

    private static func write(_ contents: Data, named name: String, suffix: String, in folder: URL) throws -> URL {
        for number in 1...10000 {
            let index = number == 1 ? "" : " (\(number))"
            let file = folder.appendingPathComponent(name + index + "." + suffix, isDirectory: false)
            do {
                try contents.write(to: file, options: .withoutOverwriting)
                return file
            } catch CocoaError.fileWriteFileExists { continue }
        }
        throw CocoaError(.fileWriteFileExists)
    }
}

// Notifications carry display preferences only. File URLs always come from
// Finder's current action or from the system pasteboard, never notifications.
struct FinderSettings: Codable, Equatable {
    static let request = Notification.Name("io.github.candy13-gh.Winify.finder.request")
    static let update = Notification.Name("io.github.candy13-gh.Winify.finder.update")
    static let undo = Notification.Name("io.github.candy13-gh.Winify.finder.undo")
    static let access = Notification.Name("io.github.candy13-gh.Winify.finder.access")
    var types: [NewFileType] = []
    var clipboard = false
    var refresh = false
    var cutSession: String?
    var fullDiskAccess = false
    var active: Bool { !types.isEmpty || clipboard || refresh }

    var message: String {
        guard active, let data = try? JSONEncoder().encode(self) else { return "off" }
        return String(decoding: data, as: UTF8.self)
    }

    static func decode(_ message: String?) -> Self {
        guard let message, message.utf8.count <= 65536,
              let settings = try? JSONDecoder().decode(Self.self, from: Data(message.utf8)),
              NewFileType.valid(settings.types) else { return Self() }
        return settings
    }
}
