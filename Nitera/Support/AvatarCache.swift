import Foundation

/// GitHub avatars for the credits, kept in Caches and downloaded again at
/// most every 12 hours.
enum AvatarCache {
	static let maxAge: TimeInterval = 12 * 60 * 60

	private static let folder = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
		.appendingPathComponent("Avatars", isDirectory: true)

	static func data(for user: String) async -> Data? {
		let file = folder.appendingPathComponent(user)
		if isFresh(file), let data = try? Data(contentsOf: file) { return data }

		// 120 px covers PartyUI's 40 pt credit icon at 3x (the full size is ~10x the bytes).
		let url = URL(string: "https://github.com/\(user).png?size=120")!
		if let (data, response) = try? await URLSession.shared.data(from: url),
		   (response as? HTTPURLResponse)?.statusCode == 200 {
			try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
			try? data.write(to: file, options: .atomic)
			return data
		}
		// Offline: an old picture beats none.
		return try? Data(contentsOf: file)
	}

	static func isFresh(_ file: URL) -> Bool {
		guard let modified = (try? FileManager.default.attributesOfItem(atPath: file.path))?[.modificationDate] as? Date else {
			return false
		}
		return Date().timeIntervalSince(modified) < maxAge
	}
}
