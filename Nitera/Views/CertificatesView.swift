import SwiftUI
import PartyUI
import UniformTypeIdentifiers

struct CertificatesView: View {
	@EnvironmentObject private var certificates: CertificateStore
	@State private var showImport = false

	var body: some View {
		NavigationStack {
			List {
				Section {
					if certificates.certificates.isEmpty {
						PlainAlert(icon: "checkmark.seal", text: L("No certificates yet. Import a .p12 with its provisioning profile."))
					}
					ForEach(certificates.certificates) { certificate in
						Button { certificates.selectedID = certificate.id } label: {
							CertificateRow(certificate: certificate, isSelected: certificate.id == certificates.selectedID)
						}
						.swipeActions {
							Button(role: .destructive) { confirmDelete(certificate) } label: {
								Image(systemName: "trash")
							}
						}
						.contextMenu {
							Button { rename(certificate) } label: {
								Label(L("Rename"), systemImage: "pencil")
							}
							Button { certificates.refreshStatus(of: certificate.id) } label: {
								Label(L("Check status"), systemImage: "arrow.clockwise")
							}
							Button(role: .destructive) { confirmDelete(certificate) } label: {
								Label(L("Remove"), systemImage: "trash")
							}
						}
					}
				} header: {
					HeaderLabel(text: "\(L("Certificates")) (\(certificates.certificates.count))", icon: "checkmark.seal")
				} footer: {
					if !certificates.certificates.isEmpty {
						Text(L("Tap a certificate to sign with it. Long-press for more."))
					}
				}

				Section {
					Button { showImport = true } label: {
						NavigationLabel(
							text: L("Import certificate"),
							icon: "plus",
							footer: L("A .p12, its password and a .mobileprovision."),
							showChevron: false
						)
					}
					LinkRow(
						title: L("Get a certificate"),
						footer: "nitera.cc",
						icon: Image("NiteraLogo").resizable().scaledToFit(),
						color: Theme.niteraPurple,
						url: Links.nitera
					)
				}
			}
			.navigationTitle("Certificates")
			.navigationBarTitleDisplayMode(.large)
			.toolbarAction(L("Check all"), icon: "arrow.clockwise", visible: !certificates.certificates.isEmpty) {
				certificates.refreshAll()
			}
			.sheet(isPresented: $showImport) { CertificateImportView() }
		}
	}

	private func rename(_ certificate: SigningCertificate) {
		prompt(L("Rename certificate"), placeholder: certificate.name, text: certificate.name) { value in
			if let value { certificates.rename(certificate.id, to: value) }
		}
	}

	private func confirmDelete(_ certificate: SigningCertificate) {
		confirm(
			L("Remove certificate?"),
			"\(certificate.name) \(L("will be removed from Nitera. Apps already signed with it keep working."))",
			actionLabel: L("Remove")
		) { certificates.delete(certificate.id) }
	}
}

struct CertificateRow: View {
	let certificate: SigningCertificate
	let isSelected: Bool

	var body: some View {
		let expiry = expiryDescription(certificate.expiresAt)
		let isRevoked = certificate.status == .revoked
		HStack(spacing: 14) {
			Image(systemName: isRevoked ? "xmark.seal.fill" : "checkmark.seal.fill")
				.font(.title2)
				.foregroundStyle(isRevoked ? Theme.destructive : expiry.color)
				.frame(width: 32)
			VStack(alignment: .leading, spacing: 2) {
				Text(certificate.name)
					.fontWeight(.semibold)
					.lineLimit(1)
				Text(certificate.teamName.isEmpty ? certificate.teamID : "\(certificate.teamName) (\(certificate.teamID))")
					.font(.subheadline)
					.foregroundStyle(.secondary)
					.lineLimit(1)
				Text(isRevoked ? L("Revoked") : expiry.text)
					.font(.caption.weight(.medium))
					.foregroundStyle(isRevoked ? Theme.destructive : expiry.color)
			}
			.frame(maxWidth: .infinity, alignment: .leading)
			if isSelected {
				Image(systemName: "checkmark")
					.font(.body.weight(.semibold))
					.foregroundStyle(Color.accentColor)
			}
		}
		.foregroundStyle(Color(.label))
	}
}

struct CertificateImportView: View {
	@EnvironmentObject private var certificates: CertificateStore
	@Environment(\.dismiss) private var dismiss
	@State private var p12: URL?
	@State private var profile: URL?
	@State private var password = ""
	@State private var pickerType: UTType = .pkcs12
	@State private var showPicker = false

	var body: some View {
		NavigationStack {
			List {
				Section {
					Button { pick(.pkcs12) } label: {
						NavigationLabel(
							text: p12?.lastPathComponent ?? L("Choose .p12"),
							icon: "key",
							footer: p12 == nil ? L("The signing certificate with its private key.") : "",
							showChevron: false
						)
					}
					Button { pick(.mobileProvision) } label: {
						NavigationLabel(
							text: profile?.lastPathComponent ?? L("Choose .mobileprovision"),
							icon: "doc.badge.gearshape",
							footer: profile == nil ? L("The provisioning profile that includes this device.") : "",
							showChevron: false
						)
					}
				} header: {
					HeaderLabel(text: L("Files"), icon: "doc")
				}

				Section {
					SecureField(L("Password"), text: $password)
						.textContentType(.password)
				} header: {
					HeaderLabel(text: L("Password"), icon: "lock")
				} footer: {
					Text(L("Leave empty if the .p12 has no password."))
				}
			}
			.navigationTitle("Import Certificate")
			.navigationBarTitleDisplayMode(.inline)
			.toolbar {
				ToolbarItem(placement: .navigationBarLeading) {
					Button { dismiss() } label: {
						ToolbarLabel(L("Cancel"), icon: "xmark")
					}
				}
			}
			.toolbarAction(L("Import"), isEnabled: p12 != nil && profile != nil) { importPair() }
			// One importer for both files: SwiftUI only honors one per view.
			.fileImporter(isPresented: $showPicker, allowedContentTypes: [pickerType]) { result in
				switch result {
				case .success(let url):
					if pickerType == .pkcs12 { p12 = url } else { profile = url }
				case .failure(let error):
					showAlert(L("Could not open file"), error.localizedDescription)
				}
			}
		}
	}

	private func pick(_ type: UTType) {
		pickerType = type
		showPicker = true
	}

	private func importPair() {
		guard let p12, let profile else { return }
		let p12Access = p12.startAccessingSecurityScopedResource()
		let profileAccess = profile.startAccessingSecurityScopedResource()
		defer {
			if p12Access { p12.stopAccessingSecurityScopedResource() }
			if profileAccess { profile.stopAccessingSecurityScopedResource() }
		}
		do {
			try certificates.importCertificate(p12: p12, profile: profile, password: password)
			haptic(.success)
			dismiss()
		} catch {
			haptic(.error)
			showAlert(L("Could not import certificate"), error.localizedDescription)
		}
	}
}
