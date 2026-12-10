import SwiftUI

enum AppAccent: String, CaseIterable, Identifiable {
	case nitera
	case blue
	case indigo
	case teal
	case orange
	case pink

	var id: String { rawValue }

	var name: String {
		switch self {
		case .nitera: return "Nitera"
		case .blue: return "Blue"
		case .indigo: return "Indigo"
		case .teal: return "Teal"
		case .orange: return "Orange"
		case .pink: return "Pink"
		}
	}

	var color: Color {
		switch self {
		case .nitera: return Theme.niteraPurple
		case .blue: return .blue
		case .indigo: return .indigo
		case .teal: return .teal
		case .orange: return .orange
		case .pink: return .pink
		}
	}
}

/// Status colors PartyUI leaves to the host app (its components only take a
/// `color:`). The accent itself is `Color.accentColor`, which NiteraApp points
/// at the user's choice.
enum Theme {
	/// Nitera's brand purple (oklch(0.76 0.12 302) on nitera.cc).
	static let niteraPurple = Color(red: 0x8B / 255, green: 0x5C / 255, blue: 0xF0 / 255)
	static let discordBlurple = Color(red: 0x58 / 255, green: 0x65 / 255, blue: 0xF2 / 255)
	static let caution = Color(.systemOrange)
	static let destructive = Color(.systemRed)
	static let affirmative = Color(.systemGreen)
}

enum Links {
	static let nitera = URL(string: "https://nitera.cc")!
	static let discord = URL(string: "https://discord.gg/Wt8dj8E8ZN")!
}
