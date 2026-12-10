import SwiftUI
import PartyUI
import Zsign

@main
struct NiteraApp: App {
	var body: some Scene {
		WindowGroup {
			RootView()
		}
	}
}

// Placeholder shell until the UI template lands.
struct RootView: View {
	var body: some View {
		TabView {
			PlaceholderTab(title: "Library", icon: "square.grid.2x2")
				.tabItem { Label("Library", systemImage: "square.grid.2x2") }
			PlaceholderTab(title: "Certificates", icon: "checkmark.seal")
				.tabItem { Label("Certificates", systemImage: "checkmark.seal") }
			PlaceholderTab(title: "Settings", icon: "gearshape")
				.tabItem { Label("Settings", systemImage: "gearshape") }
		}
	}
}

struct PlaceholderTab: View {
	let title: String
	let icon: String

	var body: some View {
		NavigationStack {
			ScrollView {
				VStack(spacing: 12) {
					AppInfoCell(build: AppInfo.appBuild)
						.modifier(SectionPlatter())
					NavigationLabel(
						text: "Coming soon",
						icon: icon,
						footer: "Signing engine: \(String(describing: Zsign.self))",
						showChevron: false
					)
					.modifier(SectionPlatter())
				}
				.padding()
			}
			.navigationTitle(title)
		}
	}
}
