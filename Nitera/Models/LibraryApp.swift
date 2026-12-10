import SwiftUI
import UIKit

/// One imported app. The untouched bundle stays in `original/`; the latest
/// signed copy (if any) lives next to it in `signed/`.
struct LibraryApp: Codable, Identifiable, Hashable {
	struct SignedInfo: Codable, Hashable {
		var certificateName: String
		var name: String
		var bundleID: String
		var expiresAt: Date
	}

	let id: UUID
	var name: String
	var bundleID: String
	var version: String
	var build: String
	var minimumOS: String?
	var bundleName: String
	var iconFile: String?
	var isEncrypted: Bool
	var signed: SignedInfo?
	/// Optional so libraries saved before options existed still load.
	var options: SigningOptions?

	var directory: URL { Paths.apps.appendingPathComponent(id.uuidString, isDirectory: true) }

	var originalBundle: URL {
		directory.appendingPathComponent("original", isDirectory: true).appendingPathComponent(bundleName, isDirectory: true)
	}

	var signedBundle: URL {
		directory.appendingPathComponent("signed", isDirectory: true).appendingPathComponent(bundleName, isDirectory: true)
	}

	var displayName: String { signed?.name ?? name }
	var displayBundleID: String { signed?.bundleID ?? bundleID }

	var icon: Image {
		guard let iconFile else { return Image(uiImage: UIImage()) }
		return Image(uiImage: IconCache.image(at: originalBundle.appendingPathComponent(iconFile)))
	}

	/// True when the app asks for a newer iOS than this device runs.
	var needsNewerOS: Bool {
		guard let minimumOS else { return false }
		let os = ProcessInfo.processInfo.operatingSystemVersion
		let current = "\(os.majorVersion).\(os.minorVersion).\(os.patchVersion)"
		return minimumOS.compare(current, options: .numeric) == .orderedDescending
	}
}

/// App icons are read from disk once per launch, not on every row render.
enum IconCache {
	private static let cache = NSCache<NSURL, UIImage>()

	static func image(at url: URL) -> UIImage {
		if let cached = cache.object(forKey: url as NSURL) { return cached }
		let image = UIImage(contentsOfFile: url.path) ?? UIImage()
		cache.setObject(image, forKey: url as NSURL)
		return image
	}
}
