import Combine
import Foundation

/// App-wide activity log: imports, signing (including zsign's own output) and
/// installs all append here, so Settings > Logs shows one continuous history.
final class AppLog: ObservableObject {
	static let shared = AppLog()
	private init() {}

	@Published private(set) var lines: [String] = []

	private static let timestamp: DateFormatter = {
		let formatter = DateFormatter()
		formatter.dateFormat = "HH:mm:ss"
		return formatter
	}()

	/// Main-safe by construction: signing and the install server log from
	/// background queues, so callers never need to hop.
	func append(_ line: String) {
		guard !line.isEmpty else { return }
		let stamped = "\(Self.timestamp.string(from: Date())) \(line)"
		if Thread.isMainThread {
			store(stamped)
		} else {
			DispatchQueue.main.async { self.store(stamped) }
		}
	}

	func clear() {
		if Thread.isMainThread {
			lines.removeAll()
		} else {
			DispatchQueue.main.async { self.lines.removeAll() }
		}
	}

	var text: String { lines.joined(separator: "\n") }

	private func store(_ line: String) {
		lines.append(line)
		if lines.count > 1000 {
			lines.removeFirst(lines.count - 1000)
		}
	}
}
