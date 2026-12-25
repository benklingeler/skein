import SwiftUI

/// The icon of the project in a workspace, else a symbol that fits its name, else the first letters of the name.
struct WorkspaceIcon: View {
    let workspace: Workspace
    let size: CGFloat
    /// How many letters fit when there is nothing better.
    let letters: Int

    var body: some View {
        // The stack holds the old and the new picture while one fades into the other.
        ZStack {
            face.id(picture).transition(.opacity)
        }
        .fades(with: picture)
        .accessibilityHidden(true)
    }

    private var face: some View {
        let shape = RoundedRectangle(cornerRadius: size * 0.25, style: .continuous)
        return Group {
            if let icon = workspace.icon {
                Image(decorative: icon.image, scale: 1)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
                    .padding(icon.backing == .none ? 0 : size * 0.16)
                    .frame(width: size, height: size)
                    .background(backing(icon.backing))
                    .clipShape(shape)
                    .overlay {
                        if icon.backing != .none { shape.strokeBorder(Color.brandText.opacity(0.12)) }
                    }
            } else {
                Group {
                    if let symbol {
                        Image(systemName: symbol).font(.system(size: size * 0.5, weight: .medium))
                    } else {
                        Text(initials).font(.system(size: 11, weight: .semibold)).fixedSize()
                    }
                }
                .foregroundStyle(Color.brandText)
                .frame(width: size, height: size)
                .background(Color.brandText.opacity(0.1), in: shape)
            }
        }
    }

    private var symbol: String? { ProjectSymbol.find(name: workspace.name, folder: workspace.folder) }

    /// Changes when the search finds an icon, which is after the first letters are on the screen, or a name gets a symbol.
    private var picture: AnyHashable? {
        if let icon = workspace.icon { ObjectIdentifier(icon.image) } else { symbol.map(AnyHashable.init) }
    }

    private func backing(_ backing: ProjectIcon.Backing) -> Color {
        switch backing {
        case .none: .clear
        case .light: .white
        case .dark: .black
        }
    }

    /// "Client work" becomes "CW", "Workspace 2" becomes "W2".
    private var initials: String {
        workspace.name.split(separator: " ").prefix(letters).compactMap(\.first).map(String.init).joined().uppercased()
    }
}
