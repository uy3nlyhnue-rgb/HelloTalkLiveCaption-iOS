import ReplayKit
import CoreMedia
import AVFoundation
import Darwin

/// Captures internal iOS app audio (YouTube, HelloTalk Voice Room VoIP) via ReplayKit
/// while keeping Bluetooth earbuds (Soundcore R50i NC) in full A2DP Stereo output.
/// Handles Float32, Int16 (LE & BE), and Int32 PCM formats across all sample rates (8k..48k),
/// resamples to 16kHz Mono Int16 PCM, and streams over localhost UDP 127.0.0.1:49210.
final class SampleHandler: RPBroadcastSampleHandler {

    private let udpPort: UInt16 = 49210
    private var sockFd: Int32 = -1
    private var destAddr = sockaddr_in()
    private var resamplePhase: Double = 0.0

    // Telemetry state (throttled Darwin notifications so user sees exact failure reason)
    private var didSignalActiveAudio = false
    private var didSignalUdpOk = false
    private var silentBufferStreak = 0
    private var lastEpermNotifyTime: CFAbsoluteTime = 0
    private var lastSilentNotifyTime: CFAbsoluteTime = 0

    override func broadcastStarted(withSetupInfo setupInfo: [String: NSObject]?) {
        didSignalActiveAudio = false
        didSignalUdpOk = false
        silentBufferStreak = 0
        openUdpSocket()
        postDarwinNotification("com.hellotalk.livecaption.broadcast.started")
    }

    override func broadcastPaused() {}
    override func broadcastResumed() {}

    override func broadcastFinished() {
        postDarwinNotification("com.hellotalk.livecaption.broadcast.stopped")
        closeUdpSocket()
    }

    override func processSampleBuffer(_ sampleBuffer: CMSampleBuffer, with sampleBufferType: RPSampleBufferType) {
        guard sampleBufferType == .audioApp else { return }
        guard let formatDesc = CMSampleBufferGetFormatDescription(sampleBuffer),
              let asbdPtr = CMAudioFormatDescriptionGetStreamBasicDescription(formatDesc) else { return }

        let asbd = asbdPtr.pointee
        let sampleRate = asbd.mSampleRate > 0 ? asbd.mSampleRate : 44100.0
        let channels = max(1, Int(asbd.mChannelsPerFrame))
        let isFloat = (asbd.mFormatFlags & kAudioFormatFlagIsFloat) != 0
        let isNonInterleaved = (asbd.mFormatFlags & kAudioFormatFlagIsNonInterleaved) != 0
        let isBigEndian = (asbd.mFormatFlags & kAudioFormatFlagIsBigEndian) != 0
        let bits = Int(asbd.mBitsPerChannel)

        var blockBuffer: CMBlockBuffer?
        let listSize = MemoryLayout<AudioBufferList>.size + max(0, channels - 1) * MemoryLayout<AudioBuffer>.size
        let rawListPtr = UnsafeMutableRawPointer.allocate(byteCount: listSize, alignment: MemoryLayout<AudioBufferList>.alignment)
        defer { rawListPtr.deallocate() }
        let ablPtr = rawListPtr.assumingMemoryBound(to: AudioBufferList.self)

        let status = CMSampleBufferGetAudioBufferListWithRetainedBlockBuffer(
            sampleBuffer,
            bufferListSizeNeededOut: nil,
            bufferListOut: ablPtr,
            bufferListSize: listSize,
            blockBufferAllocator: kCFAllocatorDefault,
            blockBufferMemoryAllocator: kCFAllocatorDefault,
            flags: kCMSampleBufferFlag_AudioBufferList_Assure16ByteAlignment,
            blockBufferOut: &blockBuffer
        )
        guard status == noErr else { return }

        let buffers = UnsafeMutableAudioBufferListPointer(ablPtr)
        guard let firstBuf = buffers.first, let rawData = firstBuf.mData, firstBuf.mDataByteSize > 0 else { return }

        let bytesPerSample = max(1, bits / 8)
        let frameCount: Int = isNonInterleaved
            ? Int(firstBuf.mDataByteSize) / bytesPerSample
            : Int(firstBuf.mDataByteSize) / (bytesPerSample * channels)
        guard frameCount > 0 else { return }

        let step = sampleRate / 16000.0
        var outSamples: [Int16] = []
        outSamples.reserveCapacity(Int(Double(frameCount) / step) + 4)

        var pos = resamplePhase
        while pos < Double(frameCount) {
            let idx = Int(pos)
            var monoFloat: Float = 0

            if isFloat && bits == 32 {
                if isNonInterleaved {
                    for ch in 0..<buffers.count {
                        if let ptr = buffers[ch].mData?.assumingMemoryBound(to: Float.self) {
                            monoFloat += ptr[idx]
                        }
                    }
                    monoFloat /= Float(max(1, buffers.count))
                } else {
                    let ptr = rawData.assumingMemoryBound(to: Float.self)
                    for ch in 0..<channels {
                        monoFloat += ptr[idx * channels + ch]
                    }
                    monoFloat /= Float(channels)
                }
                let scaled = max(-32767.0, min(32767.0, monoFloat * 32767.0))
                outSamples.append(Int16(scaled))
            } else if !isFloat && bits == 32 {
                var sum: Int64 = 0
                if isNonInterleaved {
                    for ch in 0..<buffers.count {
                        if let ptr = buffers[ch].mData?.assumingMemoryBound(to: Int32.self) {
                            let s = isBigEndian ? Int32(bigEndian: ptr[idx]) : ptr[idx]
                            sum += Int64(s >> 16)
                        }
                    }
                    outSamples.append(Int16(max(-32767, min(32767, sum / Int64(max(1, buffers.count))))))
                } else {
                    let ptr = rawData.assumingMemoryBound(to: Int32.self)
                    for ch in 0..<channels {
                        let raw = ptr[idx * channels + ch]
                        let s = isBigEndian ? Int32(bigEndian: raw) : raw
                        sum += Int64(s >> 16)
                    }
                    outSamples.append(Int16(max(-32767, min(32767, sum / Int64(channels)))))
                }
            } else if !isFloat && bits == 16 {
                var sum: Int32 = 0
                if isNonInterleaved {
                    for ch in 0..<buffers.count {
                        if let ptr = buffers[ch].mData?.assumingMemoryBound(to: Int16.self) {
                            let val = isBigEndian ? Int16(bigEndian: ptr[idx]) : ptr[idx]
                            sum += Int32(val)
                        }
                    }
                    outSamples.append(Int16(sum / Int32(max(1, buffers.count))))
                } else {
                    let ptr = rawData.assumingMemoryBound(to: Int16.self)
                    for ch in 0..<channels {
                        let s = ptr[idx * channels + ch]
                        let val = isBigEndian ? Int16(bigEndian: s) : s
                        sum += Int32(val)
                    }
                    outSamples.append(Int16(sum / Int32(channels)))
                }
            }
            pos += step
        }
        resamplePhase = pos - Double(frameCount)

        if !outSamples.isEmpty {
            let peak = outSamples.reduce(Int32(0)) { max($0, abs(Int32($1))) }
            if peak > 6 {
                silentBufferStreak = 0
                if !didSignalActiveAudio {
                    didSignalActiveAudio = true
                    postDarwinNotification("com.hellotalk.livecaption.broadcast.audio.active")
                }
            } else {
                silentBufferStreak += 1
                let now = CFAbsoluteTimeGetCurrent()
                if silentBufferStreak >= 120 && (now - lastSilentNotifyTime) > 6.0 {
                    lastSilentNotifyTime = now
                    postDarwinNotification("com.hellotalk.livecaption.broadcast.audio.silent")
                }
            }
            sendUdpPcm(samples: outSamples)
        }
    }

    private func openUdpSocket() {
        sockFd = Darwin.socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        guard sockFd >= 0 else { return }

        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = udpPort.bigEndian
        addr.sin_addr.s_addr = inet_addr("127.0.0.1")
        destAddr = addr
    }

    private func sendUdpPcm(samples: [Int16]) {
        guard sockFd >= 0 else { return }
        let maxChunk = 1024
        var offset = 0
        while offset < samples.count {
            let count = min(maxChunk, samples.count - offset)
            samples.withUnsafeBufferPointer { bufPtr in
                guard let base = bufPtr.baseAddress else { return }
                let slicePtr = base.advanced(by: offset)
                let byteLen = count * MemoryLayout<Int16>.size
                withUnsafePointer(to: &destAddr) { addrPtr in
                    addrPtr.withMemoryRebound(to: sockaddr.self, capacity: 1) { saPtr in
                        let sent = Darwin.sendto(sockFd, slicePtr, byteLen, 0, saPtr, socklen_t(MemoryLayout<sockaddr_in>.size))
                        if sent > 0 {
                            if !self.didSignalUdpOk {
                                self.didSignalUdpOk = true
                                self.postDarwinNotification("com.hellotalk.livecaption.broadcast.udp.ok")
                            }
                        } else {
                            let err = errno
                            let now = CFAbsoluteTimeGetCurrent()
                            if (err == EPERM || err == EACCES) && (now - self.lastEpermNotifyTime) > 3.0 {
                                self.lastEpermNotifyTime = now
                                self.postDarwinNotification("com.hellotalk.livecaption.broadcast.udp.eperm")
                            }
                        }
                    }
                }
            }
            offset += count
        }
    }

    private func closeUdpSocket() {
        if sockFd >= 0 {
            Darwin.close(sockFd)
            sockFd = -1
        }
    }

    private func postDarwinNotification(_ name: String) {
        let center = CFNotificationCenterGetDarwinNotifyCenter()
        CFNotificationCenterPostNotification(center, CFNotificationName(name as CFString), nil, nil, true)
    }
}
