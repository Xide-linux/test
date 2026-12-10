import Foundation

/// Just enough Mach-O parsing to spot FairPlay-encrypted executables, which
/// sign fine but crash on launch.
enum MachOScanner {
	private static let magic32: UInt32 = 0xFEEDFACE
	private static let magic64: UInt32 = 0xFEEDFACF
	/// FAT_MAGIC / FAT_MAGIC_64 as they read on a little-endian CPU.
	private static let fat: UInt32 = 0xBEBAFECA
	private static let fat64: UInt32 = 0xBFBAFECA
	private static let encryptionInfo: UInt32 = 0x21
	private static let encryptionInfo64: UInt32 = 0x2C

	static func isEncrypted(_ url: URL) -> Bool {
		guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
		defer { try? handle.close() }
		guard let head = try? handle.read(upToCount: 8), head.count == 8 else { return false }

		switch head.uint32LE(at: 0) {
		case magic32, magic64:
			return sliceIsEncrypted(handle, at: 0)
		case fat, fat64:
			let is64 = head.uint32LE(at: 0) == fat64
			let count = Int(head.uint32BE(at: 4))
			let entrySize = is64 ? 32 : 20
			guard count > 0, count < 32,
			      let table = try? handle.read(upToCount: count * entrySize),
			      table.count == count * entrySize else { return false }
			for index in 0..<count {
				let base = index * entrySize
				let offset = is64 ? table.uint64BE(at: base + 8) : UInt64(table.uint32BE(at: base + 8))
				if sliceIsEncrypted(handle, at: offset) { return true }
			}
			return false
		default:
			return false
		}
	}

	private static func sliceIsEncrypted(_ handle: FileHandle, at offset: UInt64) -> Bool {
		guard (try? handle.seek(toOffset: offset)) != nil,
		      let header = try? handle.read(upToCount: 32), header.count == 32 else { return false }
		let magic = header.uint32LE(at: 0)
		guard magic == magic32 || magic == magic64 else { return false }
		let commandCount = Int(header.uint32LE(at: 16))
		let commandsSize = Int(header.uint32LE(at: 20))
		let headerSize: UInt64 = magic == magic64 ? 32 : 28
		guard commandsSize > 0, commandsSize < 16 * 1024 * 1024,
		      (try? handle.seek(toOffset: offset + headerSize)) != nil,
		      let commands = try? handle.read(upToCount: commandsSize),
		      commands.count == commandsSize else { return false }

		var cursor = 0
		for _ in 0..<commandCount {
			guard cursor + 8 <= commands.count else { break }
			let command = commands.uint32LE(at: cursor)
			let size = Int(commands.uint32LE(at: cursor + 4))
			// encryption_info_command: cmd, cmdsize, cryptoff, cryptsize, cryptid
			if command == encryptionInfo || command == encryptionInfo64,
			   cursor + 20 <= commands.count,
			   commands.uint32LE(at: cursor + 16) != 0 {
				return true
			}
			guard size >= 8 else { break }
			cursor += size
		}
		return false
	}
}

private extension Data {
	func uint32LE(at offset: Int) -> UInt32 {
		var value: UInt32 = 0
		for index in (0..<4).reversed() {
			value = (value << 8) | UInt32(self[startIndex + offset + index])
		}
		return value
	}

	func uint32BE(at offset: Int) -> UInt32 {
		var value: UInt32 = 0
		for index in 0..<4 {
			value = (value << 8) | UInt32(self[startIndex + offset + index])
		}
		return value
	}

	func uint64BE(at offset: Int) -> UInt64 {
		var value: UInt64 = 0
		for index in 0..<8 {
			value = (value << 8) | UInt64(self[startIndex + offset + index])
		}
		return value
	}
}
