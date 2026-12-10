import Foundation

/// Mirrors everything written to stdout into AppLog while `body` runs. zsign
/// reports progress and errors with raw write(2) calls on stdout, which an app
/// never sees otherwise. stdout is process-wide, so callers must not overlap
/// (signing is serialized by `Signer`).
enum StdoutCapture {
	static func run<T>(prefix: String, _ body: () throws -> T) rethrows -> T {
		let pipe = Pipe()
		fflush(stdout)
		let saved = dup(STDOUT_FILENO)
		dup2(pipe.fileHandleForWriting.fileDescriptor, STDOUT_FILENO)

		let reader = pipe.fileHandleForReading
		let finished = DispatchSemaphore(value: 0)
		Thread.detachNewThread {
			var buffer = Data()
			while true {
				let chunk = reader.availableData // empty only at EOF
				if chunk.isEmpty { break }
				buffer.append(chunk)
				while let newline = buffer.firstIndex(of: 0x0A) {
					StdoutCapture.emit(buffer[buffer.startIndex..<newline], prefix: prefix)
					buffer.removeSubrange(buffer.startIndex...newline)
				}
			}
			if !buffer.isEmpty { StdoutCapture.emit(buffer, prefix: prefix) }
			finished.signal()
		}

		defer {
			fflush(stdout)
			dup2(saved, STDOUT_FILENO)
			close(saved)
			// Last write end closed: the reader sees EOF and drains.
			try? pipe.fileHandleForWriting.close()
			finished.wait()
		}
		return try body()
	}

	private static func emit(_ data: Data, prefix: String) {
		let raw = String(decoding: data, as: UTF8.self)
		// zsign colors its output with ANSI escapes.
		let line = raw
			.replacingOccurrences(of: "\u{1B}\\[[0-9;]*m", with: "", options: .regularExpression)
			.trimmingCharacters(in: .whitespacesAndNewlines)
		if !line.isEmpty {
			AppLog.shared.append("\(prefix) \(line)")
		}
	}
}
