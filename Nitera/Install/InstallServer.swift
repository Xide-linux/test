import Foundation
import Network

/// Minimal HTTP/1.1 server for one install: `/app.ipa` streams the package
/// (with Range support, which appstored may use to resume) and `/install` is
/// the page that bounces Safari into itms-services.
final class InstallServer {
	private let ipaURL: URL
	private let queue = DispatchQueue(label: "cc.nitera.install-server")
	private var listener: NWListener?
	private var connections: [ObjectIdentifier: NWConnection] = [:]
	private var installPage = Data()
	private var didReportReady = false

	/// Bytes of the IPA delivered so far, and its size. Called on the server queue.
	var onProgress: (@Sendable (Int64, Int64) -> Void)?
	/// The whole IPA went out. Called on the server queue.
	var onComplete: (@Sendable () -> Void)?

	init(ipaURL: URL) {
		self.ipaURL = ipaURL
	}

	/// Starts listening on a free port; `ready` gets the port (or the error) once.
	func start(ready: @escaping @Sendable (Result<UInt16, Error>) -> Void) {
		do {
			let listener = try NWListener(using: .tcp, on: .any)
			listener.stateUpdateHandler = { [weak self, weak listener] state in
				guard let self, !self.didReportReady else { return }
				switch state {
				case .ready:
					self.didReportReady = true
					ready(.success(listener?.port?.rawValue ?? 0))
				case .failed(let error):
					self.didReportReady = true
					ready(.failure(error))
				default:
					break
				}
			}
			listener.newConnectionHandler = { [weak self] connection in
				self?.accept(connection)
			}
			self.listener = listener
			listener.start(queue: queue)
		} catch {
			ready(.failure(error))
		}
	}

	func setInstallPage(itmsURL: String) {
		let html = """
		<!DOCTYPE html>
		<html><head><meta name="viewport" content="width=device-width, initial-scale=1">
		<title>Nitera</title></head>
		<body style="font-family:-apple-system,sans-serif;text-align:center;padding-top:35vh;color:#8B5CF0">
		<a href="\(itmsURL)" style="font-size:20px;color:#8B5CF0">Tap to install</a>
		<script>window.location.href = "\(itmsURL)";</script>
		</body></html>
		"""
		queue.async { self.installPage = Data(html.utf8) }
	}

	func stop() {
		queue.async {
			self.listener?.cancel()
			self.listener = nil
			self.connections.values.forEach { $0.cancel() }
			self.connections.removeAll()
		}
	}

	// MARK: - Connections

	private func accept(_ connection: NWConnection) {
		let key = ObjectIdentifier(connection)
		connections[key] = connection
		connection.stateUpdateHandler = { [weak self] state in
			switch state {
			case .failed, .cancelled:
				self?.connections[key] = nil
			default:
				break
			}
		}
		connection.start(queue: queue)
		receiveRequest(on: connection, buffer: Data())
	}

	private func receiveRequest(on connection: NWConnection, buffer: Data) {
		connection.receive(minimumIncompleteLength: 1, maximumLength: 16 * 1024) { [weak self] data, _, isComplete, error in
			guard let self else { return connection.cancel() }
			var buffer = buffer
			if let data { buffer.append(data) }
			if let end = buffer.range(of: Data("\r\n\r\n".utf8)) {
				self.respond(to: String(decoding: buffer[buffer.startIndex..<end.lowerBound], as: UTF8.self), on: connection)
			} else if isComplete || error != nil || buffer.count > 64 * 1024 {
				connection.cancel()
			} else {
				self.receiveRequest(on: connection, buffer: buffer)
			}
		}
	}

	private func respond(to head: String, on connection: NWConnection) {
		let lines = head.components(separatedBy: "\r\n")
		let requestLine = (lines.first ?? "").split(separator: " ")
		guard requestLine.count >= 2 else { return connection.cancel() }
		let method = String(requestLine[0])
		let path = String(requestLine[1]).components(separatedBy: "?")[0]
		var headers: [String: String] = [:]
		for line in lines.dropFirst() {
			guard let colon = line.firstIndex(of: ":") else { continue }
			let name = line[line.startIndex..<colon].lowercased()
			headers[name] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
		}
		let headOnly = method == "HEAD"
		AppLog.shared.append("[server] \(method) \(path)\(headers["range"].map { " (\($0))" } ?? "")")

		switch path {
		case "/app.ipa":
			sendIPA(on: connection, range: headers["range"], headOnly: headOnly)
		case "/install":
			send(installPage, type: "text/html; charset=utf-8", on: connection, headOnly: headOnly)
		default:
			send(Data("Not found".utf8), status: "404 Not Found", type: "text/plain", on: connection, headOnly: headOnly)
		}
	}

	// MARK: - Responses

	private func send(_ body: Data, status: String = "200 OK", type: String, on connection: NWConnection, headOnly: Bool) {
		var response = Data(header(status: status, type: type, length: Int64(body.count)).utf8)
		if !headOnly { response.append(body) }
		connection.send(content: response, completion: .contentProcessed { _ in
			self.finish(connection)
		})
	}

	private func sendIPA(on connection: NWConnection, range: String?, headOnly: Bool) {
		guard
			let handle = try? FileHandle(forReadingFrom: ipaURL),
			let size = (try? FileManager.default.attributesOfItem(atPath: ipaURL.path)[.size] as? NSNumber)?.int64Value
		else {
			return send(Data(), status: "500 Internal Server Error", type: "text/plain", on: connection, headOnly: headOnly)
		}

		var first: Int64 = 0
		var last = size - 1
		var status = "200 OK"
		var extra = ""
		if let range, let bounds = Self.parseRange(range, size: size) {
			(first, last) = bounds
			status = "206 Partial Content"
			extra = "Content-Range: bytes \(first)-\(last)/\(size)\r\n"
		}

		let head = header(status: status, type: "application/octet-stream", length: last - first + 1, extra: extra)
		connection.send(content: Data(head.utf8), completion: .contentProcessed { _ in })
		guard !headOnly else {
			try? handle.close()
			return finish(connection)
		}
		do {
			try handle.seek(toOffset: UInt64(first))
		} catch {
			try? handle.close()
			return connection.cancel()
		}
		sendChunk(from: handle, position: first, last: last, size: size, on: connection)
	}

	private func sendChunk(from handle: FileHandle, position: Int64, last: Int64, size: Int64, on connection: NWConnection) {
		guard position <= last else {
			try? handle.close()
			if last == size - 1 { onComplete?() }
			return finish(connection)
		}
		let count = Int(min(last - position + 1, 512 * 1024))
		guard let chunk = try? handle.read(upToCount: count), !chunk.isEmpty else {
			try? handle.close()
			return connection.cancel()
		}
		connection.send(content: chunk, completion: .contentProcessed { [weak self] error in
			guard let self, error == nil else {
				try? handle.close()
				return connection.cancel()
			}
			let next = position + Int64(chunk.count)
			self.onProgress?(next, size)
			self.sendChunk(from: handle, position: next, last: last, size: size, on: connection)
		})
	}

	private func finish(_ connection: NWConnection) {
		connection.send(content: nil, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { _ in
			connection.cancel()
		})
	}

	private func header(status: String, type: String, length: Int64, extra: String = "") -> String {
		"HTTP/1.1 \(status)\r\nContent-Type: \(type)\r\nContent-Length: \(length)\r\nAccept-Ranges: bytes\r\n\(extra)Connection: close\r\n\r\n"
	}

	/// Single `bytes=a-b`, `bytes=a-` or `bytes=-n` range, clamped to the file.
	static func parseRange(_ value: String, size: Int64) -> (Int64, Int64)? {
		guard size > 0, value.hasPrefix("bytes="), !value.contains(",") else { return nil }
		let spec = value.dropFirst("bytes=".count).split(separator: "-", omittingEmptySubsequences: false)
		guard spec.count == 2 else { return nil }
		let start = Int64(spec[0].trimmingCharacters(in: .whitespaces))
		let end = Int64(spec[1].trimmingCharacters(in: .whitespaces))
		switch (start, end) {
		case let (start?, end?) where start <= end && start < size:
			return (start, min(end, size - 1))
		case let (start?, nil) where start < size:
			return (start, size - 1)
		case let (nil, suffix?) where suffix > 0:
			return (max(size - suffix, 0), size - 1)
		default:
			return nil
		}
	}
}

/// The device's Wi-Fi IPv4 address, which appstored can reach; nil off Wi-Fi.
enum LocalNetwork {
	static func wifiAddress() -> String? {
		var interfaces: UnsafeMutablePointer<ifaddrs>?
		guard getifaddrs(&interfaces) == 0, let first = interfaces else { return nil }
		defer { freeifaddrs(interfaces) }

		var pointer: UnsafeMutablePointer<ifaddrs>? = first
		while let current = pointer {
			let interface = current.pointee
			if let address = interface.ifa_addr,
			   address.pointee.sa_family == UInt8(AF_INET),
			   String(cString: interface.ifa_name) == "en0" {
				var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
				if getnameinfo(address, socklen_t(address.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 {
					return String(cString: host)
				}
			}
			pointer = interface.ifa_next
		}
		return nil
	}
}
