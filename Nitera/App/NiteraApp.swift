import SwiftUI

@main
struct NiteraApp: App {
	@StateObject private var certificates = CertificateStore.shared
	@StateObject private var library = LibraryStore.shared
	@AppStorage("accentColor") private var accentColor = AppAccent.nitera.rawValue
	@AppStorage("customColor") private var customColor: Double = 0
	@AppStorage("useCustomColor") private var useCustomColor = false

	init() {
		Paths.clearTemporary()
	}

	private var accent: Color {
		useCustomColor
			? Color(hue: customColor, saturation: 0.75, brightness: 0.9)
			: (AppAccent(rawValue: accentColor)?.color ?? Theme.niteraPurple)
	}

	var body: some Scene {
		WindowGroup {
			RootView()
				.environmentObject(certificates)
				.environmentObject(library)
				.tint(accent)
				// PartyUI colors itself from `Color.accentColor`, so point that
				// at the user's accent too (`tint` alone only reaches controls).
				.accentColor(accent)
				.onOpenURL { library.handleOpenURL($0) }
		}
	}
}
