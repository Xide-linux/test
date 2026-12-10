import Foundation
import UIKit

/// One "Install" tap: sign with the current certificate and options, package,
/// serve the IPA locally and hand iOS an itms-services link. The manifest
/// comes from palera.in's plist service (itms-services demands HTTPS for it);
/// the IPA itself is served by us.
@MainActor
final class InstallSession: ObservableObject {
	enum Step: Int {
		case sign, package, confirm, send, install
	}

	@Published private(set) var step: Step = .sign
	/// Share of the IPA iOS has fetched so far, during `.send`.
	@Published private(set) var sentFraction: Double = 0
	/// iOS's own progress installing it, during `.install`.
	@Published private(set) var installFraction: Double = 0
	@Published private(set) var isFinished = false
	/// iOS reported the install itself, not just receiving the IPA.
	@Published private(set) var isConfirmed = false
	@Published private(set) var failure: String?
	@Published var showSafari = false
	private(set) var pageURL: URL?

	private let appID: UUID
	private var isStarted = false
	/// The sheet went away; work still in flight must not carry on.
	private var isStopped = false
	private var server: InstallServer?
	private var workDirectory: URL?
	private var backgroundTask: UIBackgroundTaskIdentifier = .invalid

	init(appID: UUID) {
		self.appID = appID
	}

	func start() {
		guard !isStarted else { return }
		isStarted = true
		beginBackgroundTask()
		Task {
			do {
				guard let certificate = CertificateStore.shared.selected else { throw NiteraError.noCertificate }
				let app = try await LibraryStore.shared.sign(appID, with: certificate)
				guard !isStopped else { return }
				guard let signed = app.signed else { throw NiteraError.notSigned }

				step = .package
				let work = Paths.temporary("Install")
				workDirectory = work
				let bundle = app.signedBundle
				let ipa = work.appendingPathComponent("app.ipa")
				try await Task.detached(priority: .userInitiated) {
					try Packager.makeIPA(from: bundle, to: ipa)
				}.value
				guard !isStopped else { return }
				serve(ipa, version: app.version, signed: signed)
			} catch {
				fail(error.localizedDescription)
			}
		}
	}

	func stop() {
		isStopped = true
		server?.stop()
		server = nil
		if let workDirectory {
			try? FileManager.default.removeItem(at: workDirectory)
			self.workDirectory = nil
		}
		endBackgroundTask()
	}

	private func serve(_ ipa: URL, version: String, signed: LibraryApp.SignedInfo) {
		let server = InstallServer(ipaURL: ipa)
		server.onProgress = { sent, total in
			Task { @MainActor in
				guard self.step.rawValue <= Step.send.rawValue else { return }
				self.step = .send
				self.sentFraction = Double(sent) / Double(max(total, 1))
				self.showSafari = false
			}
		}
		server.onComplete = {
			Task { @MainActor in
				guard self.step.rawValue <= Step.send.rawValue else { return } // a repeat download
				self.sentFraction = 1
				self.step = .install
				AppLog.shared.append("Sent \(signed.name) to iOS")
				self.followInstall(of: signed.bundleID, name: signed.name)
			}
		}
		self.server = server

		server.start { result in
			Task { @MainActor in
				switch result {
				case .success(let port):
					self.publish(port: port, server: server, version: version, signed: signed)
				case .failure(let error):
					self.fail(error.localizedDescription)
				}
			}
		}
	}

	private func publish(port: UInt16, server: InstallServer, version: String, signed: LibraryApp.SignedInfo) {
		// iOS fetches the IPA from this same device: loopback needs no Wi-Fi and no local network permission.
		let payload = "http://127.0.0.1:\(port)/app.ipa"
		let manifest = "https://api.palera.in/genPlist?bundleid=\(Self.encode(signed.bundleID))"
			+ "&name=\(Self.encode(signed.name))&version=\(Self.encode(version))&fetchurl=\(Self.encode(payload))"
		let itms = "itms-services://?action=download-manifest&url=\(Self.encode(manifest))"
		server.setInstallPage(itmsURL: itms)
		AppLog.shared.append("Serving \(signed.name) at \(payload)")

		// iOS only lets an app start itms-services installs with entitlements we
		// lack, so a Safari view opens our page and its script does it instead.
		pageURL = URL(string: "http://127.0.0.1:\(port)/install")
		step = .confirm
		showSafari = pageURL != nil
	}

	/// Watches the progress iOS draws on the Home Screen icon, then waits for
	/// the app itself to show up.
	private func followInstall(of bundleID: String, name: String) {
		Task {
			var seen = false
			var misses = 0
			// 4 checks a second. Done once the progress has been gone for 2 s
			// (it can blink out between steps), or never showed up in 20 s.
			for _ in 0..<1200 {
				guard !isStopped else { return }
				// The lookup is a synchronous call into iOS; keep it off the main thread.
				let raw = await Task.detached { Workspace.installProgress(for: bundleID)?.fractionCompleted }.value
				if let raw, raw > 0, raw < 1 {
					seen = true
					misses = 0
					// iOS counts the download too; its own install runs from about 0.6 to 0.9.
					installFraction = max(installFraction, min(max((raw - 0.6) / 0.3, 0), 1))
				} else {
					misses += 1
					if misses >= (seen ? 8 : 80) { break }
				}
				try? await Task.sleep(nanoseconds: 250_000_000)
			}
			// The progress also goes away when iOS gives up, so wait for the app
			// itself; slower devices take a while to register it.
			var installed = Workspace.isInstalled(bundleID)
			for _ in 0..<60 where installed == false {
				try? await Task.sleep(nanoseconds: 500_000_000)
				guard !isStopped else { return }
				installed = Workspace.isInstalled(bundleID)
			}
			guard !isStopped else { return }
			// No red error from here: when iOS refuses an app it says so itself.
			installFraction = 1
			isConfirmed = installed == true
			isFinished = true
			AppLog.shared.append(isConfirmed ? "Installed \(name)" : "Sent \(name) to iOS; it didn't confirm the install")
			haptic(.success)
		}
	}

	private func fail(_ message: String) {
		guard !isStopped else { return }
		failure = message
		showSafari = false
		AppLog.shared.append("Install failed: \(message)")
		haptic(.error)
	}

	/// Strict percent-encoding: every value travels inside another URL.
	private static func encode(_ value: String) -> String {
		value.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? value
	}

	/// Keeps the server alive for a while if the user leaves the app mid-transfer.
	private func beginBackgroundTask() {
		guard backgroundTask == .invalid else { return }
		backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "Install") { [weak self] in
			Task { @MainActor in self?.endBackgroundTask() }
		}
	}

	private func endBackgroundTask() {
		guard backgroundTask != .invalid else { return }
		UIApplication.shared.endBackgroundTask(backgroundTask)
		backgroundTask = .invalid
	}
}
