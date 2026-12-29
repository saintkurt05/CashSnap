import SwiftUI

/// Colors for one card surface. Every card shares the same shape, spacing and type; only these
/// tokens change. `CardTests` checks each text color at 4.5:1 in light and dark.
struct AccountCardTheme {
    /// Flat card color.
    let surface: PlatformColor
    /// Balance, names, amounts.
    let ink: PlatformColor
    /// Labels, tag, last-updated line.
    let mutedInk: PlatformColor
    /// The one brand accent: marks the spendable pocket and system icons.
    let accent: PlatformColor

    static func theme(for style: CardStyle) -> AccountCardTheme {
        switch style {
        case .paper: paper
        case .obsidian: obsidian
        case .ocean: ocean
        case .forest: forest
        case .violet: violet
        case .slate: slate
        }
    }

    // Cash: a paper envelope by day, a worn leather wallet by night.
    private static let paper = AccountCardTheme(surface: .adaptive(0xEFE7D8, 0x39322A), ink: .adaptive(0x2B251D, 0xF5EEE1),
                                                mutedInk: .adaptive(0x63594B, 0xC9BDAA), accent: .adaptive(0x7D4A12, 0xE5B676))
    // Maya: near-black with the logo's mint. Lifted slightly in dark mode so it stands off a black screen.
    private static let obsidian = AccountCardTheme(surface: .adaptive(0x141816, 0x1E2422), ink: .adaptive(0xF4F7F5, 0xF4F7F5),
                                                   mutedInk: .adaptive(0xA9B4AF, 0xB1BCB7), accent: .adaptive(0x78EFA9, 0x78EFA9))
    // GCash: the logo's navy ring as the surface, its pale signal arcs as the accent.
    private static let ocean = AccountCardTheme(surface: .adaptive(0x0B3FA6, 0x0C327F), ink: .adaptive(0xFFFFFF, 0xF3F7FF),
                                                mutedInk: .adaptive(0xC6DAFB, 0xB9CEF3), accent: .adaptive(0x8FC7FF, 0x8FC7FF))
    // Landbank: the logo's green taken down to forest, with a warm grain accent.
    private static let forest = AccountCardTheme(surface: .adaptive(0x17492F, 0x153D28), ink: .adaptive(0xF7F5EC, 0xF4F2E9),
                                                 mutedInk: .adaptive(0xC1D3C2, 0xB5C9B8), accent: .adaptive(0xE9CB86, 0xE9CB86))
    // Crypto and stablecoins.
    private static let violet = AccountCardTheme(surface: .adaptive(0x3A2E5C, 0x2F264B), ink: .adaptive(0xF8F6FF, 0xF6F3FF),
                                                 mutedInk: .adaptive(0xCBC2E3, 0xC1B7DB), accent: .adaptive(0xC9B3FA, 0xC9B3FA))
    // Any account without a style of its own.
    private static let slate = AccountCardTheme(surface: .adaptive(0xE4E8ED, 0x2A3038), ink: .adaptive(0x1D232B, 0xF1F4F8),
                                                mutedInk: .adaptive(0x505A67, 0xB4BECB), accent: .adaptive(0x1B5799, 0x8DBBF2))
}

/// Shape and type shared by every card.
enum CardMetrics {
    static let cornerRadius: CGFloat = 12
    static let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
    static let padding: CGFloat = 16
    /// Above and below the header. With a 44 pt header, a covered card shows a 64 pt strip.
    static let stripPadding: CGFloat = 10
    /// How far a covered card reaches behind the next one: past the corners, so no gap shows.
    static let overhang: CGFloat = 20
    /// Between separate stacks of cards.
    static let groupGap: CGFloat = 38
    static let iconSide: CGFloat = 40
    static let hitTarget: CGFloat = 44

    static let nameFont = Font.headline
    static let balanceFont = Font.system(.largeTitle, weight: .semibold)
    static let stripBalanceFont = Font.body.weight(.semibold)
    static let pocketFont = Font.body.weight(.medium)
    static let labelFont = Font.footnote
}
