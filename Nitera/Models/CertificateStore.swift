import Foundation
import Zsign
import ZsignC

@MainActor
final class CertificateStore: ObservableObject {
	static let shared = CertificateStore()

	@Published private(set) var certificates: [SigningCertificate] = []
	/// Selection is stored by id, so adding or removing certificates never
	/// silently switches which one signs.
	@Published var selectedID: UUID? {
		didSet { UserDefaults.standard.set(selectedID?.uuidString, forKey: Self.selectionKey) }
	}

	private static let selectionKey = "selectedCertificate"
	private static let bundledKey = "importedBundledCertificate"
	private let indexURL = Paths.root.appendingPathComponent("certificates.json")

	private init() {
		if let data = try? Data(contentsOf: indexURL),
		   let saved = try? JSONDecoder().decode([SigningCertificate].self, from: data) {
			certificates = saved
		}
		let stored = UserDefaults.standard.string(forKey: Self.selectionKey).flatMap(UUID.init(uuidString:))
		selectedID = certificates.contains { $0.id == stored } ? stored : certificates.first?.id
		importBundledCertificate()
	}

	var selected: SigningCertificate? {
		certificates.first { $0.id == selectedID }
	}

	// MARK: - Import

	/// Validates the pair (profile parses, password opens the p12) and copies
	/// both files in. Revocation is checked afterwards, in the background.
	func importCertificate(p12: URL, profile: URL, password: String) throws {
		let parsed = try ProvisioningProfile(contentsOf: profile)
		guard Self.passwordMatches(p12: p12, profile: profile, password: password) else {
			throw NiteraError.wrongPassword
		}

		let certificate = SigningCertificate(
			id: UUID(),
			name: parsed.name,
			teamName: parsed.teamName,
			teamID: parsed.teamID,
			applicationIdentifier: parsed.applicationIdentifier,
			profileExpiresAt: parsed.expirationDate,
			certificateExpiresAt: nil,
			status: .unknown
		)

		let fileManager = FileManager.default
		try fileManager.createDirectory(at: certificate.directory, withIntermediateDirectories: true)
		do {
			try fileManager.copyItem(at: p12, to: certificate.p12URL)
			try fileManager.copyItem(at: profile, to: certificate.profileURL)
		} catch {
			try? fileManager.removeItem(at: certificate.directory)
			throw error
		}
		SecretStore.save(password, for: certificate.id)

		certificates.insert(certificate, at: 0)
		if selected == nil { selectedID = certificate.id }
		persist()
		AppLog.shared.append("Imported certificate \(certificate.name) (team \(certificate.teamID))")
		refreshStatus(of: certificate.id)
	}

	/// A certificate shipped inside this copy of Nitera (see BundledCertificate).
	/// Each one is imported once, so removing it sticks.
	private func importBundledCertificate() {
		guard let bundled = BundledCertificate(in: Bundle.main.bundleURL),
		      UserDefaults.standard.string(forKey: Self.bundledKey) != bundled.fingerprint else { return }
		do {
			try importCertificate(p12: bundled.p12, profile: bundled.profile, password: bundled.password)
			UserDefaults.standard.set(bundled.fingerprint, forKey: Self.bundledKey)
		} catch {
			AppLog.shared.append("Bundled certificate not imported: \(error.localizedDescription)")
		}
	}

	/// zsign's OpenSSL check, with the "legacy" provider for RC2/3DES p12s.
	/// The profile parse beforehand works around an OpenSSL init-order quirk.
	nonisolated static func passwordMatches(p12: URL, profile: URL, password: String) -> Bool {
		password_check_fix(profile.path)
		defer { password_check_fix_free(profile.path) }
		return p12_password_check(p12.path, password)
	}

	// MARK: - Revocation (OCSP via zsign)

	func refreshAll() {
		for certificate in certificates {
			refreshStatus(of: certificate.id)
		}
	}

	func refreshStatus(of id: UUID) {
		guard let certificate = certificates.first(where: { $0.id == id }) else { return }
		let password = SecretStore.load(for: id) ?? ""
		Zsign.checkRevokage(
			provisionPath: certificate.profileURL.path,
			p12Path: certificate.p12URL.path,
			p12Password: password
		) { status, expiry, error in
			Task { @MainActor in
				self.applyStatus(id: id, status: status, expiry: expiry, error: error)
			}
		}
	}

	private func applyStatus(id: UUID, status: Int32, expiry: Date?, error: String?) {
		guard let index = certificates.firstIndex(where: { $0.id == id }) else { return }
		switch status {
		case 0:
			certificates[index].status = .valid
		case 1:
			certificates[index].status = .revoked
			AppLog.shared.append("Certificate \(certificates[index].name) is revoked")
		default:
			// Network or parse trouble: keep the last known state.
			AppLog.shared.append("Revocation check for \(certificates[index].name): \(error ?? "unknown error")")
		}
		if let expiry { certificates[index].certificateExpiresAt = expiry }
		persist()
	}

	// MARK: - Editing

	func rename(_ id: UUID, to name: String) {
		guard let index = certificates.firstIndex(where: { $0.id == id }), let name = name.nonEmpty else { return }
		certificates[index].name = name
		persist()
	}

	func delete(_ id: UUID) {
		guard let certificate = certificates.first(where: { $0.id == id }) else { return }
		try? FileManager.default.removeItem(at: certificate.directory)
		SecretStore.delete(for: id)
		certificates.removeAll { $0.id == id }
		if selectedID == id { selectedID = certificates.first?.id }
		persist()
	}

	private func persist() {
		do {
			try JSONEncoder().encode(certificates).write(to: indexURL, options: .atomic)
		} catch {
			AppLog.shared.append("Could not save certificates: \(error.localizedDescription)")
		}
	}
}
