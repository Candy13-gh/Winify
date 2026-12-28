import SwiftUI

struct ModuleSummary: View {
    let module: ModuleID

    var body: some View {
        HStack(spacing: 12) {
            ModuleIcon(module: module)
            VStack(alignment: .leading, spacing: 4) {
                Text(module.title).font(.system(size: 14, weight: .semibold))
                Text(module.detail).font(.system(size: 12)).foregroundStyle(.secondary)
                    .lineLimit(2).minimumScaleFactor(0.9)
            }
        }.accessibilityElement(children: .combine)
    }
}

private struct ModuleIcon: View {
    let module: ModuleID

    private var style: (symbol: String, colors: [Color]) {
        switch module {
        case .autoQuit:
            return ("macwindow", [Color(red: 0.49, green: 0.59, blue: 1), Color(red: 0.23, green: 0.29, blue: 0.96)])
        case .newFile: return ("doc.badge.plus", [.cyan, .blue])
        case .clipboard: return ("scissors", [.orange, .red])
        case .refresh: return ("arrow.clockwise", [.mint, .teal])
        case .mouse: return ("computermouse.fill", [.pink, .purple])
        case .switcher: return ("rectangle.on.rectangle", [.blue, .indigo])
        case .inputSource: return ("globe", [.cyan, .blue])
        case .keyboard: return ("keyboard.fill", [.orange, .pink])
        case .dock: return ("dock.rectangle", [.teal, .indigo])
        case .maximize:
            return ("arrow.up.left.and.arrow.down.right",
                    [Color(red: 0.4, green: 0.85, blue: 0.32), Color(red: 0.06, green: 0.62, blue: 0.29)])
        }
    }

    var body: some View {
        let tile = RoundedRectangle(cornerRadius: 10, style: .continuous)
        ZStack {
            tile.fill(LinearGradient(colors: style.colors, startPoint: .topLeading, endPoint: .bottomTrailing))
            tile.strokeBorder(.white.opacity(0.32), lineWidth: 0.8)
            Image(systemName: style.symbol)
                .font(.system(size: 21, weight: .medium)).foregroundStyle(.white)
        }.frame(width: 38, height: 38).accessibilityHidden(true)
    }
}

struct CircleAction: View {
    let symbol: String
    let title: String
    let small: Bool
    let color: Color
    let action: () -> Void

    init(_ symbol: String, _ title: String, small: Bool = false,
         color: Color = Color(nsColor: .labelColor), action: @escaping () -> Void) {
        self.symbol = symbol
        self.title = title
        self.small = small
        self.color = color
        self.action = action
    }

    var body: some View {
        let diameter: CGFloat = small ? 27 : 32
        Button(action: action) {
            Image(systemName: symbol)
                .symbolRenderingMode(.monochrome)
                .font(.system(size: symbol == "exclamationmark" ? 15 : (small ? 13 : 15),
                              weight: symbol == "exclamationmark" ? .bold : .medium))
                .foregroundStyle(color)
                .frame(width: diameter, height: diameter)
                .contentShape(Circle())
                .roundSurface()
                .overlay(Circle().strokeBorder(Color.primary.opacity(0.14), lineWidth: 0.65))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title).help(title)
    }
}

extension View {
    @ViewBuilder fileprivate func roundSurface() -> some View {
        #if compiler(>=6.2)
        if #available(macOS 26, *) {
            self.glassEffect(.regular.interactive(), in: .circle)
        } else {
            self.classicCircle()
        }
        #else
        self.classicCircle()
        #endif
    }

    private func classicCircle() -> some View {
        self.background(.regularMaterial, in: Circle())
    }

    @ViewBuilder func capsuleShape() -> some View {
        if #available(macOS 14, *) { self.buttonBorderShape(.capsule) }
        else { self }
    }

    func rowSelection(_ selected: Bool, scheme: ColorScheme, radius: CGFloat) -> some View {
        let dark = scheme == .dark
        let accent = dark ? Color(red: 0.63, green: 0.69, blue: 1) : Color.iris
        return background(selected ? accent.opacity(dark ? 0.19 : 0.12) : Color.clear,
                          in: RoundedRectangle(cornerRadius: radius, style: .continuous))
    }

    func panelSurface() -> some View {
        let shape = RoundedRectangle(cornerRadius: 15, style: .continuous)
        return self.background(Color(nsColor: .controlBackgroundColor), in: shape)
            .clipShape(shape)
            .overlay(shape.strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.8))
    }

    func surface() -> some View {
        padding(15).frame(maxWidth: .infinity, alignment: .leading).panelSurface()
    }
}

