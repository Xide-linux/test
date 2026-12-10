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
								Text(statusText)
									.foregroundStyle(.secondary)
							}
							.frame(maxWidth: .infinity, alignment: .leading)
						}
					}
				}
				Section {
					DisclosureGroup(L("Details")) {
						row(.sign, L("Sign"), detail: session.certificateName ?? "")
						row(.package, L("Package"))
						row(.confirm, L("Confirm on iOS"))
						row(.send, L("Send to iOS"), detail: session.step == .send ? "\(Int(session.sentFraction * 100))%" : "")
						row(.install, L("Install"), detail: installDetail)
					}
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

	private var statusText: String {
		if session.failure != nil { return L("Install failed") }
		switch session.step {
		case .sign:
			if let name = session.certificateName { return "\(L("Signing with")) \(name)" }
			return L("Signing…")
		case .package: return L("Packaging IPA…")
		case .confirm: return L("Waiting for your confirmation")
		case .send: return "\(L("Sending to iOS")) · \(Int(session.sentFraction * 100))%"
		case .install:
			switch session.installStatus {
			case let .observing(fraction?): return "\(L("Installing")) · \(Int(fraction * 100))%"
			case .observing(nil): return L("Waiting for iOS")
			case .sent: return L("Sent to iOS")
			case .installed: return L("Installed")
			}
		}
	}

	@ViewBuilder
	private var outcome: some View {
		if let failure = session.failure {
			PlainAlert(icon: "xmark.octagon.fill", text: failure, color: Theme.destructive)
		} else if session.installStatus == .installed {
			if let bundleID = library.app(appID)?.displayBundleID {
				Button { Workspace.open(bundleID) } label: {
					NavigationLabel(text: L("Open"), icon: "arrow.up.forward.app", showChevron: false)
				}
			}
		} else if session.installStatus == .sent {
			PlainAlert(icon: "arrow.up.circle", text: L("Check your Home Screen for the app."))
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
		} else if session.step == .send {
			PlainAlert(icon: "hourglass", text: L("Keep Nitera open until the transfer finishes."))
		}
	}

	@ViewBuilder
	private var progressOverlay: some View {
		if session.step == .install && session.installStatus == .observing(nil) {
			ProgressView()
				.tint(.white)
				.frame(maxWidth: .infinity, maxHeight: .infinity)
				.background(Color.black.opacity(0.45))
				.clipShape(RoundedRectangle(cornerRadius: iconCornerRadius))
		} else if case .observing = session.installStatus, session.failure == nil {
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
		case .install:
			if case let .observing(fraction?) = session.installStatus { return 0.6 + 0.4 * fraction }
			return 0.6
		}
	}

	private var installDetail: String {
		guard session.step == .install else { return "" }
		switch session.installStatus {
		case let .observing(fraction?): return "\(Int(fraction * 100))%"
		case .observing(nil): return L("Waiting for iOS")
		case .sent: return L("Unconfirmed")
		case .installed: return ""
		}
	}

	/// Matches PartyUI's AppIcon.
	private var iconCornerRadius: CGFloat {
		if #available(iOS 19.0, *) { return 14 }
		return 10
	}

	private enum RowState { case done, active, pending, failed, unconfirmed }

	private func state(of step: InstallSession.Step) -> RowState {
		if step.rawValue < session.step.rawValue { return .done }
		if step == .install && session.installStatus == .installed { return .done }
		if step == .install && session.installStatus == .sent { return .unconfirmed }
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
				case .unconfirmed:
					Image(systemName: "questionmark.circle").foregroundStyle(.secondary)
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
