import AppKit
import ImageIO
import SwiftUI

/// aaajiao.md's type and colours (`src/index.css` in the website repository),
/// used for the whole app: DM Mono for the wordmark, views, labels, buttons and
/// titles, IBM Plex Sans for running text, the paper tone, one rule colour and
/// a single blue. Only alerts, menus and the window's own buttons stay native.
///
/// The fonts are bundled in `Contents/Resources/Fonts` and registered through
/// `ATSApplicationFontsPath`. Without them, SwiftUI falls back to the system font.
///
/// Sizes are fixed because the site's are fractional: `Font.custom(_:size:)`
/// scales with the body style and sets text at whole points (13.5 as 14), so a
/// line measured for 13.5 would wrap early.
enum SiteStyle {
    /// DM Mono, the site's display face.
    static func mono(_ size: CGFloat, medium: Bool = false) -> Font {
        .custom(medium ? "DMMono-Medium" : "DMMono-Regular", fixedSize: size)
    }

    /// IBM Plex Sans, the site's text face.
    static func text(_ size: CGFloat, medium: Bool = false) -> Font {
        .custom(medium ? "IBMPlexSans-Medm" : "IBMPlexSans", fixedSize: size)
    }

    static let paper = dynamic(light: 0xF5F3EE, dark: 0x0E0E0E)
    static let paperRaised = dynamic(light: 0xFFFEFA, dark: 0x1A1A1A)
    static let code = dynamic(light: 0xEDEAE3, dark: 0x161616)
    static let primary = dynamic(light: 0x1A1A1A, dark: 0xE8E6E1)
    static let secondary = dynamic(light: 0x6B6B6B, dark: 0x8A8A8A)
    static let tertiary = dynamic(light: 0x696969, dark: 0x828282)
    static let rule = dynamic(light: 0xD4D0C8, dark: 0x2A2A2A)
    static let accent = dynamic(light: 0x0046FF, dark: 0x4D7FFF)
    /// The width of the window's one column, as the site's `max-w-4xl`.
    static let columnWidth: CGFloat = 900

    /// The curl tab's JSON colours: keys and strings.
    static let jsonKey = dynamic(light: 0x7C3AED, dark: 0xA78BFA)
    static let jsonString = dynamic(light: 0x047857, dark: 0x34D399)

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

/// The site's small bordered button (its `{ }` and download buttons): DM Mono,
/// a one-point rule, no fill. `primary` is the one blue action of a view;
/// `quiet` has no rule, for cancel.
struct SiteButtonStyle: ButtonStyle {
    enum Kind {
        case plain, primary, quiet
    }

    var kind: Kind = .plain

    func makeBody(configuration: Configuration) -> some View {
        SiteButtonBody(configuration: configuration, kind: kind)
    }
}

private struct SiteButtonBody: View {
    let configuration: ButtonStyleConfiguration
    let kind: SiteButtonStyle.Kind
    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovered = false

    var body: some View {
        configuration.label
            .font(SiteStyle.mono(12.5))
            .tracking(0.25)
            .lineLimit(1)
            .padding(.horizontal, kind == .quiet ? 0 : 11)
            .padding(.vertical, 5)
            .foregroundStyle(foreground)
            .background(
                RoundedRectangle(cornerRadius: 3)
                    .fill(kind != .quiet && (configuration.isPressed || (isHovered && isEnabled)) ? SiteStyle.code : Color.clear)
            )
            .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(border, lineWidth: 1))
            .opacity(isEnabled ? 1 : 0.4)
            .contentShape(Rectangle())
            .onHover { isHovered = $0 }
    }

    private var foreground: Color {
        switch kind {
        case .primary: return isEnabled ? SiteStyle.accent : SiteStyle.secondary
        case .plain, .quiet: return isHovered && isEnabled ? SiteStyle.primary : SiteStyle.secondary
        }
    }

    private var border: Color {
        switch kind {
        case .primary: return isEnabled ? SiteStyle.accent : SiteStyle.rule
        case .plain: return SiteStyle.rule
        case .quiet: return .clear
        }
    }
}

/// A word that acts, like a link in the site's text: the faint grey, darker on
/// hover; `emphasis` is the blue of the one action that moves the work on.
struct SiteTextButtonStyle: ButtonStyle {
    var emphasis = false
    var size: CGFloat = 12.5

    func makeBody(configuration: Configuration) -> some View {
        SiteTextButtonBody(configuration: configuration, emphasis: emphasis, size: size)
    }
}

private struct SiteTextButtonBody: View {
    let configuration: ButtonStyleConfiguration
    let emphasis: Bool
    let size: CGFloat
    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovered = false

    var body: some View {
        configuration.label
            .font(SiteStyle.mono(size))
            .lineLimit(1)
            .foregroundStyle(foreground)
            .underline(isHovered && isEnabled, color: emphasis ? SiteStyle.accent : SiteStyle.primary)
            .opacity(isEnabled ? (configuration.isPressed ? 0.6 : 1) : 0.4)
            .contentShape(Rectangle())
            .onHover { isHovered = $0 }
    }

    private var foreground: Color {
        if emphasis { return isEnabled ? SiteStyle.accent : SiteStyle.tertiary }
        return isHovered && isEnabled ? SiteStyle.primary : SiteStyle.tertiary
    }
}

/// One of the site's view tabs (`.md`, `curl`, …): the active one on the code
/// tone inside a rule, the others faint until hovered. `count` is set as the
/// site sets a year's number of works.
struct SiteTab: View {
    let title: String
    var count: Int? = nil
    let isActive: Bool
    var help: String? = nil
    let action: () -> Void
    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            (Text(title) + siteSuperscript(count.map(String.init)))
                .font(SiteStyle.mono(12.8))
                .tracking(0.25)
                .lineLimit(1)
                .foregroundStyle(isActive || (isHovered && isEnabled) ? SiteStyle.primary : SiteStyle.tertiary)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(RoundedRectangle(cornerRadius: 2).fill(isActive ? SiteStyle.code : Color.clear))
                .overlay(RoundedRectangle(cornerRadius: 2).strokeBorder(isActive ? SiteStyle.rule : Color.clear, lineWidth: 1))
                .opacity(isEnabled ? 1 : 0.45)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .help(help ?? title)
        .accessibilityAddTraits(isActive ? .isSelected : [])
    }
}

/// A number or word raised beside a title, as the site raises a year's count
/// (`2019¹¹`). Without a mark it is an empty raised run, so a title without
/// one sits on the same line height as its neighbours.
func siteSuperscript(_ mark: String?, color: Color = SiteStyle.tertiary) -> Text {
    let text = mark.map { $0.isEmpty ? "\u{200B}" : "\u{2009}\($0)" } ?? "\u{200B}"
    return Text(text)
        .font(SiteStyle.mono(8.5))
        .baselineOffset(6)
        .foregroundColor(color)
}

/// A text field in the site's terms: DM Mono, no box, a rule beneath. The
/// field itself has no title: the placeholder is drawn here in the faint grey,
/// since the window's text colour would otherwise make it look typed.
struct SiteFieldModifier: ViewModifier {
    var size: CGFloat = 12.5
    var placeholder = ""
    var isEmpty = false

    func body(content: Content) -> some View {
        content
            .textFieldStyle(.plain)
            .font(SiteStyle.mono(size))
            .foregroundStyle(SiteStyle.primary)
            .overlay(alignment: .leading) {
                if isEmpty && !placeholder.isEmpty {
                    Text(placeholder)
                        .font(SiteStyle.mono(size))
                        .foregroundStyle(SiteStyle.tertiary)
                        .lineLimit(1)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .padding(.vertical, 5)
            .overlay(alignment: .bottom) { SiteRule() }
    }
}

extension View {
    func siteField(size: CGFloat = 12.5, placeholder: String = "", isEmpty: Bool = false) -> some View {
        modifier(SiteFieldModifier(size: size, placeholder: placeholder, isEmpty: isEmpty))
    }

    /// The site's one column: at most `SiteStyle.columnWidth` wide with 40
    /// points at each side, centred in the window as aaajiao.md centres its
    /// container. The header, the status line and the document share it, so
    /// their edges line up at any window width.
    func siteColumn() -> some View {
        self.frame(maxWidth: SiteStyle.columnWidth, alignment: .leading)
            .padding(.horizontal, 40)
            .frame(maxWidth: .infinity)
    }

    /// The site's code block: the code tone inside a one-point rule.
    func siteCodeBlock(padding: CGFloat = 14) -> some View {
        self.padding(padding)
            .background(SiteStyle.code)
            .overlay(Rectangle().strokeBorder(SiteStyle.rule, lineWidth: 1))
    }
}

/// Lays its views out in rows, left to right, wrapping like words: the
/// document's contents, set like the site's year index.
struct FlowLayout: Layout {
    var spacing: CGFloat = 24
    var lineSpacing: CGFloat = 7

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(width: proposal.width ?? .infinity, subviews: subviews)
        let width = rows.map(\.width).max() ?? 0
        let height = rows.map(\.height).reduce(0, +) + lineSpacing * CGFloat(max(rows.count - 1, 0))
        return CGSize(width: proposal.width ?? width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in arrange(width: bounds.width, subviews: subviews) {
            var x = bounds.minX
            for index in row.indices {
                let size = subviews[index].sizeThatFits(.unspecified)
                subviews[index].place(at: CGPoint(x: x, y: y + row.height - size.height), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += row.height + lineSpacing
        }
    }

    private struct Row {
        var indices: [Int] = []
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    private func arrange(width: CGFloat, subviews: Subviews) -> [Row] {
        var rows: [Row] = []
        var row = Row()
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(.unspecified)
            let needed = row.indices.isEmpty ? size.width : row.width + spacing + size.width
            if !row.indices.isEmpty && needed > width {
                rows.append(row)
                row = Row()
            }
            row.width = row.indices.isEmpty ? size.width : row.width + spacing + size.width
            row.height = max(row.height, size.height)
            row.indices.append(index)
        }
        if !row.indices.isEmpty { rows.append(row) }
        return rows
    }
}

/// Loads an image and decodes it no larger than `maxPixelSize`. Work images are
/// often 2,000 to 5,000 pixels wide; decoding a 5,000-pixel original for a
/// thumbnail takes some 60 MB of memory. The file itself is still downloaded
/// whole: the image host offers no smaller copy that has been checked.
struct DownsampledImage: View {
    let url: URL
    let maxPixelSize: Int
    let contentMode: ContentMode
    @State private var image: NSImage?
    @State private var failed = false

    init(url: URL, maxPixelSize: Int, contentMode: ContentMode = .fit) {
        self.url = url
        self.maxPixelSize = maxPixelSize
        self.contentMode = contentMode
    }

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image).resizable().aspectRatio(contentMode: contentMode)
            } else if failed {
                Text("open image ↗").font(SiteStyle.mono(11)).foregroundStyle(SiteStyle.tertiary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                // The site's placeholder: the code tone until the image arrives.
                SiteStyle.code.frame(maxWidth: .infinity, maxHeight: .infinity)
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
