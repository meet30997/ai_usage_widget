import Foundation

/// Reads newline-delimited logs in fixed-size chunks. Session logs can exceed
/// 100 MB each, so they must never be loaded whole. Each chunk gets its own
/// autorelease pool so objects decoded from its lines are freed as we go.
enum JSONLReader {
    static let defaultChunkSize = 1 << 20
    private static let newline = UInt8(ascii: "\n")

    /// Calls `body` with each complete, non-empty line from `offset` onwards
    /// and returns the number of bytes consumed. An unterminated last line is
    /// not delivered or counted, so it can be picked up later.
    static func forEachLine(
        in handle: FileHandle,
        from offset: UInt64 = 0,
        chunkSize: Int = defaultChunkSize,
        _ body: (Data) -> Void
    ) throws -> UInt64 {
        try handle.seek(toOffset: offset)
        var consumed: UInt64 = 0
        var partial = Data()
        var reachedEnd = false

        while !reachedEnd {
            autoreleasepool {
                // A read error ends the pass; the rest is retried next time.
                guard let chunk = try? handle.read(upToCount: chunkSize), !chunk.isEmpty else {
                    reachedEnd = true
                    return
                }
                guard let lastNewline = chunk.lastIndex(of: newline) else {
                    partial.append(chunk)
                    return
                }
                partial.append(chunk[chunk.startIndex...lastNewline])
                consumed += UInt64(partial.count)
                for line in partial.split(separator: newline) { body(line) }
                partial = Data(chunk[chunk.index(after: lastNewline)...])
            }
        }
        return consumed
    }

    /// Calls `body` with each non-empty line, last line first, until it
    /// returns false. Only the part of the file actually needed is read.
    static func forEachLineReversed(
        in handle: FileHandle,
        chunkSize: Int = defaultChunkSize,
        _ body: (Data) -> Bool
    ) throws {
        var position = try handle.seekToEnd()
        // Start of a line whose beginning lies in an earlier chunk.
        var partial = Data()
        var keepGoing = true

        while keepGoing && position > 0 {
            try autoreleasepool {
                let count = Int(min(UInt64(chunkSize), position))
                position -= UInt64(count)
                try handle.seek(toOffset: position)
                guard let chunk = try handle.read(upToCount: count), chunk.count == count else {
                    keepGoing = false  // truncated while reading
                    return
                }
                guard let firstNewline = chunk.firstIndex(of: newline) else {
                    partial = chunk + partial
                    return
                }
                let complete = chunk[chunk.index(after: firstNewline)...] + partial
                partial = Data(chunk[..<firstNewline])
                for line in complete.split(separator: newline).reversed() {
                    guard body(line) else {
                        keepGoing = false
                        return
                    }
                }
            }
        }
        if keepGoing && !partial.isEmpty { autoreleasepool { _ = body(partial) } }
    }

    /// Cheap byte search used to skip lines before decoding them as JSON.
    static func line(_ line: Data, contains needle: StaticString) -> Bool {
        line.withUnsafeBytes { bytes in
            guard let base = bytes.baseAddress else { return false }
            return memmem(base, bytes.count, needle.utf8Start, needle.utf8CodeUnitCount) != nil
        }
    }
}
