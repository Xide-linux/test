import Foundation
import Security

/// p12 passwords, kept out of the plain-text index. Keychain first; some
/// sideload setups break keychain access (errSecMissingEntitlement), so a
/// file with complete-until-first-unlock protection is the fallback.
enum SecretStore {
	private static let service = "cc.nitera.certificate-password"

	static func save(_ secret: String, for id: UUID) {
		let data = Data(secret.utf8)
		SecItemDelete(baseQuery(id) as CFDictionary)
		var attributes = baseQuery(id)
		attributes[kSecValueData as String] = data
		attributes[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
		let status = SecItemAdd(attributes as CFDictionary, nil)
		guard status != errSecSuccess else { return }
		AppLog.shared.append("Keychain unavailable (\(status)); storing the password in a protected file")
		try? data.write(to: fallbackURL(id), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
	}

	static func load(for id: UUID) -> String? {
		var query = baseQuery(id)
		query[kSecReturnData as String] = true
		query[kSecMatchLimit as String] = kSecMatchLimitOne
		var item: CFTypeRef?
		if SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess, let data = item as? Data {
			return String(decoding: data, as: UTF8.self)
		}
		if let data = try? Data(contentsOf: fallbackURL(id)) {
			return String(decoding: data, as: UTF8.self)
		}
		return nil
	}

	static func delete(for id: UUID) {
		SecItemDelete(baseQuery(id) as CFDictionary)
		try? FileManager.default.removeItem(at: fallbackURL(id))
	}

	private static func baseQuery(_ id: UUID) -> [String: Any] {
		[
			kSecClass as String: kSecClassGenericPassword,
			kSecAttrService as String: service,
			kSecAttrAccount as String: id.uuidString,
		]
	}

	private static func fallbackURL(_ id: UUID) -> URL {
		Paths.certificates.appendingPathComponent(id.uuidString, isDirectory: true).appendingPathComponent("password")
	}
}
