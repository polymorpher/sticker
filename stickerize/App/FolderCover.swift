import StickerizeKit
import SwiftUI

/// A folder's leading sticker plus one companion. Only decode the visible thumbnails, even for a very large ZIP.
struct FolderCover: View {
    let folder: StickerFolder
    let library: StickerLibrary
    let store: StickerStore

    @Environment(\.colorScheme) private var scheme

    /// Use an ID byte so the tint stays stable through moves, renames and launches.
    private var tint: Color {
        let colors: [Color] = [.orange, .pink, .purple, .teal, .blue, .yellow]
        return colors[Int(folder.id.uuid.0) % colors.count]
    }

    /// Prefer the same folder as the key sticker. A folder with no stickers of its own can still preview its children.
    /// Only inspect the first item in each *other* folder, never scan all the stickers in the library for each tile.
    private func companion(to first: Sticker) -> Sticker? {
        if let second = library.stickers(in: first.folderID).dropFirst().first { return second }
        return library.subtree(of: folder.id).lazy
            .filter { $0 != first.folderID }
            .compactMap { library.stickers(in: $0).first }
            .max { lhs, rhs in
                if lhs.createdAt == rhs.createdAt { return lhs.id.uuidString < rhs.id.uuidString }
                return lhs.createdAt < rhs.createdAt
            }
    }

    var body: some View {
        RoundedRectangle(cornerRadius: 18, style: .continuous)
            .fill(tint.opacity(scheme == .dark ? 0.28 : 0.17))
            .aspectRatio(1.45, contentMode: .fit)
            .overlay {
                if let first = library.cover(of: folder.id) {
                    GeometryReader { proxy in
                        let size = proxy.size
                        let second = companion(to: first)
                        let side = size.height * (second == nil ? 0.87 : 0.77)
                        ZStack {
                            thumbnail(first, side: side, angle: second == nil ? 0 : -10)
                                .position(x: size.width * (second == nil ? 0.5 : 0.31),
                                          y: size.height * (second == nil ? 0.5 : 0.46))
                            if let second {
                                thumbnail(second, side: side, angle: 10)
                                    .position(x: size.width * 0.69, y: size.height * 0.54)
                            }
                        }
                    }
                } else {
                    Image(systemName: "folder")
                        .font(.largeTitle)
                        .foregroundStyle(.secondary)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .accessibilityHidden(true)
    }

    private func thumbnail(_ sticker: Sticker, side: CGFloat, angle: Double) -> some View {
        StickerThumbnail(sticker: sticker, store: store)
            .id(sticker.id)
            .frame(width: side, height: side)
            .rotationEffect(.degrees(angle))
            .shadow(color: .black.opacity(0.15), radius: 2, y: 1)
    }
}
