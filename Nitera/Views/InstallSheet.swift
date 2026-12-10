import SwiftUI
import SafariServices
import PartyUI

struct InstallSheet: View {
	let app: LibraryApp

	@StateObject private var session: InstallSession
	@Environment(\.dismiss) private var dismiss

	init(app: LibraryApp) {
		self.app = app
		_session = StateObject(wrappedValue: InstallSession(app: app))
	}

	var body: some View {
		NavigationStack {
			List {
				Section {
					HStack(spacing: 14) {
						AppIcon(image: app.icon)
						VStack(alignment: .leading) {
							Text(app.displayName)
								.font(.title3.weight(.semibold))
							Text(app.displayBundleID)
								.foregroundStyle(.secondary)
						}
						.frame(maxWidth: .infinity, alignment: .leading)
					}
				}
				Section {
					status
				}
				if session.phase == .waitingForIOS && !session.showSafari {
					Section {
						Button { session.showSafari = true } label: {
							NavigationLabel(text: L("Show the install prompt again"), icon: "arrow.clockwise", showChevron: false)
						}
					}
				}
			}
			.navigationTitle("Install")
			.navigationBarTitleDisplayMode(.inline)
			.toolbar {
				ToolbarItem(placement: .navigationBarLeading) {
					Button { dismiss() } label: {
						ToolbarLabel(L("Done"), icon: "xmark")
					}
				}
			}
		}
		.sheet(isPresented: $session.showSafari) {
			if let url = session.pageURL {
				SafariView(url: url)
			}
		}
		.onAppear { session.start() }
		.onDisappear { session.stop() }
	}

	@ViewBuilder
	private var status: some View {
		switch session.phase {
		case .preparing:
			PlainAlert(icon: "shippingbox", text: L("Packaging the app…"))
		case .waitingForIOS:
			PlainAlert(
				title: L("Confirm the install"),
				icon: "hand.tap",
				text: L("Tap Install when iOS asks. Keep Nitera open until the transfer finishes.")
			)
		case .sending(let fraction):
			PlainAlert(icon: "arrow.down.circle", text: "\(L("Sending to iOS…")) \(Int(fraction * 100))%")
			ProgressView(value: fraction)
		case .sent:
			PlainAlert(
				title: L("Sent to iOS"),
				icon: "checkmark.circle.fill",
				text: L("The app is installing. Check your Home Screen."),
				color: Theme.affirmative
			)
		case .failed(let message):
			PlainAlert(title: L("Install failed"), icon: "xmark.octagon.fill", text: message, color: Theme.destructive)
		}
	}
}

/// Safari may start itms-services installs; apps without special entitlements may not.
struct SafariView: UIViewControllerRepresentable {
	let url: URL

	func makeUIViewController(context: Context) -> SFSafariViewController {
		SFSafariViewController(url: url)
	}

	func updateUIViewController(_ controller: SFSafariViewController, context: Context) {}
}
