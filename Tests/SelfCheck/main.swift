// Self-check for Nitera's hand-written parsers and install server. Runs on the
// macOS CI runner (see build.yml); compiled together with the app files it
// tests, which only need Foundation and Network.
import Foundation

/// Stand-in for the app's error type, which lives next to SwiftUI code.
enum NiteraError: Error { case invalidProfile }

var failures = 0
func check(_ condition: Bool, _ message: String, line: Int = #line) {
	if !condition {
		print("FAIL (line \(line)): \(message)")
		failures += 1
	}
}

let scratch = FileManager.default.temporaryDirectory.appendingPathComponent("nitera-selfcheck-\(UUID().uuidString)")
try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)

// MARK: - HTTP ranges

check(InstallServer.parseRange("bytes=0-99", size: 1000)! == (0, 99), "plain range")
check(InstallServer.parseRange("bytes=900-", size: 1000)! == (900, 999), "open-ended range")
check(InstallServer.parseRange("bytes=-100", size: 1000)! == (900, 999), "suffix range")
check(InstallServer.parseRange("bytes=0-5000", size: 1000)! == (0, 999), "end clamped to file")
check(InstallServer.parseRange("bytes=1000-", size: 1000) == nil, "start past the end")
check(InstallServer.parseRange("bytes=5-2", size: 1000) == nil, "reversed range")
check(InstallServer.parseRange("bytes=0-1,5-9", size: 1000) == nil, "multiple ranges")
check(InstallServer.parseRange("items=0-1", size: 1000) == nil, "wrong unit")

// MARK: - Install server round trip

let payload = Data((0..<300_000).map { UInt8(truncatingIfNeeded: $0 &* 31) })
let ipa = scratch.appendingPathComponent("app.ipa")
try payload.write(to: ipa)

let server = InstallServer(ipaURL: ipa)
final class Box<T>: @unchecked Sendable { var value: T; init(_ value: T) { self.value = value } }
let port = Box<UInt16>(0)
let ready = DispatchSemaphore(value: 0)
server.start { result in
	if case .success(let value) = result { port.value = value }
	ready.signal()
}
_ = ready.wait(timeout: .now() + 10)
check(port.value != 0, "server listening")
server.setInstallPage(itmsURL: "itms-services://?action=download-manifest&url=x")

func fetch(_ path: String, range: String? = nil) -> (Int, Data) {
	var request = URLRequest(url: URL(string: "http://127.0.0.1:\(port.value)\(path)")!)
	if let range { request.setValue(range, forHTTPHeaderField: "Range") }
	let done = DispatchSemaphore(value: 0)
	let result = Box<(Int, Data)>((0, Data()))
	URLSession.shared.dataTask(with: request) { data, response, _ in
		result.value = ((response as? HTTPURLResponse)?.statusCode ?? 0, data ?? Data())
		done.signal()
	}.resume()
	_ = done.wait(timeout: .now() + 20)
	return result.value
}

if port.value != 0 {
	let full = fetch("/app.ipa")
	check(full.0 == 200 && full.1 == payload, "full download (status \(full.0), \(full.1.count) bytes)")
	let part = fetch("/app.ipa", range: "bytes=1000-1999")
	check(part.0 == 206 && part.1 == payload.subdata(in: 1000..<2000), "range download (status \(part.0), \(part.1.count) bytes)")
	let page = fetch("/install")
	check(page.0 == 200 && String(decoding: page.1, as: UTF8.self).contains("itms-services://"), "install page")
	check(fetch("/nope").0 == 404, "unknown path")
}
server.stop()

// MARK: - Mach-O encryption

func le32(_ value: UInt32) -> Data { withUnsafeBytes(of: value.littleEndian) { Data($0) } }
func be32(_ value: UInt32) -> Data { withUnsafeBytes(of: value.bigEndian) { Data($0) } }

func thinMachO(cryptID: UInt32) -> Data {
	var commands = Data()
	commands += le32(0x19) + le32(16) + Data(count: 8)                   // LC_SEGMENT_64 stand-in
	commands += le32(0x2C) + le32(24) + le32(0x4000) + le32(0x1000) + le32(cryptID) + le32(0)
	var header = le32(0xFEEDFACF) + le32(0x0100000C) + le32(0) + le32(2) // magic, arm64, subtype, MH_EXECUTE
	header += le32(2) + le32(UInt32(commands.count)) + le32(0) + le32(0) // ncmds, sizeofcmds, flags, reserved
	return header + commands
}

func fat(_ slice: Data) -> Data {
	var data = be32(0xCAFEBABE) + be32(1)
	data += be32(0x0100000C) + be32(0) + be32(4096) + be32(UInt32(slice.count)) + be32(12)
	data += Data(count: 4096 - data.count)
	return data + slice
}

func scan(_ data: Data, _ name: String) -> Bool {
	let url = scratch.appendingPathComponent(name)
	try? data.write(to: url)
	return MachOScanner.isEncrypted(url)
}

check(scan(thinMachO(cryptID: 1), "thin-encrypted"), "thin encrypted binary")
check(!scan(thinMachO(cryptID: 0), "thin-plain"), "thin decrypted binary")
check(scan(fat(thinMachO(cryptID: 1)), "fat-encrypted"), "fat encrypted binary")
check(!scan(fat(thinMachO(cryptID: 0)), "fat-plain"), "fat decrypted binary")
check(!scan(Data("not a binary".utf8), "text"), "non Mach-O file")
check(!MachOScanner.isEncrypted(URL(fileURLWithPath: "/bin/ls")), "system binary")

// MARK: - Provisioning profiles

func profile(_ appID: String) -> URL {
	let plist: [String: Any] = [
		"Name": "Test Profile",
		"TeamName": "Test Team",
		"TeamIdentifier": ["ABCDE12345"],
		"ExpirationDate": Date(timeIntervalSinceNow: 86_400 * 30),
		"Entitlements": ["application-identifier": appID],
	]
	let xml = try! PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
	// CMS envelope stand-in: binary noise around the embedded plist.
	let url = scratch.appendingPathComponent("\(UUID().uuidString).mobileprovision")
	try! (Data([0x30, 0x82, 0x2F, 0x00, 0xFF]) + xml + Data([0xA0, 0x82, 0x0D])).write(to: url)
	return url
}

if let explicit = try? ProvisioningProfile(contentsOf: profile("ABCDE12345.com.example.app")) {
	check(explicit.name == "Test Profile" && explicit.teamID == "ABCDE12345", "profile fields")
	check(explicit.explicitBundleID == "com.example.app", "explicit bundle id")
} else {
	check(false, "explicit profile parses")
}
if let wildcard = try? ProvisioningProfile(contentsOf: profile("ABCDE12345.*")) {
	check(wildcard.isWildcard && wildcard.explicitBundleID == nil, "wildcard profile")
} else {
	check(false, "wildcard profile parses")
}
let junk = scratch.appendingPathComponent("junk.mobileprovision")
try Data("nope".utf8).write(to: junk)
check((try? ProvisioningProfile(contentsOf: junk)) == nil, "junk profile rejected")

try? FileManager.default.removeItem(at: scratch)
if failures > 0 {
	print("\(failures) self-check(s) failed")
	exit(1)
}
print("self-check passed")
