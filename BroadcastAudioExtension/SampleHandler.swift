import ReplayKit
import CoreMedia
import AVFoundation
import Network
import Darwin

/// Captures internal iOS app audio (HelloTalk Voice Room VoIP) via ReplayKit
/// with minimal RAM (<10MB) and zero mic stealing so HelloTalk VoIP stays stable.
/// Multi-transport pipeline (in priority order):
///   1. App Group binary ring buffer (`AudioRingBridge` - works natively on AltStore/SideStore/Paid Dev)
///   2. Local Network TCP (`NWConnection` 127.0.0.1:49211)
///   3. Localhost UDP fallback (`127.0.0.1:49210`)
final class SampleHandler: RPBroadcastSampleHandler {

    private let udpPort: UInt16 = 49210
    private let tcpPort: UInt16 = 49211
    private var sockFd: Int32 = -1
    private var destAddr = sockaddr_in()
    private var resamplePhase: Double = 0.0

    // Reusable pre-allocated buffers to keep ReplayKit Extension RAM well below the 50MB Jetsam cap
    private var outSamples: [Int16] = {
        var arr: [Int16] = []
        arr.reserveCapacity(4096)
        return arr
    }()
    private let maxChannels = 8
    private lazy var ablStorageSize = MemoryLayout<AudioBufferList>.size + max(0, maxChannels - 1) * MemoryLayout<AudioBuffer>.size
    private lazy var ablStoragePtr = UnsafeMutableRawPointer.allocate(byteCount: ablStorageSize, alignment: MemoryLayout<AudioBufferList>.alignment)

    // Transports
    private var ringBridge: AudioRingBridge?
    private var tcpConnection: NWConnection?
    private let tcpQueue = DispatchQueue(label: "ht.broadcast.tcp")
    private var isTcpReady = false
    private var isBroadcastAlive = false
    private var tcpRetryCount = 0

    // Throttled telemetry state
    private var didSignalActiveAudio = false
    private var signalledTransport: String?
    private var silentBufferStreak = 0
    private var lastEpermNotifyTime: CFAbsoluteTime = 0
    private var lastSilentNotifyTime: CFAbsoluteTime = 0

    deinit {
        ablStoragePtr.deallocate()
    }

    override func broadcastStarted(withSetupInfo setupInfo: [String: NSObject]?) {
        didSignalActiveAudio = false
        signalledTransport = nil
        silentBufferStreak = 0
        resamplePhase = 0.0
        isBroadcastAlive = true
        tcpRetryCount = 0

        ringBridge = AudioRingBridge.openIfAvailable(resetHeader: true)
        if ringBridge != nil {
            signalTransportOnce("com.hellotalk.livecaption.broadcast.ipc.appgroup")
        } else {
            openTcpConnection()
            openUdpSocket()
        }
        postDarwinNotification("com.hellotalk.livecaption.broadcast.started")
    }

    override func broadcastPaused() {}
    override func broadcastResumed() {}

    override func broadcastFinished() {
        isBroadcastAlive = false
        postDarwinNotification("com.hellotalk.livecaption.broadcast.stopped")
        ringBridge?.close()
        ringBridge = nil
        closeTcpConnection()
        closeUdpSocket()
    }

    override func processSampleBuffer(_ sampleBuffer: CMSampleBuffer, with sampleBufferType: RPSampleBufferType) {
        // Ignore .video and .audioMic completely so HelloTalk keeps full VoIP mic/network control.
        guard sampleBufferType == .audioApp else { return }
        guard let formatDesc = CMSampleBufferGetFormatDescription(sampleBuffer),
              let asbdPtr = CMAudioFormatDescriptionGetStreamBasicDescription(formatDesc) else { return }

        let asbd = asbdPtr.pointee
        let sampleRate = asbd.mSampleRate > 0 ? asbd.mSampleRate : 44100.0
        let channels = max(1, min(maxChannels, Int(asbd.mChannelsPerFrame)))
        let isFloat = (asbd.mFormatFlags & kAudioFormatFlagIsFloat) != 0
        let isNonInterleaved = (asbd.mFormatFlags & kAudioFormatFlagIsNonInterleaved) != 0
        let isBigEndian = (asbd.mFormatFlags & kAudioFormatFlagIsBigEndian) != 0
        let bits = Int(asbd.mBitsPerChannel)

        var blockBuffer: CMBlockBuffer?
        let listSize = MemoryLayout<AudioBufferList>.size + max(0, channels - 1) * MemoryLayout<AudioBuffer>.size
        let ablPtr = ablStoragePtr.assumingMemoryBound(to: AudioBufferList.self)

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
        outSamples.removeAll(keepingCapacity: true)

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
            var peak: Int32 = 0
            for s in outSamples {
                let a = abs(Int32(s))
                if a > peak { peak = a }
            }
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

            if let ring = ringBridge {
                let wrote = outSamples.withUnsafeBufferPointer { ptr -> Bool in
                    guard let base = ptr.baseAddress else { return false }
                    return ring.writeSamples(base, count: ptr.count)
                }
                if wrote {
                    signalTransportOnce("com.hellotalk.livecaption.broadcast.ipc.appgroup")
                    return
                }
            }

            if isTcpReady, let tcp = tcpConnection {
                let data = outSamples.withUnsafeBufferPointer { Data(buffer: $0) }
                tcp.send(content: data, completion: .contentProcessed { _ in })
                signalTransportOnce("com.hellotalk.livecaption.broadcast.ipc.tcp")
            } else {
                sendUdpPcm(samples: outSamples)
            }
        }
    }

    private func openTcpConnection() {
        closeTcpConnection()
        guard isBroadcastAlive else { return }
        let params = NWParameters.tcp
        if let tcpOpts = params.defaultProtocolStack.transportProtocol as? NWProtocolTCP.Options {
            tcpOpts.noDelay = true
        }
        let endpoint = NWEndpoint.hostPort(host: .ipv4(IPv4Address("127.0.0.1")!), port: NWEndpoint.Port(rawValue: tcpPort)!)
        let conn = NWConnection(to: endpoint, using: params)
        conn.stateUpdateHandler = { [weak self] state in
            guard let self = self else { return }
            switch state {
            case .ready:
                self.isTcpReady = true
                self.tcpRetryCount = 0
                self.signalTransportOnce("com.hellotalk.livecaption.broadcast.ipc.tcp")
            case .failed, .waiting:
                self.isTcpReady = false
                if self.isBroadcastAlive && self.tcpRetryCount < 15 {
                    self.tcpRetryCount += 1
                    self.tcpQueue.asyncAfter(deadline: .now() + 1.0) { [weak self] in
                        guard let self = self, self.isBroadcastAlive, !self.isTcpReady else { return }
                        self.openTcpConnection()
                    }
                }
            case .cancelled:
                self.isTcpReady = false
            default:
                break
            }
        }
        conn.start(queue: tcpQueue)
        tcpConnection = conn
    }

    private func closeTcpConnection() {
        isTcpReady = false
        tcpConnection?.cancel()
        tcpConnection = nil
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
                            self.signalTransportOnce("com.hellotalk.livecaption.broadcast.udp.ok")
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

    private func signalTransportOnce(_ name: String) {
        if signalledTransport != name {
            signalledTransport = name
            postDarwinNotification(name)
        }
    }

    private func postDarwinNotification(_ name: String) {
        let center = CFNotificationCenterGetDarwinNotifyCenter()
        CFNotificationCenterPostNotification(center, CFNotificationName(name as CFString), nil, nil, true)
    }
}
