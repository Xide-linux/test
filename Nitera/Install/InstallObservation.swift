import Foundation

/// A before-and-after check also works when iOS finishes between progress polls.
enum AppRegistration: Equatable {
	case unknown, absent
	case installed(bundleURL: URL?, registeredAt: Date?)

	var logLabel: String {
		switch self {
		case .unknown: return "unknown"
		case .absent: return "absent"
		case .installed: return "installed"
		}
	}

	func confirmsInstall(since previous: Self) -> Bool {
		guard case let .installed(url, date) = self else { return false }
		switch previous {
		case .absent: return true
		case .unknown: return false
		case let .installed(oldURL, oldDate):
			if let url, let oldURL, url != oldURL { return true }
			if let date, let oldDate, date > oldDate { return true }
			return false
		}
	}
}

struct InstallObservation {
	enum Status: Equatable {
		case observing(Double?), sent, installed
	}

	let before: AppRegistration
	private var highestFraction = 0.0
	private var lastAdvance: TimeInterval

	init(before: AppRegistration, now: TimeInterval) {
		self.before = before
		lastAdvance = now
	}

	mutating func status(registration: AppRegistration, fraction: Double?, now: TimeInterval) -> Status {
		if registration.confirmsInstall(since: before) { return .installed }
		if let fraction, fraction > highestFraction, fraction <= 1 {
			highestFraction = fraction
			lastAdvance = now
		}
		let quiet = now - lastAdvance
		if quiet >= 10 { return .sent }
		if let fraction, fraction == highestFraction, fraction > 0, fraction < 1, quiet < 3 {
			return .observing(fraction)
		}
		return .observing(nil)
	}
}
