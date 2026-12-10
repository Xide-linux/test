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

	@Published private(set) var certificateName: String?
	@Published private(set) var step: Step = .sign
	/// Share of the IPA iOS has fetched so far, during `.send`.
	@Published private(set) var sentFraction: Double = 0
	@Published private(set) var installStatus: InstallObservation.Status = .observing(nil)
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
				certificateName = certificate.name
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
				let before = await Task.detached { Workspace.registration(of: signed.bundleID) }.value
				guard !isStopped else { return }
				serve(ipa, version: app.version, signed: signed, before: before)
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

	private func serve(_ ipa: URL, version: String, signed: LibraryApp.SignedInfo, before: AppRegistration) {
		let server = InstallServer(ipaURL: ipa)
		server.onProgress = { sent, total in
			Task { @MainActor in
				guard !self.isStopped, self.step.rawValue <= Step.send.rawValue else { return }
				self.step = .send
				self.sentFraction = Double(sent) / Double(max(total, 1))
				self.showSafari = false
			}
		}
		server.onComplete = {
			Task { @MainActor in
				guard !self.isStopped, self.step.rawValue <= Step.send.rawValue else { return } // a repeat download
				self.showSafari = false
				self.sentFraction = 1
				self.step = .install
				AppLog.shared.append("Sent \(signed.name) to iOS")
				self.followInstall(of: signed.bundleID, name: signed.name, before: before)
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

	/// Keep looking while the sheet is open so a late registration can still be shown.
	private func followInstall(of bundleID: String, name: String, before: AppRegistration) {
		Task {
			let start = ProcessInfo.processInfo.systemUptime
			var observation = InstallObservation(before: before, now: start)
			while !isStopped {
				let (fraction, registration) = await Task.detached {
					(Workspace.installProgress(for: bundleID)?.fractionCompleted, Workspace.registration(of: bundleID))
				}.value
				guard !isStopped else { return }
				let now = ProcessInfo.processInfo.systemUptime
				let status = observation.status(registration: registration, fraction: fraction, now: now)
				if status != installStatus {
					installStatus = status
					if status == .installed {
						AppLog.shared.append("Installed \(name)")
						haptic(.success)
						return
					}
					if status == .sent {
						let raw = fraction.map { String($0) } ?? "unavailable"
						AppLog.shared.append("Awaiting registration of \(bundleID) after \(Int(now - start))s (before \(before.logLabel), now \(registration.logLabel), progress \(raw))")
					}
				}
				try? await Task.sleep(nanoseconds: status == .sent ? 2_000_000_000 : 500_000_000)
			}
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
