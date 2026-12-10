import SwiftUI
import SafariServices
import PartyUI

/// The checks before signing for an install or export: a signable app and a
/// usable certificate. Runs `proceed` now, after a confirmation, or not at all.
@MainActor
func whenReadyToSign(_ app: LibraryApp, with certificate: SigningCertificate?, _ proceed: @escaping @MainActor () -> Void) {
	if app.isEncrypted {
		return showAlert(L("Encrypted"), NiteraError.encryptedApp.errorDescription ?? "")
	}
	guard let certificate else {
		return showAlert(L("No certificate"), NiteraError.noCertificate.errorDescription ?? "")
	}
	guard certificate.expiresAt > Date() else {
		return showAlert(L("Certificate expired"), L("Apps signed with an expired certificate won't install. Import a current one."))
	}
	if certificate.status == .revoked {
		confirm(L("Certificate revoked"), L("Apps signed with a revoked certificate won't open. Continue anyway?"), actionLabel: L("Continue"), perform: proceed)
	} else {
		proceed()
	}
}

/// Sign, package, confirm, send: the whole install as a checklist.
struct InstallSheet: View {
	let appID: UUID

	@EnvironmentObject private var library: LibraryStore
	@EnvironmentObject private var certificates: CertificateStore
	@StateObject private var session: InstallSession
	@Environment(\.dismiss) private var dismiss

	init(appID: UUID) {
		self.appID = appID
		_session = StateObject(wrappedValue: InstallSession(appID: appID))
	}

	var body: some View {
		NavigationStack {
			List {
				if let app = library.app(appID) {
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
				}
				Section {
					row(.sign, L("Sign"), detail: certificates.selected?.name ?? "")
					row(.package, L("Package"))
					row(.confirm, L("Confirm on iOS"))
					row(.send, L("Send to iOS"), detail: session.step == .send ? "\(Int(session.sentFraction * 100))%" : "")
				} header: {
					HeaderLabel(text: L("Progress"), icon: "list.bullet")
				}
				Section {
					outcome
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
	private var outcome: some View {
		if let failure = session.failure {
			PlainAlert(title: L("Install failed"), icon: "xmark.octagon.fill", text: failure, color: Theme.destructive)
		} else if session.isFinished {
			PlainAlert(
				title: L("Sent to iOS"),
				icon: "checkmark.circle.fill",
				text: L("The app is installing. Check your Home Screen."),
				color: Theme.affirmative
			)
		} else if session.step == .confirm {
			PlainAlert(
				title: L("Confirm the install"),
				icon: "hand.tap",
				text: L("Tap Install when iOS asks. Keep Nitera open until the transfer finishes.")
			)
			if !session.showSafari {
				Button { session.showSafari = true } label: {
					NavigationLabel(text: L("Show the install prompt again"), icon: "arrow.clockwise", showChevron: false)
				}
			}
		} else {
			PlainAlert(icon: "hourglass", text: L("Keep Nitera open while it gets the app ready."))
		}
	}

	private enum RowState { case done, active, pending, failed }

	private func state(of step: InstallSession.Step) -> RowState {
		if step.rawValue < session.step.rawValue || (step == session.step && session.isFinished) { return .done }
		guard step == session.step else { return .pending }
		return session.failure == nil ? .active : .failed
	}

	private func row(_ step: InstallSession.Step, _ title: String, detail: String = "") -> some View {
		let state = state(of: step)
		return HStack(spacing: 10) {
			Group {
				switch state {
				case .done:
					Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.affirmative)
				case .active:
					ProgressView()
				case .pending:
					Image(systemName: "circle").foregroundStyle(.tertiary)
				case .failed:
					Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.destructive)
				}
			}
			.frame(width: 22, height: 22)
			Text(title)
				.foregroundStyle(state == .pending ? .secondary : .primary)
				.frame(maxWidth: .infinity, alignment: .leading)
			Text(detail)
				.foregroundStyle(.secondary)
				.lineLimit(1)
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
