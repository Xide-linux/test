import Foundation

/// What Nitera reads out of an .app bundle on import.
struct AppBundleInfo {
	let name: String
	let bundleID: String
	let version: String
	let build: String
	let minimumOS: String?
	let iconFile: String?
	let isEncrypted: Bool

	init(at appURL: URL) throws {
		guard
			let data = try? Data(contentsOf: appURL.appendingPathComponent("Info.plist")),
			let info = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
			let bundleID = info["CFBundleIdentifier"] as? String,
			let executable = info["CFBundleExecutable"] as? String
		else {
			throw NiteraError.invalidApp
		}

		self.bundleID = bundleID
		name = (info["CFBundleDisplayName"] as? String)?.nonEmpty
			?? (info["CFBundleName"] as? String)?.nonEmpty
			?? executable
		build = info["CFBundleVersion"] as? String ?? ""
		version = (info["CFBundleShortVersionString"] as? String)?.nonEmpty ?? build
		minimumOS = info["MinimumOSVersion"] as? String
		iconFile = Self.findIcon(in: appURL, info: info)
		isEncrypted = MachOScanner.isEncrypted(appURL.appendingPathComponent(executable))
	}

	/// The biggest loose PNG matching the declared icon names. Apps that only
	/// ship their icon inside Assets.car get the placeholder.
	private static func findIcon(in appURL: URL, info: [String: Any]) -> String? {
		var names: [String] = []
		for key in ["CFBundleIcons", "CFBundleIcons~ipad"] {
			guard let icons = info[key] as? [String: Any],
			      let primary = icons["CFBundlePrimaryIcon"] as? [String: Any] else { continue }
			names += primary["CFBundleIconFiles"] as? [String] ?? []
			if let name = primary["CFBundleIconName"] as? String { names.append(name) }
		}
		names += info["CFBundleIconFiles"] as? [String] ?? []
		if let file = info["CFBundleIconFile"] as? String { names.append(file) }
		names.append("AppIcon")
		let prefixes = names.map { $0.replacingOccurrences(of: ".png", with: "") }.filter { !$0.isEmpty }

		let files = (try? FileManager.default.contentsOfDirectory(atPath: appURL.path)) ?? []
		let candidates = files.filter { file in
			file.lowercased().hasSuffix(".png") && prefixes.contains { file.hasPrefix($0) }
		}
		func size(_ file: String) -> Int {
			let attributes = try? FileManager.default.attributesOfItem(atPath: appURL.appendingPathComponent(file).path)
			return (attributes?[.size] as? NSNumber)?.intValue ?? 0
		}
		return candidates.max { size($0) < size($1) }
	}
}
