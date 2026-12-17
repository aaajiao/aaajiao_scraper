import AppKit
import ImageIO
import SwiftUI

/// aaajiao.md's type and colours (`src/index.css` in the website repository),
/// used in the review column: DM Mono for titles, labels and headings, IBM Plex
/// Sans for running text, the paper tone and a single blue. The window chrome
/// (toolbar, sidebar, sheets, alerts) stays native macOS.
///
/// The fonts are bundled in `Contents/Resources/Fonts` and registered through
/// `ATSApplicationFontsPath`. Without them, SwiftUI falls back to the system font.
enum SiteStyle {
    /// DM Mono, the site's display face.
    static func mono(_ size: CGFloat, medium: Bool = false) -> Font {
        .custom(medium ? "DMMono-Medium" : "DMMono-Regular", size: size)
    }

    /// IBM Plex Sans, the site's text face.
    static func text(_ size: CGFloat, medium: Bool = false) -> Font {
        .custom(medium ? "IBMPlexSans-Medm" : "IBMPlexSans", size: size)
    }

    static let paper = dynamic(light: 0xF5F3EE, dark: 0x0E0E0E)
    static let paperRaised = dynamic(light: 0xFFFEFA, dark: 0x1A1A1A)
    static let code = dynamic(light: 0xEDEAE3, dark: 0x161616)
    static let primary = dynamic(light: 0x1A1A1A, dark: 0xE8E6E1)
    static let secondary = dynamic(light: 0x6B6B6B, dark: 0x8A8A8A)
    static let tertiary = dynamic(light: 0x696969, dark: 0x828282)
    static let rule = dynamic(light: 0xD4D0C8, dark: 0x2A2A2A)
    static let accent = dynamic(light: 0x0046FF, dark: 0x4D7FFF)

    private static func dynamic(light: UInt32, dark: UInt32) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            return srgb(isDark ? dark : light)
        })
    }

    private static func srgb(_ hex: UInt32) -> NSColor {
        NSColor(
            srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: 1
        )
    }
}

/// A section heading in the site's `h3` style: small, upper case, monospaced.
struct SiteHeading: View {
    let title: String
    var detail: String? = nil

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(title).textCase(.uppercase).tracking(0.6)
            if let detail {
                Text(detail)
            }
        }
        .font(SiteStyle.mono(12))
        .foregroundStyle(SiteStyle.tertiary)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

/// A one-point rule in the site's border colour.
struct SiteRule: View {
    var body: some View {
        Rectangle().fill(SiteStyle.rule).frame(height: 1)
    }
}

/// Loads an image and decodes it no larger than `maxPixelSize`. Work images are
/// often 2,000 to 5,000 pixels wide; decoding a 5,000-pixel original for a
/// thumbnail takes some 60 MB of memory. The file itself is still downloaded
/// whole: the image host offers no smaller copy that has been checked.
struct DownsampledImage: View {
    let url: URL
    let maxPixelSize: Int
    @State private var image: NSImage?
    @State private var failed = false

    init(url: URL, maxPixelSize: Int) {
        self.url = url
        self.maxPixelSize = maxPixelSize
    }

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image).resizable().scaledToFit()
            } else if failed {
                VStack(spacing: 6) {
                    Image(systemName: "photo").font(.title2)
                    Text("Open original").font(SiteStyle.mono(11))
                }
                .foregroundStyle(SiteStyle.tertiary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ProgressView().controlSize(.small)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .task(id: url) { await load() }
    }

    private func load() async {
        image = nil
        failed = false
        do {
            let (data, _) = try await URLSession.shared.data(from: url)
            let size = maxPixelSize
            let decoded = await Task.detached(priority: .userInitiated) { () -> DecodedImage? in
                guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
                let options: [CFString: Any] = [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceShouldCacheImmediately: true,
                    kCGImageSourceThumbnailMaxPixelSize: size,
                ]
                guard let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
                return DecodedImage(image: thumbnail)
            }.value
            guard !Task.isCancelled else { return }
            if let decoded {
                let cgImage = decoded.image
                image = NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
            } else {
                failed = true
            }
        } catch {
            if !Task.isCancelled { failed = true }
        }
    }
}

/// A decoded image handed from the decoding task to the view. The image is
/// immutable once created.
private struct DecodedImage: @unchecked Sendable {
    let image: CGImage
}
