// Spoolman for iOS. Copyright (c) 2026 Shikkie. Personal use and modification allowed;
// no redistribution of modified versions; revenue-generating use needs a license. See LICENSE.

import SwiftUI
import SpoolmanKit

extension Color {
    /// A Spoolman colour string (`RRGGBB` or `RRGGBBAA`), or nil when it does not parse.
    init?(spoolmanHex text: String) {
        guard let c = HexColor.components(text) else { return nil }
        self.init(.sRGB, red: c.red, green: c.green, blue: c.blue, opacity: c.alpha)
    }
}

/// A filament's colour as a disc: one colour, segments for coaxial multi-colour, or bands for
/// longitudinal. A dashed outline when the filament has no colour.
struct FilamentSwatch: View {
    let filament: Filament
    var size: CGFloat = 28
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let colors = filament.colors.compactMap(Color.init(spoolmanHex:))
        let edge = FilamentEdge.stroke(for: filament.colors, scheme: colorScheme)
        ZStack {
            if colors.isEmpty {
                Circle().strokeBorder(.secondary, style: StrokeStyle(lineWidth: 1.5, dash: [3]))
            } else if colors.count == 1 {
                Circle().fill(colors[0])
            } else if filament.multiColorDirection == .longitudinal {
                Circle().fill(LinearGradient(stops: FilamentColorBands.stops(colors), startPoint: .leading, endPoint: .trailing))
            } else {
                Circle().fill(AngularGradient(stops: FilamentColorBands.stops(colors), center: .center))
            }
            Circle().strokeBorder(edge.color, lineWidth: edge.width)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// Hard-edged stops so each colour is a solid band.
enum FilamentColorBands {
    static func stops(_ colors: [Color]) -> [Gradient.Stop] {
        let step = 1 / Double(colors.count)
        return colors.enumerated().flatMap { index, color in
            [Gradient.Stop(color: color, location: Double(index) * step),
             Gradient.Stop(color: color, location: Double(index + 1) * step)]
        }
    }
}

/// The remaining-filament bar, in the filament colour. Several colours are stripes.
struct RemainingBar: View {
    let spool: Spool
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let fraction = spool.remainingFraction ?? 0
        let tint = spool.filament.colors.first.flatMap(Color.init(spoolmanHex:)) ?? .accentColor
        let edge = FilamentEdge.stroke(for: spool.filament.colors, scheme: colorScheme, quiet: true)
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(.quaternary)
                barFill(colors: spool.filament.colors.compactMap(Color.init(spoolmanHex:)), fallback: tint)
                    .frame(width: max(fraction > 0 ? 4 : 0, proxy.size.width * fraction))
                    .clipShape(Capsule())
                Capsule().strokeBorder(edge.color, lineWidth: edge.width)
            }
        }
        .frame(height: 6)
        .accessibilityHidden(true)
    }

    /// One colour, or stripes when the filament has several. A thin bar stays linear either way.
    @ViewBuilder
    private func barFill(colors: [Color], fallback: Color) -> some View {
        if colors.count > 1 {
            Capsule().fill(LinearGradient(stops: FilamentColorBands.stops(colors),
                                          startPoint: .leading, endPoint: .trailing))
        } else {
            Capsule().fill(fallback)
        }
    }
}

/// A hairline that keeps a near-black filament visible on a dark card.
///
/// `#000000` sits almost on top of the grouped-list fill, so those colours get a light edge.
/// Other colours keep the faint primary stroke.
enum FilamentEdge {
    /// WCAG relative luminance below this is treated as too close to a dark card.
    static let darkLuminance = 0.08

    static func stroke(for hexes: some Sequence<String>, scheme: ColorScheme, quiet: Bool = false) -> (color: Color, width: CGFloat) {
        let dark = hexes.contains { (HexColor.luminance($0) ?? 1) < darkLuminance }
        if scheme == .dark, dark {
            return (Color.white.opacity(0.25), 1)
        }
        if quiet {
            return (Color.primary.opacity(0.12), 0.5)
        }
        return (Color.primary.opacity(0.15), 1)
    }
}
