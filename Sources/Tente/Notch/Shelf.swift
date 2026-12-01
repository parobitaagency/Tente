import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Files dropped onto the island, kept as references until dragged out.
@MainActor
final class ShelfStore: ObservableObject {
    static let shared = ShelfStore()
    @Published private(set) var items: [URL] = []

    func add(_ urls: [URL]) {
        for url in urls where !items.contains(url) { items.append(url) }
    }

    func remove(_ url: URL) { items.removeAll { $0 == url } }
    func clear() { items.removeAll() }

    /// Loads file URLs from drop providers.
    func accept(_ providers: [NSItemProvider]) -> Bool {
        var accepted = false
        for provider in providers where provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            accepted = true
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                guard let url else { return }
                DispatchQueue.main.async {
                    MainActor.assumeIsolated { ShelfStore.shared.add([url]) }
                }
            }
        }
        return accepted
    }
}

struct ShelfPage: View {
    @ObservedObject var shelf = ShelfStore.shared
    @ObservedObject var model: IslandModel

    var body: some View {
        Group {
            if shelf.items.isEmpty {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(style: StrokeStyle(lineWidth: 1.5, dash: [6, 5]))
                    .foregroundStyle(.white.opacity(model.dragActive ? 0.7 : 0.3))
                    .overlay {
                        VStack(spacing: 6) {
                            Image(systemName: "tray.and.arrow.down.fill").font(.system(size: 22))
                            Text("Drop files here").font(.system(size: 13, weight: .medium))
                        }
                        .foregroundStyle(.white.opacity(0.7))
                    }
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("Shelf").font(.system(size: 13, weight: .semibold))
                        Text("\(shelf.items.count)").font(.system(size: 12)).foregroundStyle(.white.opacity(0.5))
                        Spacer()
                        Button("Clear") { withAnimation { shelf.clear() } }
                            .buttonStyle(.plain)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(.white.opacity(0.6))
                    }
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 10) {
                            ForEach(shelf.items, id: \.self) { url in
                                ShelfTile(url: url)
                            }
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 22)
        .padding(.bottom, 16)
        .padding(.top, 4)
        .onDrop(of: [UTType.fileURL], isTargeted: nil) { providers in
            shelf.accept(providers)
        }
    }
}

private struct ShelfTile: View {
    let url: URL
    @State private var hovering = false

    var body: some View {
        VStack(spacing: 4) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
                .resizable()
                .frame(width: 44, height: 44)
            Text(url.lastPathComponent)
                .font(.system(size: 10))
                .lineLimit(2)
                .multilineTextAlignment(.center)
                .frame(width: 70)
        }
        .padding(6)
        .background(RoundedRectangle(cornerRadius: 12).fill(.white.opacity(hovering ? 0.12 : 0.06)))
        .overlay(alignment: .topTrailing) {
            if hovering {
                Button {
                    withAnimation { ShelfStore.shared.remove(url) }
                } label: {
                    Image(systemName: "xmark.circle.fill").font(.system(size: 14))
                        .foregroundStyle(.white.opacity(0.8))
                }
                .buttonStyle(.plain)
                .offset(x: 4, y: -4)
            }
        }
        .onHover { hovering = $0 }
        .onDrag { NSItemProvider(contentsOf: url) ?? NSItemProvider() }
        .onTapGesture(count: 2) { NSWorkspace.shared.open(url) }
    }
}
