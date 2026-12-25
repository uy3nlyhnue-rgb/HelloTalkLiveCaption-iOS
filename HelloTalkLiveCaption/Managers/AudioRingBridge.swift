import Foundation
import Darwin

/// Lock-free / header-indexed shared binary ring buffer inside App Group container
/// for 16kHz Mono Int16 PCM streaming when App Groups are available (AltStore/SideStore/Paid Dev).
/// Fails gracefully (returns nil / false) on Free Sideloadly builds so SampleHandler/SpeechManager
/// automatically falls back to Local Network TCP/UDP without crashing.
final class AudioRingBridge {
    static let appGroupIdentifier = "group.com.hellotalk.livecaption"
    private static let fileName = "ht_pcm_ring.bin"
    /// Separate ring carrying the user's own microphone (.audioMic) for live self pronunciation check.
    static let micFileName = "ht_mic_ring.bin"
    private static let headerBytes = 16
    private static let ringCapacitySamples = 16000 * 4 // 4 seconds @ 16kHz (~128 KB)
    private static let totalFileBytes = headerBytes + ringCapacitySamples * MemoryLayout<Int16>.size

    private var fd: Int32 = -1
    private var readCursor: UInt64 = 0

    static func openIfAvailable(resetHeader: Bool, named name: String = fileName) -> AudioRingBridge? {
        guard let container = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroupIdentifier) else {
            return nil
        }
        let cacheDir = container.appendingPathComponent("Library/Caches", isDirectory: true)
        try? FileManager.default.createDirectory(at: cacheDir, withIntermediateDirectories: true)
        return openFile(at: cacheDir.appendingPathComponent(name), resetHeader: resetHeader)
    }

    static func openFile(at fileURL: URL, resetHeader: Bool) -> AudioRingBridge? {
        let fd = Darwin.open(fileURL.path, O_RDWR | O_CREAT, 0o660)
        guard fd >= 0 else { return nil }

        if Darwin.ftruncate(fd, off_t(totalFileBytes)) != 0 {
            Darwin.close(fd)
            return nil
        }

        let bridge = AudioRingBridge()
        bridge.fd = fd
        if resetHeader {
            var zeroHeader: (UInt64, UInt64) = (0, 0)
            _ = withUnsafeBytes(of: &zeroHeader) { ptr in
                Darwin.pwrite(fd, ptr.baseAddress, headerBytes, 0)
            }
        } else {
            bridge.readCursor = bridge.readWriteIndex()
        }
        return bridge
    }

    deinit {
        close()
    }

    func close() {
        if fd >= 0 {
            Darwin.close(fd)
            fd = -1
        }
    }

    func writeSamples(_ samples: UnsafePointer<Int16>, count: Int) -> Bool {
        guard fd >= 0, count > 0 else { return false }
        var writeIdx = readWriteIndex()
        var remaining = count
        var srcOffset = 0

        while remaining > 0 {
            let slot = Int(writeIdx % UInt64(Self.ringCapacitySamples))
            let chunk = min(remaining, Self.ringCapacitySamples - slot)
            let fileOffset = off_t(Self.headerBytes + slot * MemoryLayout<Int16>.size)
            let byteCount = chunk * MemoryLayout<Int16>.size

            let written = Darwin.pwrite(fd, samples.advanced(by: srcOffset), byteCount, fileOffset)
            if written != byteCount {
                return false
            }
            writeIdx &+= UInt64(chunk)
            srcOffset += chunk
            remaining -= chunk
        }

        var seq = readSequence() &+ 1
        var header: (UInt64, UInt64) = (writeIdx, seq)
        let ok = withUnsafeBytes(of: &header) { ptr in
            Darwin.pwrite(fd, ptr.baseAddress, Self.headerBytes, 0) == Self.headerBytes
        }
        return ok
    }

    func readAvailableSamples(into buffer: inout [Int16]) -> Int {
        guard fd >= 0 else { return 0 }
        let writeIdx = readWriteIndex()
        if writeIdx < readCursor {
            // Writer restarted (new broadcast reset the header) -> follow it instead of stalling.
            readCursor = writeIdx
        }
        guard writeIdx > readCursor else { return 0 }

        var available = Int(writeIdx - readCursor)
        if available > Self.ringCapacitySamples {
            let keepRecent = min(Self.ringCapacitySamples, 3200) // ~200ms recent audio
            readCursor = writeIdx - UInt64(keepRecent)
            available = keepRecent
        }
        let toRead = min(available, 4096)
        if buffer.count < toRead {
            buffer = [Int16](repeating: 0, count: toRead)
        }

        var remaining = toRead
        var dstOffset = 0
        while remaining > 0 {
            let slot = Int(readCursor % UInt64(Self.ringCapacitySamples))
            let chunk = min(remaining, Self.ringCapacitySamples - slot)
            let fileOffset = off_t(Self.headerBytes + slot * MemoryLayout<Int16>.size)
            let byteCount = chunk * MemoryLayout<Int16>.size

            let n = buffer.withUnsafeMutableBufferPointer { dstPtr -> Int in
                guard let base = dstPtr.baseAddress else { return -1 }
                return Darwin.pread(fd, base.advanced(by: dstOffset), byteCount, fileOffset)
            }
            guard n == byteCount else { break }
            readCursor &+= UInt64(chunk)
            dstOffset += chunk
            remaining -= chunk
        }
        return dstOffset
    }

    private func readWriteIndex() -> UInt64 {
        var val: UInt64 = 0
        _ = withUnsafeMutableBytes(of: &val) { ptr in
            Darwin.pread(fd, ptr.baseAddress, 8, 0)
        }
        return val
    }

    private func readSequence() -> UInt64 {
        var val: UInt64 = 0
        _ = withUnsafeMutableBytes(of: &val) { ptr in
            Darwin.pread(fd, ptr.baseAddress, 8, 8)
        }
        return val
    }
}
