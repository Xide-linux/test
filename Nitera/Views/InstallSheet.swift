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

/// Sign, package, confirm, send, install: the whole install as a checklist,
/// with the overall progress drawn over the app icon like the Home Screen does.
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
								.overlay { progressOverlay }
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
					row(.install, L("Install"), detail: session.step == .install && !session.isFinished ? "\(Int(session.installFraction * 100))%" : "")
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
				title: session.isConfirmed ? L("Installed") : L("Sent to iOS"),
				icon: "checkmark.circle.fill",
				text: session.isConfirmed ? L("It's on your Home Screen.") : L("The app is installing. Check your Home Screen."),
				color: Theme.affirmative
			)
			if let bundleID = library.app(appID)?.displayBundleID {
				Button { Workspace.open(bundleID) } label: {
					NavigationLabel(text: L("Open"), icon: "arrow.up.forward.app", showChevron: false)
				}
			}
		} else if session.step == .install {
			PlainAlert(icon: "gearshape.2", text: L("iOS is installing the app. Keep Nitera open."))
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

	@ViewBuilder
	private var progressOverlay: some View {
		if !session.isFinished && session.failure == nil {
			ZStack {
				Circle()
					.stroke(Color.white.opacity(0.3), lineWidth: 3)
				Circle()
					.trim(from: 0, to: overallProgress)
					.stroke(Color.white, style: StrokeStyle(lineWidth: 3, lineCap: .round))
					.rotationEffect(.degrees(-90))
			}
			.frame(width: 26, height: 26)
			.frame(maxWidth: .infinity, maxHeight: .infinity)
			.background(Color.black.opacity(0.45))
			.clipShape(RoundedRectangle(cornerRadius: iconCornerRadius))
			.animation(.easeInOut(duration: 0.3), value: overallProgress)
		}
	}

	/// Rough shares of the whole job, so the ring keeps moving forward.
	private var overallProgress: Double {
		switch session.step {
		case .sign: return 0.05
		case .package: return 0.15
		case .confirm: return 0.2
		case .send: return 0.2 + 0.4 * session.sentFraction
		case .install: return 0.6 + 0.4 * session.installFraction
		}
	}

	/// Matches PartyUI's AppIcon.
	private var iconCornerRadius: CGFloat {
		if #available(iOS 19.0, *) { return 14 }
		return 10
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
