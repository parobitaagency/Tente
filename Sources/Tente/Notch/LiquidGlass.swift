import AppKit
import SwiftUI

/// Liquid glass drawn by our own Metal shader (Shaders/Glass.metal).
///
/// System glass in a window floating over the menu bar can only blur what
/// is behind it, which reads as frosted. Instead we take the desktop
/// picture that sits behind the island and bend it through a lens with a
/// rainbow fringe and a bright rim. If the shader or the picture is not
/// available, it falls back to the system's clear glass.
struct LiquidGlassLayer: View {
    let shape: IslandShape
    @ObservedObject var model: IslandModel
    var strength: Double

    static let library: ShaderLibrary? = Bundle.main.url(forResource: "Glass", withExtension: "metallib")
        .map { ShaderLibrary(url: $0) }

    var body: some View {
        if let library = Self.library, let wallpaper = model.wallpaper {
            GeometryReader { proxy in
                let size = proxy.size
                Image(nsImage: wallpaper)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fill)
                    .frame(width: model.screenSize.width, height: model.screenSize.height)
                    // The island hangs from the top centre of the screen.
                    .frame(width: size.width, height: size.height, alignment: .top)
                    .clipped()
                    .layerEffect(
                        Shader(function: ShaderFunction(library: library, name: "liquidGlass"), arguments: [
                            .float2(size),
                            .float(Float(IslandModel.flare)),
                            .float(30),
                            .float(Float(strength)),
                        ]),
                        maxSampleOffset: CGSize(width: 80, height: 80)
                    )
            }
        } else {
            Color.clear.glassEffect(.clear, in: shape)
        }
    }
}

extension IslandModel {
    /// Loads the desktop picture of this island's screen for the glass.
    func loadWallpaper(for screen: NSScreen) {
        screenSize = screen.frame.size
        guard let url = NSWorkspace.shared.desktopImageURL(for: screen) else { return }
        guard url != wallpaperURL else { return }
        wallpaperURL = url
        Task.detached(priority: .utility) {
            // Downsample to the screen's pixel size; desktop pictures can be 6K.
            let image = NSImage(contentsOf: url)
            await MainActor.run { self.wallpaper = image }
        }
    }
}
