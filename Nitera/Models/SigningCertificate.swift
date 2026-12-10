import Foundation

/// One imported .p12 + .mobileprovision pair. The files live in its own
/// directory under Application Support; the password lives in SecretStore.
struct SigningCertificate: Codable, Identifiable, Hashable {
	enum Status: String, Codable {
		case unknown, valid, revoked
	}

	let id: UUID
	var name: String
	var teamName: String
	var teamID: String
	var applicationIdentifier: String
	var profileExpiresAt: Date
	var certificateExpiresAt: Date?
	var status: Status

	var directory: URL { Paths.certificates.appendingPathComponent(id.uuidString, isDirectory: true) }
	var p12URL: URL { directory.appendingPathComponent("certificate.p12") }
	var profileURL: URL { directory.appendingPathComponent("profile.mobileprovision") }

	/// Whichever runs out first: the signing certificate or the profile.
	var expiresAt: Date { min(profileExpiresAt, certificateExpiresAt ?? profileExpiresAt) }
}
