import CryptoKit
import Foundation

/// A certificate shipped inside the app: Nitera.app/Certificate/ holding a
/// .p12, a .mobileprovision and password.txt (optional, for an empty
/// password). Nitera imports its own on launch, so a build can arrive with
/// the user's certificate ready. The files must be in place before signing:
/// the signature seals every file, so adding them afterwards breaks install.
struct BundledCertificate {
	static let folderName = "Certificate"

	let p12: URL
	let profile: URL
	let password: String
	/// Identifies this exact pair, so it's imported once and stays deleted.
	let fingerprint: String

	/// Any file names work, so a script can copy the user's files in as they are.
	init?(in app: URL) {
		let folder = app.appendingPathComponent(Self.folderName, isDirectory: true)
		let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
		guard let p12 = files.first(where: { $0.pathExtension.lowercased() == "p12" }),
		      let profile = files.first(where: { $0.pathExtension.lowercased() == "mobileprovision" }),
		      let p12Data = try? Data(contentsOf: p12),
		      let profileData = try? Data(contentsOf: profile) else { return nil }
		self.p12 = p12
		self.profile = profile
		// `echo pass > password.txt` adds a newline that isn't part of the password.
		password = (try? String(contentsOf: folder.appendingPathComponent("password.txt"), encoding: .utf8))?
			.trimmingCharacters(in: .newlines) ?? ""
		fingerprint = Data(SHA256.hash(data: p12Data + profileData)).base64EncodedString()
	}

	/// Puts a certificate into an unsigned bundle, replacing any already there.
	static func embed(p12: URL, profile: URL, password: String, in app: URL) throws {
		let fileManager = FileManager.default
		let folder = app.appendingPathComponent(folderName, isDirectory: true)
		try? fileManager.removeItem(at: folder)
		try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
		try fileManager.copyItem(at: p12, to: folder.appendingPathComponent("certificate.p12"))
		try fileManager.copyItem(at: profile, to: folder.appendingPathComponent("profile.mobileprovision"))
		try Data(password.utf8).write(to: folder.appendingPathComponent("password.txt"))
	}
}
