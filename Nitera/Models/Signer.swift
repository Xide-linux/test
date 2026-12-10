import Foundation
import Zsign
import ZIPFoundation

/// Saved per app, so every install and export uses the same choices.
struct SigningOptions: Codable, Hashable {
	/// Empty keeps the app's own value.
	var name = ""
	var bundleID = ""
	/// Ship the certificate inside the app (Nitera only, see BundledCertificate).
	var includeCertificate = false
}

/// Runs a signing job: copy the original bundle, sign the copy with zsign
/// (which also applies the new name and bundle id, nested extensions
/// included), verify it, then replace the app's signed copy.
enum Signer {
	/// zsign keeps global state and we redirect stdout around it: one job at a time.
	private static let lock = NSLock()

	static func sign(app: LibraryApp, certificate: SigningCertificate, options: SigningOptions) throws -> LibraryApp.SignedInfo {
		lock.lock()
		defer { lock.unlock() }

		guard !app.isEncrypted else { throw NiteraError.encryptedApp }
		guard let password = SecretStore.load(for: certificate.id) else { throw NiteraError.missingPassword }
		let profile = try ProvisioningProfile(contentsOf: certificate.profileURL)

		let fileManager = FileManager.default
		let work = Paths.temporary("Sign")
		defer { try? fileManager.removeItem(at: work) }
		let bundle = work.appendingPathComponent(app.bundleName, isDirectory: true)
		try fileManager.copyItem(at: app.originalBundle, to: bundle)

		var bundleID = options.bundleID.nonEmpty ?? app.bundleID
		if let locked = profile.explicitBundleID, locked != bundleID {
			AppLog.shared.append("Profile only allows \(locked); using it as the bundle id")
			bundleID = locked
		}
		let name = options.name.nonEmpty ?? app.name
		if name != app.name {
			renameLocalizations(in: bundle, to: name)
		}
		// Watch apps can't be sideloaded and their placeholder stubs break signing.
		for leftover in ["Watch", "com.apple.WatchPlaceholder"] {
			try? fileManager.removeItem(at: bundle.appendingPathComponent(leftover))
		}
		removeSupportedDevices(in: bundle)
		// An explicit profile covers one bundle id and extensions need their own, so iOS would refuse the whole app.
		if profile.explicitBundleID != nil {
			for folder in ["PlugIns", "Extensions"] where fileManager.fileExists(atPath: bundle.appendingPathComponent(folder).path) {
				try? fileManager.removeItem(at: bundle.appendingPathComponent(folder))
				AppLog.shared.append("Removed \(folder): this certificate's profile allows only one bundle id")
			}
		}
		if options.includeCertificate {
			try BundledCertificate.embed(p12: certificate.p12URL, profile: certificate.profileURL, password: password, in: bundle)
			AppLog.shared.append("Included \(certificate.name) for import on first launch")
		}

		AppLog.shared.append("Signing \(name) (\(bundleID)) with \(certificate.name)")
		let succeeded = StdoutCapture.run(prefix: "[zsign]") {
			Zsign.sign(
				appPath: bundle.path,
				provisionPath: certificate.profileURL.path,
				p12Path: certificate.p12URL.path,
				p12Password: password,
				customIdentifier: bundleID == app.bundleID ? "" : bundleID,
				customName: name == app.name ? "" : name
			)
		}
		guard succeeded else { throw NiteraError.signingFailed }
		// iOS refuses developer-signed apps without their profile; never ship one.
		guard fileManager.fileExists(atPath: bundle.appendingPathComponent("embedded.mobileprovision").path) else {
			throw NiteraError.profileNotEmbedded
		}

		let destination = app.signedBundle
		try? fileManager.removeItem(at: destination)
		try fileManager.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
		try fileManager.moveItem(at: bundle, to: destination)

		return LibraryApp.SignedInfo(
			certificateName: certificate.name,
			name: name,
			bundleID: bundleID,
			expiresAt: certificate.expiresAt
		)
	}

	/// Decrypted IPAs often list only the devices they were downloaded on, and
	/// iOS refuses them anywhere else. Feather drops the list too.
	private static func removeSupportedDevices(in bundle: URL) {
		let plist = bundle.appendingPathComponent("Info.plist")
		guard let data = try? Data(contentsOf: plist),
		      var info = (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any],
		      info["UISupportedDevices"] != nil else { return }
		info["UISupportedDevices"] = nil
		try? PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0).write(to: plist, options: .atomic)
		AppLog.shared.append("Removed UISupportedDevices so the app installs on this device")
	}

	/// zsign renames the Info.plist display name, but a localized one
	/// (<lang>.lproj/InfoPlist.strings) still wins on the Home Screen.
	private static func renameLocalizations(in bundle: URL, to name: String) {
		let folders = (try? FileManager.default.contentsOfDirectory(at: bundle, includingPropertiesForKeys: nil)) ?? []
		for folder in folders where folder.pathExtension == "lproj" {
			let strings = folder.appendingPathComponent("InfoPlist.strings")
			guard let data = try? Data(contentsOf: strings),
			      var values = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
			      values["CFBundleDisplayName"] != nil else { continue }
			values["CFBundleDisplayName"] = name
			try? PropertyListSerialization.data(fromPropertyList: values, format: .binary, options: 0)
				.write(to: strings, options: .atomic)
		}
	}
}

/// Turns a signed bundle back into an .ipa.
enum Packager {
	/// Stored (uncompressed) zips: these IPAs only travel to iOS on this device
	/// or out through the share sheet, so speed beats size.
	static func makeIPA(from bundle: URL, to destination: URL) throws {
		let fileManager = FileManager.default
		let stage = Paths.temporary("Package")
		defer { try? fileManager.removeItem(at: stage) }
		let payload = stage.appendingPathComponent("Payload", isDirectory: true)
		try fileManager.createDirectory(at: payload, withIntermediateDirectories: true)
		try fileManager.copyItem(at: bundle, to: payload.appendingPathComponent(bundle.lastPathComponent))
		try? fileManager.removeItem(at: destination)
		try fileManager.zipItem(at: payload, to: destination, shouldKeepParent: true, compressionMethod: .none)
	}
}
