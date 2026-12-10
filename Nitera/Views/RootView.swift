import SwiftUI

struct RootView: View {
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
