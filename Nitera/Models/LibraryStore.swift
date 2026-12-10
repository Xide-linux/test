import Foundation
import ZIPFoundation

@MainActor
final class LibraryStore: ObservableObject {
	static let shared = LibraryStore()

	@Published private(set) var apps: [LibraryApp] = []
	/// Fraction of the running import, nil while idle.
	@Published private(set) var importProgress: Double?
	@Published private(set) var signingIDs: Set<UUID> = []

	private let indexURL = Paths.root.appendingPathComponent("library.json")

	private init() {
		if let data = try? Data(contentsOf: indexURL),
		   let saved = try? JSONDecoder().decode([LibraryApp].self, from: data) {
			// Drop entries whose files vanished (e.g. a restore without app data).
			apps = saved.filter { FileManager.default.fileExists(atPath: $0.originalBundle.path) }
		}
	}

	func app(_ id: UUID) -> LibraryApp? {
		apps.first { $0.id == id }
	}

	// MARK: - Import

	/// "Open in Nitera" from Files, Safari or AirDrop.
	func handleOpenURL(_ url: URL) {
		guard url.isFileURL, url.pathExtension.lowercased() == "ipa" else { return }
		importIPA(from: url)
	}

	func importIPA(from url: URL) {
		guard importProgress == nil else {
			showAlert(L("Import in progress"), L("Wait for the current import to finish."))
			return
		}
		importProgress = 0
		AppLog.shared.append("Importing \(url.lastPathComponent)")

		Task.detached(priority: .userInitiated) {
			let accessing = url.startAccessingSecurityScopedResource()
			defer {
				if accessing { url.stopAccessingSecurityScopedResource() }
				// The file picker and "Open in" hand us a private copy in an Inbox folder; don't keep it.
				if url.path.contains("Inbox/") { try? FileManager.default.removeItem(at: url) }
			}
			do {
				let app = try LibraryStore.unpack(url) { fraction in
					Task { @MainActor in
						if LibraryStore.shared.importProgress != nil {
							LibraryStore.shared.importProgress = fraction
						}
					}
				}
				await MainActor.run {
					LibraryStore.shared.finishImport(app)
				}
			} catch {
				await MainActor.run {
					LibraryStore.shared.importProgress = nil
					AppLog.shared.append("Import failed: \(error.localizedDescription)")
					haptic(.error)
					showAlert(L("Could not import app"), error.localizedDescription)
				}
			}
		}
	}

	private func finishImport(_ app: LibraryApp) {
		importProgress = nil
		apps.insert(app, at: 0)
		persist()
		AppLog.shared.append("Imported \(app.name) \(app.version) (\(app.bundleID))")
		haptic(.success)
		if app.isEncrypted {
			showAlert(L("Encrypted app"), NiteraError.encryptedApp.errorDescription ?? "")
		}
	}

	/// Unzips the IPA and moves its .app into the library. Runs off the main actor.
	nonisolated private static func unpack(_ source: URL, progress report: @escaping (Double) -> Void) throws -> LibraryApp {
		let fileManager = FileManager.default
		let work = Paths.temporary("Import")
		defer { try? fileManager.removeItem(at: work) }

		let progress = Progress()
		let throttle = ProgressThrottle()
		let observation = progress.observe(\.fractionCompleted) { progress, _ in
			let fraction = progress.fractionCompleted
			if throttle.shouldReport(fraction) { report(fraction) }
		}
		defer { observation.invalidate() }
		try fileManager.unzipItem(at: source, to: work, progress: progress)

		let payload = work.appendingPathComponent("Payload", isDirectory: true)
		let contents = (try? fileManager.contentsOfDirectory(atPath: payload.path)) ?? []
		guard let bundleName = contents.first(where: { $0.lowercased().hasSuffix(".app") }) else {
			throw NiteraError.noAppInIPA
		}
		let bundle = payload.appendingPathComponent(bundleName, isDirectory: true)
		let info = try AppBundleInfo(at: bundle)

		let app = LibraryApp(
			id: UUID(),
			name: info.name,
			bundleID: info.bundleID,
			version: info.version,
			build: info.build,
			minimumOS: info.minimumOS,
			bundleName: bundleName,
			iconFile: info.iconFile,
			isEncrypted: info.isEncrypted,
			signed: nil
		)
		try fileManager.createDirectory(at: app.originalBundle.deletingLastPathComponent(), withIntermediateDirectories: true)
		try fileManager.moveItem(at: bundle, to: app.originalBundle)
		return app
	}

	// MARK: - Signing

	/// Installs and exports both sign first, so they always carry the current
	/// certificate and options. Returns the app with its new signed copy.
	func sign(_ id: UUID, with certificate: SigningCertificate) async throws -> LibraryApp {
		guard let app = self.app(id) else { throw NiteraError.invalidApp }
		guard !signingIDs.contains(id) else { throw NiteraError.alreadySigning }
		signingIDs.insert(id)
		defer { signingIDs.remove(id) }

		let options = app.options ?? SigningOptions()
		do {
			let signed = try await Task.detached(priority: .userInitiated) {
				try Signer.sign(app: app, certificate: certificate, options: options)
			}.value
			guard let index = apps.firstIndex(where: { $0.id == id }) else { throw NiteraError.invalidApp }
			apps[index].signed = signed
			persist()
			AppLog.shared.append("Signed \(signed.name) with \(signed.certificateName)")
			return apps[index]
		} catch {
			AppLog.shared.append("Signing failed: \(error.localizedDescription)")
			throw error
		}
	}

	func setOptions(_ id: UUID, _ options: SigningOptions) {
		guard let index = apps.firstIndex(where: { $0.id == id }) else { return }
		apps[index].options = options
		persist()
	}

	// MARK: - Removal

	func delete(_ id: UUID) {
		guard let app = self.app(id) else { return }
		try? FileManager.default.removeItem(at: app.directory)
		apps.removeAll { $0.id == id }
		persist()
		AppLog.shared.append("Removed \(app.name)")
	}

	private func persist() {
		do {
			try JSONEncoder().encode(apps).write(to: indexURL, options: .atomic)
		} catch {
			AppLog.shared.append("Could not save the library: \(error.localizedDescription)")
		}
	}
}

/// Turns per-file progress callbacks into at most ~100 UI updates. KVO calls
/// it from the one unzip thread, so no locking.
final class ProgressThrottle {
	private var last = -1.0

	func shouldReport(_ fraction: Double) -> Bool {
		guard fraction - last >= 0.01 || fraction >= 1 else { return false }
		last = fraction
		return true
	}
}
