import Foundation

/// The parts of a .mobileprovision Nitera cares about. The file is a CMS
/// envelope around an XML plist; iOS has no public CMS decoder, so the plist
/// is cut out by its markers (the signature itself is checked by iOS at
/// install time, not by us).
struct ProvisioningProfile {
	let name: String
	let teamName: String
	let teamID: String
	/// e.g. "ABCDE12345.*" (wildcard) or "ABCDE12345.com.example.app".
	let applicationIdentifier: String
	let expirationDate: Date

	var isWildcard: Bool { applicationIdentifier.hasSuffix("*") }

	/// The bundle id an explicit (non-wildcard) profile is locked to.
	var explicitBundleID: String? {
		guard !isWildcard, let dot = applicationIdentifier.firstIndex(of: ".") else { return nil }
		return String(applicationIdentifier[applicationIdentifier.index(after: dot)...])
	}

	init(contentsOf url: URL) throws {
		let data = try Data(contentsOf: url)
		guard
			let start = data.range(of: Data("<?xml".utf8)),
			let end = data.range(of: Data("</plist>".utf8), in: start.lowerBound..<data.endIndex),
			let plist = try? PropertyListSerialization.propertyList(
				from: data.subdata(in: start.lowerBound..<end.upperBound), format: nil
			) as? [String: Any],
			let expiration = plist["ExpirationDate"] as? Date
		else {
			throw NiteraError.invalidProfile
		}

		let entitlements = plist["Entitlements"] as? [String: Any] ?? [:]
		name = plist["Name"] as? String ?? "Unknown profile"
		teamName = plist["TeamName"] as? String ?? ""
		teamID = (plist["TeamIdentifier"] as? [String])?.first ?? ""
		applicationIdentifier = entitlements["application-identifier"] as? String ?? ""
		expirationDate = expiration
	}
}
