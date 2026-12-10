import SwiftUI

struct RootView: View {
	@AppStorage("initial_setup") private var hasCompletedSetup = false

	var body: some View {
		MainTabView()
			.fullScreenCover(isPresented: .constant(!hasCompletedSetup)) {
				InitialSetupView { hasCompletedSetup = true }
			}
	}
}

struct MainTabView: View {
	var body: some View {
		TabView {
			LibraryView()
				.tabItem { Label("Library", systemImage: "square.grid.2x2") }
			CertificatesView()
				.tabItem { Label("Certificates", systemImage: "checkmark.seal") }
			SettingsView()
				.tabItem { Label("Settings", systemImage: "gearshape") }
		}
	}
}
