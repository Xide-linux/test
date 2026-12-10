import SwiftUI
import PartyUI

/// First-launch flow: welcome, what a certificate is and where to get one,
/// then the disclaimer. The accept button on the last step is the only way
/// past it.
struct InitialSetupView: View {
	let accept: () -> Void

	@EnvironmentObject private var certificates: CertificateStore
	@State private var step: Step = .welcome

	private enum Step: Int, CaseIterable {
		case welcome, certificate, disclaimer
	}

	var body: some View {
		List {
			switch step {
			case .welcome: welcomeStep
			case .certificate: certificateStep
			case .disclaimer: disclaimerStep
			}
			Section {
				Button { primaryAction() } label: {
					NavigationLabel(
						text: step == .disclaimer ? L("I understand & Continue") : L("Continue"),
						icon: step == .disclaimer ? "checkmark" : "arrow.right",
						showChevron: false
					)
				}
			}
		}
		.animation(.default, value: step)
	}

	private func primaryAction() {
		if step == .disclaimer {
			accept()
		} else if let next = Step(rawValue: step.rawValue + 1) {
			step = next
		}
	}

	// MARK: - Steps

	@ViewBuilder
	private var welcomeStep: some View {
		Section {
			HStack(spacing: 14) {
				AppIcon(image: Image("Logo"))
				VStack(alignment: .leading) {
					Text("Nitera")
						.font(.title3.weight(.semibold))
					Text("Version \(AppInfo.appVersion)")
						.foregroundStyle(.secondary)
				}
			}
		}
		Section {
			PlainAlert(icon: "square.and.arrow.down", text: L("Import any decrypted .ipa from Files, Safari or AirDrop."))
			PlainAlert(icon: "signature", text: L("Sign it on this device with your own certificate."))
			PlainAlert(icon: "arrow.down.app", text: L("Install it straight to your Home Screen. No computer needed."))
		} header: {
			HeaderLabel(text: L("What Nitera does"), icon: "sparkles")
		}
	}

	@ViewBuilder
	private var certificateStep: some View {
		Section {
			// A build can arrive with the user's certificate already imported.
			if let certificate = certificates.selected {
				PlainAlert(
					title: L("Your certificate is ready"),
					icon: "checkmark.seal.fill",
					text: "\(certificate.name) \(L("is imported and selected."))"
				)
			} else {
				PlainAlert(
					title: L("You need a signing certificate"),
					icon: "checkmark.seal",
					text: L("A .p12 file, its password and a .mobileprovision that includes this device. You can import them later from the Certificates tab.")
				)
			}
		} header: {
			HeaderLabel(text: L("Certificate"), icon: "checkmark.seal")
		}
		Section {
			LinkRow(
				title: L("Get a certificate"),
				footer: "nitera.cc",
				icon: Image("NiteraLogo").resizable().scaledToFit(),
				color: Theme.niteraPurple,
				url: Links.nitera
			)
		}
	}

	@ViewBuilder
	private var disclaimerStep: some View {
		Section {
			VStack(alignment: .leading, spacing: 16) {
				Text("Nitera re-signs apps with the certificate you provide. Apple can revoke certificates at any time, which stops the apps signed with them from opening.")
				Text("Only sign and install apps you have the right to use.")
				Text("Nitera is provided \u{201C}AS IS\u{201D}, without warranty of any kind. You are responsible for your device, your certificates and the apps you install.")
			}
			.foregroundStyle(.secondary)
		} header: {
			Text("Before You Continue")
		}
	}
}
