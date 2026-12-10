import SwiftUI
import PartyUI

struct AppDetailView: View {
	let appID: UUID

	@EnvironmentObject private var library: LibraryStore
	@EnvironmentObject private var certificates: CertificateStore
	@State private var name = ""
	@State private var bundleID = ""
	@State private var includeCertificate = false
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
				if certificates.certificates.isEmpty {
					PlainAlert(icon: "checkmark.seal", text: L("Import a certificate in the Certificates tab first."))
				} else {
					ControlRow(title: L("Certificate"), icon: "checkmark.seal") {
						Picker(L("Certificate"), selection: $certificates.selectedID) {
							ForEach(certificates.certificates) { certificate in
								Text(certificate.name).tag(Optional(certificate.id))
							}
						}
						.pickerStyle(.menu)
						.labelsHidden()
					}
				}
				HStack(spacing: 10) {
					Image(systemName: "textformat")
						.frame(width: 22, height: 22, alignment: .center)
					TextField(app.name, text: $name)
				}
				HStack(spacing: 10) {
					Image(systemName: "number")
						.frame(width: 22, height: 22, alignment: .center)
					TextField(app.bundleID, text: $bundleID)
						.textInputAutocapitalization(.never)
						.autocorrectionDisabled()
				}
				if isNitera {
					ControlRow(title: L("Include certificate"), icon: "key") {
						Toggle(L("Include certificate"), isOn: $includeCertificate)
							.labelsHidden()
					}
				}
			} header: {
				HeaderLabel(text: L("Signing"), icon: "signature")
			} footer: {
				Text(isNitera
					? L("Leave a field empty to keep the app's own value. Include certificate puts this certificate and its password inside the signed Nitera, which imports them on first launch.")
					: L("Leave a field empty to keep the app's own value."))
			}

			if let signed = app.signed {
				Section {
					let expiry = expiryDescription(signed.expiresAt)
					PlainAlert(
						title: L("Signed"),
						icon: "checkmark.seal.fill",
						text: "\(signed.certificateName) · \(expiry.text)",
						color: expiry.color
					)
				}
			}

			Section {
				Button { showInstall = true } label: {
					NavigationLabel(
						text: L("Install"),
						icon: "arrow.down.app",
						footer: app.signed == nil ? L("Sign the app first.") : "",
						showChevron: false
					)
				}
				.disabled(app.signed == nil || isSigning)
				Button { export(app) } label: {
					NavigationLabel(text: L("Export signed IPA"), icon: "square.and.arrow.up", showChevron: false)
				}
				.disabled(app.signed == nil || isSigning || isExporting)
			}
		}
		.navigationTitle(app.displayName)
		.navigationBarTitleDisplayMode(.inline)
		.toolbarAction(L("Sign"), icon: "signature", isEnabled: !app.isEncrypted && certificates.selected != nil, isBusy: isSigning) {
			sign(app)
		}
		.sheet(isPresented: $showInstall) { InstallSheet(app: app) }
		.onAppear {
			// Re-signing starts from the last choices.
			if let signed = app.signed, name.isEmpty, bundleID.isEmpty {
				if signed.name != app.name { name = signed.name }
				if signed.bundleID != app.bundleID { bundleID = signed.bundleID }
			}
		}
	}

	private func sign(_ app: LibraryApp) {
		guard let certificate = certificates.selected else {
			return showAlert(L("No certificate"), NiteraError.noCertificate.errorDescription ?? "")
		}
		guard certificate.expiresAt > Date() else {
			return showAlert(L("Certificate expired"), L("Apps signed with an expired certificate won't install. Import a current one."))
		}
		let options = SigningOptions(name: name, bundleID: bundleID, includeCertificate: includeCertificate)
		if certificate.status == .revoked {
			confirm(L("Certificate revoked"), L("Apps signed with a revoked certificate won't open. Sign anyway?"), actionLabel: L("Sign")) {
				library.sign(app.id, with: certificate, options: options)
			}
		} else {
			library.sign(app.id, with: certificate, options: options)
		}
	}

	private func export(_ app: LibraryApp) {
		isExporting = true
		let bundle = app.signedBundle
		let fileName = "\(app.displayName) \(app.version).ipa".replacingOccurrences(of: "/", with: "-")
		let destination = Paths.temporary("Export").appendingPathComponent(fileName)
		Task.detached(priority: .userInitiated) {
			let result = Result { try Packager.makeIPA(from: bundle, to: destination) }
			await MainActor.run {
				isExporting = false
				switch result {
				case .success:
					share(destination)
				case .failure(let error):
					showAlert(L("Export failed"), error.localizedDescription)
				}
			}
		}
	}
}
