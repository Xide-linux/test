import Foundation

/// Where Nitera keeps things. Certificates and apps live in Application
/// Support (invisible to Files); exported IPAs are temporary.
enum Paths {
	static let root: URL = {
		let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
		return ensure(base.appendingPathComponent("Nitera", isDirectory: true))
	}()

	static var certificates: URL { ensure(root.appendingPathComponent("Certificates", isDirectory: true)) }
	static var apps: URL { ensure(root.appendingPathComponent("Apps", isDirectory: true)) }

	/// Our own corner of tmp. "Open in" copies land elsewhere in tmp and must
	/// survive the cleanup at launch.
	private static var scratch: URL {
		FileManager.default.temporaryDirectory.appendingPathComponent("Nitera", isDirectory: true)
	}

	/// A fresh, empty work directory.
	static func temporary(_ prefix: String) -> URL {
		ensure(scratch.appendingPathComponent("\(prefix)-\(UUID().uuidString)", isDirectory: true))
	}

	/// Work directories left behind by a crash or a kill mid-operation, and
	/// exported IPAs from the last session.
	static func clearTemporary() {
		try? FileManager.default.removeItem(at: scratch)
	}

	@discardableResult
	private static func ensure(_ url: URL) -> URL {
		try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
		return url
	}
}

enum NiteraError: LocalizedError {
	case invalidProfile
	case wrongPassword
	case noAppInIPA
	case invalidApp
	case encryptedApp
	case missingPassword
	case noCertificate
	case signingFailed
	case alreadySigning
	case profileNotEmbedded
	case notSigned

	var errorDescription: String? {
		switch self {
		case .invalidProfile: return L("That .mobileprovision file couldn't be read.")
		case .wrongPassword: return L("The password is wrong, or the .p12 doesn't belong to this provisioning profile.")
		case .noAppInIPA: return L("This .ipa has no app inside its Payload folder.")
		case .invalidApp: return L("The app's Info.plist is missing or unreadable.")
		case .encryptedApp: return L("This app is still encrypted (App Store copy). Only decrypted IPAs can be signed.")
		case .missingPassword: return L("The certificate's password is missing. Remove the certificate and import it again.")
		case .noCertificate: return L("Import and select a certificate first.")
		case .signingFailed: return L("Signing failed. Settings > Logs has zsign's output.")
		case .alreadySigning: return L("This app is already being signed.")
		case .profileNotEmbedded: return L("Signing finished but the provisioning profile wasn't embedded, so iOS would refuse the app.")
		case .notSigned: return L("Sign the app first.")
		}
	}
}
