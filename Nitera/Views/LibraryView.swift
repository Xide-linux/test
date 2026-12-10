import SwiftUI
import PartyUI
import UniformTypeIdentifiers

extension UTType {
	/// Declared in Info.plist (UTImportedTypeDeclarations) so pickers and
	/// "Open in" both recognize .ipa files.
	static let ipa = UTType(importedAs: "com.apple.itunes.ipa", conformingTo: .data)
	static let mobileProvision = UTType(filenameExtension: "mobileprovision", conformingTo: .data) ?? .data
}

struct LibraryView: View {
	@EnvironmentObject private var library: LibraryStore
	@EnvironmentObject private var certificates: CertificateStore
	@State private var installing: LibraryApp?

	var body: some View {
		NavigationStack {
			List {
				if let progress = library.importProgress {
					Section {
						PlainAlert(icon: "arrow.down.app", text: L("Importing app…"))
						ProgressView(value: progress)
					}
				}

				Section {
					if library.apps.isEmpty {
						Button(action: importApp) {
							NavigationLabel(text: L("Import IPA"), icon: "plus", footer: L("Choose a decrypted .ipa from Files."), showChevron: false)
						}
						.disabled(library.importProgress != nil)
					}
					ForEach(library.apps) { app in
						NavigationLink { AppDetailView(appID: app.id) } label: {
							AppRow(app: app, isSigning: library.signingIDs.contains(app.id)) {
								whenReadyToSign(app, with: certificates.selected) { installing = app }
							}
						}
						.swipeActions {
							Button(role: .destructive) { confirmDelete(app) } label: {
								Image(systemName: "trash")
							}
						}
					}
				} header: {
					HeaderLabel(text: "\(L("Apps")) (\(library.apps.count))", icon: "square.stack.3d.up")
				}
			}
			.navigationTitle("Library")
			.navigationBarTitleDisplayMode(.large)
			.toolbarAction(L("Import IPA"), icon: "plus", visible: !library.apps.isEmpty, isBusy: library.importProgress != nil, action: importApp)
			.sheet(item: $installing) { InstallSheet(appID: $0.id) }
		}
	}

	@MainActor
	private func importApp() {
		pickFile([.ipa]) { library.importIPA(from: $0) }
	}

	private func confirmDelete(_ app: LibraryApp) {
		confirm(
			L("Remove app?"),
			"\(app.name) \(L("and its signed copy will be removed from Nitera. Installed copies stay on your Home Screen."))",
			actionLabel: L("Remove")
		) { library.delete(app.id) }
	}
}

struct AppRow: View {
	let app: LibraryApp
	var isSigning = false
	/// Shows an App Store style Install button when set.
	var onInstall: (() -> Void)? = nil

	var body: some View {
		HStack(spacing: 14) {
			AppIcon(image: app.icon)
			VStack(alignment: .leading, spacing: 2) {
				Text(app.displayName)
					.fontWeight(.semibold)
					.lineLimit(1)
				Text("\(app.version) · \(app.displayBundleID)")
					.font(.subheadline)
					.foregroundStyle(.secondary)
					.lineLimit(1)
				status
			}
			.frame(maxWidth: .infinity, alignment: .leading)
			if let onInstall, !app.isEncrypted {
				Button(L("Install"), action: onInstall)
					.buttonStyle(GetButtonStyle())
					.disabled(isSigning)
			}
		}
	}

	@ViewBuilder
	private var status: some View {
		if isSigning {
			Text(L("Signing…"))
				.font(.caption.weight(.medium))
				.foregroundStyle(Color.accentColor)
		} else if app.isEncrypted {
			Text(L("Encrypted, can't be signed"))
				.font(.caption.weight(.medium))
				.foregroundStyle(Theme.destructive)
		} else if let signed = app.signed {
			let expiry = expiryDescription(signed.expiresAt)
			Text("\(L("Signed")) · \(expiry.text)")
				.font(.caption.weight(.medium))
				.foregroundStyle(expiry.color)
		} else {
			Text(L("Not signed"))
				.font(.caption.weight(.medium))
				.foregroundStyle(.secondary)
		}
	}
}
