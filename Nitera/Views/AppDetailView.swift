import SwiftUI
import PartyUI

struct AppDetailView: View {
	let appID: UUID

	@EnvironmentObject private var library: LibraryStore
	@EnvironmentObject private var certificates: CertificateStore
	@State private var showInstall = false
	@State private var isExporting = false

	var body: some View {
		if let app = library.app(appID) {
			content(app)
		} else {
			// Removed while this screen was open.
			List {
				PlainAlert(icon: "questionmark.app", text: L("This app is no longer in your library."))
			}
		}
	}

	private func content(_ app: LibraryApp) -> some View {
		let isSigning = library.signingIDs.contains(app.id)
		// Only Nitera reads a bundled certificate; anywhere else it would just leak the p12.
		let isNitera = app.bundleID == "cc.nitera"
		let options = optionsBinding(app.id)
		return List {
			Section {
				HStack(spacing: 14) {
					AppIcon(image: app.icon)
					VStack(alignment: .leading) {
						Text(app.displayName)
							.font(.title3.weight(.semibold))
						Text("\(app.version) (\(app.build))")
							.foregroundStyle(.secondary)
					}
					.frame(maxWidth: .infinity, alignment: .leading)
				}
			}

			Section {
				if certificates.certificates.isEmpty {
					PlainAlert(icon: "checkmark.seal", text: L("Import a certificate in the Certificates tab first."))
				} else {
					Menu {
						Picker(L("Certificate"), selection: $certificates.selectedID) {
							ForEach(certificates.certificates) { certificate in
								Text(certificate.name).tag(Optional(certificate.id))
							}
						}
					} label: {
						NavigationLabel(text: certificates.selected?.name ?? L("Choose certificate"),
						                icon: "checkmark.seal",
						                footer: certificates.selected.map { expiryDescription($0.expiresAt).text } ?? "")
					}
					.accessibilityHint(Text(L("Choose the signing certificate")))
				}
				Button { install(app) } label: {
					ButtonLabel(
						text: isExporting ? L("Exporting…") : (isSigning ? L("Signing…") : L("Install")),
						icon: isSigning || isExporting ? "showMeProgressPlease" : "arrow.down.app"
					)
				}
				.buttonStyle(FancyButtonStyle(shape: RoundedRectangle(cornerRadius: cornerRad.component)))
				.disabled(app.isEncrypted || certificates.selected == nil || isSigning || isExporting)
				.cardRow()
			}

			if app.isEncrypted {
				Section {
					CompactAlert(title: L("Encrypted"), icon: "lock.fill", text: NiteraError.encryptedApp.errorDescription ?? "", color: Theme.destructive)
						.cardRow()
				}
			} else if app.needsNewerOS, let minimumOS = app.minimumOS {
				Section {
					CompactAlert(title: L("Needs a newer iOS"), icon: "exclamationmark.triangle.fill", text: "\(L("This app requires iOS")) \(minimumOS).", color: Theme.caution)
						.cardRow()
				}
			}

			Section {
				HStack(spacing: 10) {
					Image(systemName: "textformat")
						.frame(width: 22, height: 22, alignment: .center)
					TextField(app.name, text: options.name)
				}
				HStack(spacing: 10) {
					Image(systemName: "number")
						.frame(width: 22, height: 22, alignment: .center)
					TextField(app.bundleID, text: options.bundleID)
						.textInputAutocapitalization(.never)
						.autocorrectionDisabled()
				}
				if isNitera {
					ControlRow(title: L("Include certificate"), icon: "key") {
						Toggle(L("Include certificate"), isOn: options.includeCertificate)
							.labelsHidden()
					}
				}
			} header: {
				HeaderLabel(text: L("Options"), icon: "slider.horizontal.3")
			} footer: {
				Text(isNitera
					? L("Leave a field empty to keep the app's own value. Include certificate puts this certificate and its password inside the signed Nitera, which imports them on first launch.")
					: L("Leave a field empty to keep the app's own value."))
			}

			if let signed = app.signed {
				Section {
					let expiry = expiryDescription(signed.expiresAt)
					PlainAlert(
						title: L("Last signed"),
						icon: "checkmark.seal.fill",
						text: "\(signed.certificateName) · \(expiry.text)",
						color: expiry.color
					)
				}
			}
		}
		.navigationTitle(app.displayName)
		.navigationBarTitleDisplayMode(.inline)
		.toolbarAction(L("Export"), icon: "square.and.arrow.up", isEnabled: !app.isEncrypted && certificates.selected != nil && !isSigning, isBusy: isExporting) {
			export(app)
		}
		.sheet(isPresented: $showInstall) { InstallSheet(appID: app.id) }
	}

	/// Edits are saved as they're typed, so the Library's Install button and
	/// later installs use them too.
	private func optionsBinding(_ id: UUID) -> Binding<SigningOptions> {
		Binding(
			get: { library.app(id)?.options ?? SigningOptions() },
			set: { library.setOptions(id, $0) }
		)
	}

	private func install(_ app: LibraryApp) {
		guard !library.signingIDs.contains(app.id), !isExporting else { return }
		whenReadyToSign(app, with: certificates.selected) { showInstall = true }
	}

	/// Signs with the current options too, so the IPA matches what Install would put on a device.
	private func export(_ app: LibraryApp) {
		whenReadyToSign(app, with: certificates.selected) {
			guard let certificate = certificates.selected else { return }
			isExporting = true
			Task {
				do {
					let signed = try await library.sign(app.id, with: certificate)
					let fileName = "\(signed.displayName) \(signed.version).ipa".replacingOccurrences(of: "/", with: "-")
					let destination = Paths.temporary("Export").appendingPathComponent(fileName)
					let bundle = signed.signedBundle
					try await Task.detached(priority: .userInitiated) {
						try Packager.makeIPA(from: bundle, to: destination)
					}.value
					share(destination)
				} catch {
					showAlert(L("Export failed"), error.localizedDescription)
				}
				isExporting = false
			}
		}
	}
}
