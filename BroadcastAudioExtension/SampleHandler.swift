import ReplayKit
import CoreMedia
import AVFoundation
import Network
import Darwin

/// Captures internal iOS app audio via ReplayKit with minimal RAM (<10MB)
/// and zero mic stealing so HelloTalk VoIP stays stable.
/// Uses Apple AVAudioFormat + CMSampleBufferCopyPCMDataIntoAudioBufferList + AVAudioConverter
/// to convert any iOS ReplayKit PCM format reliably to 16kHz Mono Int16 PCM.
final class SampleHandler: RPBroadcastSampleHandler {

    private let udpPort: UInt16 = 49210
    private let tcpPort: UInt16 = 49211
    private var sockFd: Int32 = -1
    private var destAddr = sockaddr_in()

    // Transports
    private var ringBridge: AudioRingBridge?
    private var tcpConnection: NWConnection?
    private let tcpQueue = DispatchQueue(label: "ht.broadcast.tcp")
    private var isTcpReady = false
    private var isBroadcastAlive = false
    private var tcpRetryCount = 0

    // Safe AVAudioConverter pipeline -> 16kHz Mono Int16 PCM
    private let targetFormat = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16000, channels: 1, interleaved: true)!
    private var cachedSourceFormat: AVAudioFormat?
    private var cachedConverter: AVAudioConverter?
    private var outSamples: [Int16] = {
        var arr: [Int16] = []
        arr.reserveCapacity(4096)
        return arr
    }()

    // Throttled telemetry state
    private var broadcastStartTime: CFAbsoluteTime = 0
    private var videoFramesSeen = 0
    private var audioAppBuffersSeen = 0
    private var didSignalAudioAppSeen = false
    private var didSignalNoAudioApp = false
    private var didSignalFormatErr = false
    private var didSignalActiveAudio = false
    private var signalledTransport: String?
    private var silentBufferStreak = 0
    private var lastEpermNotifyTime: CFAbsoluteTime = 0
    private var lastSilentNotifyTime: CFAbsoluteTime = 0

    // User's own microphone (.audioMic) -> separate channel for live self pronunciation check & EN->VI translation.
    // Read-only: we only consume buffers ReplayKit already delivers when the user turns Micro ON,
    // never open/configure the mic ourselves, so HelloTalk/Yeetalk VoIP keeps full control.
    private let micUdpPort: UInt16 = 49212
    private let micTcpPort: UInt16 = 49213
    private var micSockFd: Int32 = -1
    private var micDestAddr = sockaddr_in()
    private var micRing: AudioRingBridge?
    private var micTcpConnection: NWConnection?
    private var isMicTcpReady = false
    private var micTcpRetryCount = 0
    private var lastMicEpermNotifyTime: CFAbsoluteTime = 0
    private var signalledMicTransport: String?
    private let micConverter = Int16Mono16kConverter()
    private var didSignalMicSeen = false
    private var didSignalMicFormatErr = false
    override func broadcastStarted(withSetupInfo setupInfo: [String: NSObject]?) {
        broadcastStartTime = CFAbsoluteTimeGetCurrent()
        videoFramesSeen = 0
        audioAppBuffersSeen = 0
        didSignalAudioAppSeen = false
        didSignalNoAudioApp = false
        didSignalFormatErr = false
        didSignalActiveAudio = false
        signalledTransport = nil
        silentBufferStreak = 0
        cachedSourceFormat = nil
        cachedConverter = nil
        isBroadcastAlive = true
        tcpRetryCount = 0
        didSignalMicSeen = false
        didSignalMicFormatErr = false
        micTcpRetryCount = 0
        signalledMicTransport = nil
        micConverter.reset()
        micRing = AudioRingBridge.openIfAvailable(resetHeader: true, named: AudioRingBridge.micFileName)
        if micRing == nil {
            openMicTcpConnection()
            openMicUdpSocket()
        } else {
            signalMicTransportOnce("com.hellotalk.livecaption.broadcast.mic.ipc.appgroup")
        }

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
        cachedConverter = nil
        cachedSourceFormat = nil
        postDarwinNotification("com.hellotalk.livecaption.broadcast.stopped")
        ringBridge?.close()
        ringBridge = nil
        micRing?.close()
        micRing = nil
        closeMicTcpConnection()
        if micSockFd >= 0 {
            Darwin.close(micSockFd)
            micSockFd = -1
        }
        closeTcpConnection()
        closeUdpSocket()
    }

    override func processSampleBuffer(_ sampleBuffer: CMSampleBuffer, with sampleBufferType: RPSampleBufferType) {
        if sampleBufferType == .video {
            videoFramesSeen += 1
            if audioAppBuffersSeen == 0 && !didSignalNoAudioApp {
                let elapsed = CFAbsoluteTimeGetCurrent() - broadcastStartTime
                if elapsed >= 3.0 && videoFramesSeen >= 5 {
                    didSignalNoAudioApp = true
                    postDarwinNotification("com.hellotalk.livecaption.broadcast.noaudioapp")
                }
            }
            return
        }

        if sampleBufferType == .audioMic {
            forwardMicBuffer(sampleBuffer)
            return
        }
        guard sampleBufferType == .audioApp else { return }
        audioAppBuffersSeen += 1
        if !didSignalAudioAppSeen {
            didSignalAudioAppSeen = true
            postDarwinNotification("com.hellotalk.livecaption.broadcast.audioapp.seen")
        }

        guard extractInt16Mono16k(from: sampleBuffer) else {
            if !didSignalFormatErr {
                didSignalFormatErr = true
                postDarwinNotification("com.hellotalk.livecaption.broadcast.formaterr")
            }
            return
        }

        guard !outSamples.isEmpty else { return }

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
            tcp.send(content: data, completion: .contentProcessed { [weak self] error in
                if error != nil {
                    self?.tcpQueue.async {
                        self?.isTcpReady = false
                        self?.openTcpConnection()
                    }
                }
            })
            signalTransportOnce("com.hellotalk.livecaption.broadcast.ipc.tcp")
        } else {
            sendUdpPcm(samples: outSamples)
        }
    }

    private func extractInt16Mono16k(from sampleBuffer: CMSampleBuffer) -> Bool {
        guard let formatDesc = CMSampleBufferGetFormatDescription(sampleBuffer) else {
            return false
        }
        let srcFormat = AVAudioFormat(cmAudioFormatDescription: formatDesc)
        guard srcFormat.sampleRate > 0 && srcFormat.channelCount > 0 else {
            return false
        }
        let frameCount = AVAudioFrameCount(CMSampleBufferGetNumSamples(sampleBuffer))
        guard frameCount > 0,
              let srcBuffer = AVAudioPCMBuffer(pcmFormat: srcFormat, frameCapacity: frameCount) else {
            return false
        }
        srcBuffer.frameLength = frameCount

        let copyStatus = CMSampleBufferCopyPCMDataIntoAudioBufferList(
            sampleBuffer,
            at: 0,
            frameCount: Int32(frameCount),
            into: srcBuffer.mutableAudioBufferList
        )
        guard copyStatus == noErr else { return false }

        if srcFormat.sampleRate == 16000,
           srcFormat.commonFormat == .pcmFormatInt16,
           srcFormat.channelCount == 1,
           let ptr = srcBuffer.int16ChannelData?[0] {
            outSamples.removeAll(keepingCapacity: true)
            let count = Int(srcBuffer.frameLength)
            for i in 0..<count {
                outSamples.append(ptr[i])
            }
            return true
        }

        if cachedSourceFormat != srcFormat || cachedConverter == nil {
            cachedSourceFormat = srcFormat
            cachedConverter = AVAudioConverter(from: srcFormat, to: targetFormat)
        }
        guard let converter = cachedConverter else { return false }

        let ratio = 16000.0 / max(8000.0, srcFormat.sampleRate)
        let outCap = AVAudioFrameCount(Double(frameCount) * ratio + 32)
        guard let dstBuffer = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: outCap) else {
            return false
        }

        var consumed = false
        var convError: NSError?
        converter.convert(to: dstBuffer, error: &convError) { _, outStatus in
            if consumed {
                outStatus.pointee = .noDataNow
                return nil
            }
            consumed = true
            outStatus.pointee = .haveData
            return srcBuffer
        }

        guard convError == nil, dstBuffer.frameLength > 0,
              let int16Ptr = dstBuffer.int16ChannelData?[0] else {
            return false
        }

        outSamples.removeAll(keepingCapacity: true)
        let count = Int(dstBuffer.frameLength)
        for i in 0..<count {
            outSamples.append(int16Ptr[i])
        }
        return true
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

    private func forwardMicBuffer(_ sampleBuffer: CMSampleBuffer) {
        guard isBroadcastAlive else { return }
        if !didSignalMicSeen {
            didSignalMicSeen = true
            postDarwinNotification("com.hellotalk.livecaption.broadcast.mic.seen")
        }
        guard let samples = micConverter.convert(sampleBuffer), !samples.isEmpty else {
            if !didSignalMicFormatErr {
                didSignalMicFormatErr = true
                postDarwinNotification("com.hellotalk.livecaption.broadcast.mic.formaterr")
            }
            return
        }
        if let ring = micRing {
            let wrote = samples.withUnsafeBufferPointer { ptr -> Bool in
                guard let base = ptr.baseAddress else { return false }
                return ring.writeSamples(base, count: ptr.count)
            }
            if wrote {
                signalMicTransportOnce("com.hellotalk.livecaption.broadcast.mic.ipc.appgroup")
                return
            }
        }
        if isMicTcpReady, let tcp = micTcpConnection {
            let data = samples.withUnsafeBufferPointer { Data(buffer: $0) }
            tcp.send(content: data, completion: .contentProcessed { [weak self] error in
                if error != nil {
                    self?.tcpQueue.async {
                        self?.isMicTcpReady = false
                        self?.openMicTcpConnection()
                    }
                }
            })
            signalMicTransportOnce("com.hellotalk.livecaption.broadcast.mic.ipc.tcp")
            return
        }
        guard micSockFd >= 0 else { return }
        var offset = 0
        while offset < samples.count {
            let count = min(1024, samples.count - offset)
            samples.withUnsafeBufferPointer { bufPtr in
                guard let base = bufPtr.baseAddress else { return }
                withUnsafePointer(to: &micDestAddr) { addrPtr in
                    addrPtr.withMemoryRebound(to: sockaddr.self, capacity: 1) { saPtr in
                        let sent = Darwin.sendto(micSockFd, base.advanced(by: offset), count * MemoryLayout<Int16>.size, 0, saPtr, socklen_t(MemoryLayout<sockaddr_in>.size))
                        if sent > 0 {
                            self.signalMicTransportOnce("com.hellotalk.livecaption.broadcast.mic.udp.ok")
                        } else {
                            let err = errno
                            let now = CFAbsoluteTimeGetCurrent()
                            if (err == EPERM || err == EACCES) && (now - self.lastMicEpermNotifyTime) > 3.0 {
                                self.lastMicEpermNotifyTime = now
                                self.postDarwinNotification("com.hellotalk.livecaption.broadcast.mic.udp.eperm")
                            }
                        }
                    }
                }
            }
            offset += count
        }
    }

    private func openMicTcpConnection() {
        closeMicTcpConnection()
        guard isBroadcastAlive else { return }
        let params = NWParameters.tcp
        if let tcpOpts = params.defaultProtocolStack.transportProtocol as? NWProtocolTCP.Options {
            tcpOpts.noDelay = true
        }
        let endpoint = NWEndpoint.hostPort(host: .ipv4(IPv4Address("127.0.0.1")!), port: NWEndpoint.Port(rawValue: micTcpPort)!)
        let conn = NWConnection(to: endpoint, using: params)
        conn.stateUpdateHandler = { [weak self] state in
            guard let self = self else { return }
            switch state {
            case .ready:
                self.isMicTcpReady = true
                self.micTcpRetryCount = 0
                self.signalMicTransportOnce("com.hellotalk.livecaption.broadcast.mic.ipc.tcp")
            case .failed, .waiting:
                self.isMicTcpReady = false
                if self.isBroadcastAlive {
                    self.micTcpRetryCount += 1
                    let delay: TimeInterval = self.micTcpRetryCount < 10 ? 1.0 : 2.5
                    self.tcpQueue.asyncAfter(deadline: .now() + delay) { [weak self] in
                        guard let self = self, self.isBroadcastAlive, !self.isMicTcpReady else { return }
                        self.openMicTcpConnection()
                    }
                }
            case .cancelled:
                self.isMicTcpReady = false
            default:
                break
            }
        }
        conn.start(queue: tcpQueue)
        micTcpConnection = conn
    }

    private func closeMicTcpConnection() {
        isMicTcpReady = false
        micTcpConnection?.cancel()
        micTcpConnection = nil
    }

    private func signalMicTransportOnce(_ name: String) {
        if signalledMicTransport != name {
            signalledMicTransport = name
            postDarwinNotification(name)
        }
    }

    private func openMicUdpSocket() {
        micSockFd = Darwin.socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        guard micSockFd >= 0 else { return }
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = micUdpPort.bigEndian
        addr.sin_addr.s_addr = inet_addr("127.0.0.1")
        micDestAddr = addr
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

/// Converts any ReplayKit PCM CMSampleBuffer to 16kHz mono little-endian Int16
/// (used for the .audioMic channel). Handles both Big-Endian and Little-Endian
/// ReplayKit buffers explicitly so iOS .audioMic never turns into static/noise.
final class Int16Mono16kConverter {
    private let targetRate: Double = 16000.0
    private let targetFormat = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16000, channels: 1, interleaved: true)!
    private var cachedSourceFormat: AVAudioFormat?
    private var cachedConverter: AVAudioConverter?
    private var lastSrcRate: Double = 0
    private var resampleAccum: [Float] = []
    private var resamplePos: Double = 0

    func reset() {
        cachedSourceFormat = nil
        cachedConverter = nil
        lastSrcRate = 0
        resampleAccum.removeAll(keepingCapacity: true)
        resamplePos = 0
    }

    func convert(_ sampleBuffer: CMSampleBuffer) -> [Int16]? {
        guard let formatDesc = CMSampleBufferGetFormatDescription(sampleBuffer) else { return nil }
        if let asbdPtr = CMAudioFormatDescriptionGetStreamBasicDescription(formatDesc) {
            let asbd = asbdPtr.pointee
            if asbd.mFormatID == kAudioFormatLinearPCM,
               asbd.mSampleRate > 0,
               asbd.mChannelsPerFrame > 0,
               let direct = decodeLinearPCM(sampleBuffer: sampleBuffer, asbd: asbd) {
                return direct
            }
        }
        return convertWithAVAudioConverter(sampleBuffer: sampleBuffer, formatDesc: formatDesc)
    }

    private func decodeLinearPCM(sampleBuffer: CMSampleBuffer, asbd: AudioStreamBasicDescription) -> [Int16]? {
        let frameCount = CMSampleBufferGetNumSamples(sampleBuffer)
        guard frameCount > 0,
              let blockBuf = CMSampleBufferGetDataBuffer(sampleBuffer) else { return nil }
        let totalBytes = CMBlockBufferGetDataLength(blockBuf)
        guard totalBytes > 0 else { return nil }

        var raw = Data(count: totalBytes)
        let copyStatus = raw.withUnsafeMutableBytes { ptr -> OSStatus in
            guard let base = ptr.baseAddress else { return -1 }
            return CMBlockBufferCopyDataBytes(blockBuf, atOffset: 0, dataLength: totalBytes, destination: base)
        }
        guard copyStatus == kCMBlockBufferNoErr else { return nil }

        let channels = Int(asbd.mChannelsPerFrame)
        let bits = Int(asbd.mBitsPerChannel)
        let flags = asbd.mFormatFlags
        let isFloat = (flags & kAudioFormatFlagIsFloat) != 0
        let isSigned = (flags & kAudioFormatFlagIsSignedInteger) != 0
        let isBigEndian = (flags & kAudioFormatFlagIsBigEndian) != 0
        let isNonInterleaved = (flags & kAudioFormatFlagIsNonInterleaved) != 0

        var mono = [Float](repeating: 0, count: frameCount)
        let ok = raw.withUnsafeBytes { bytes -> Bool in
            guard let base = bytes.baseAddress else { return false }
            if !isFloat && isSigned && bits == 16 {
                let totalSamples = totalBytes / 2
                guard totalSamples >= frameCount * channels else { return false }
                let readSample: (Int) -> Float = { idx in
                    let rawU16 = base.loadUnaligned(fromByteOffset: idx * 2, as: UInt16.self)
                    let hostU16 = isBigEndian ? UInt16(bigEndian: rawU16) : UInt16(littleEndian: rawU16)
                    let s = Int16(bitPattern: hostU16)
                    return Float(s) / 32768.0
                }
                for f in 0..<frameCount {
                    var sum: Float = 0
                    for c in 0..<channels {
                        let idx = isNonInterleaved ? (c * frameCount + f) : (f * channels + c)
                        sum += readSample(idx)
                    }
                    mono[f] = sum / Float(channels)
                }
                return true
            } else if isFloat && bits == 32 {
                let totalSamples = totalBytes / 4
                guard totalSamples >= frameCount * channels else { return false }
                let readSample: (Int) -> Float = { idx in
                    let rawU32 = base.loadUnaligned(fromByteOffset: idx * 4, as: UInt32.self)
                    let hostU32 = isBigEndian ? UInt32(bigEndian: rawU32) : UInt32(littleEndian: rawU32)
                    return Float(bitPattern: hostU32)
                }
                for f in 0..<frameCount {
                    var sum: Float = 0
                    for c in 0..<channels {
                        let idx = isNonInterleaved ? (c * frameCount + f) : (f * channels + c)
                        sum += readSample(idx)
                    }
                    mono[f] = sum / Float(channels)
                }
                return true
            } else if !isFloat && isSigned && bits == 32 {
                let totalSamples = totalBytes / 4
                guard totalSamples >= frameCount * channels else { return false }
                let readSample: (Int) -> Float = { idx in
                    let rawU32 = base.loadUnaligned(fromByteOffset: idx * 4, as: UInt32.self)
                    let hostU32 = isBigEndian ? UInt32(bigEndian: rawU32) : UInt32(littleEndian: rawU32)
                    let s = Int32(bitPattern: hostU32)
                    return Float(s) / 2147483648.0
                }
                for f in 0..<frameCount {
                    var sum: Float = 0
                    for c in 0..<channels {
                        let idx = isNonInterleaved ? (c * frameCount + f) : (f * channels + c)
                        sum += readSample(idx)
                    }
                    mono[f] = sum / Float(channels)
                }
                return true
            }
            return false
        }
        guard ok else { return nil }

        let srcRate = asbd.mSampleRate
        if abs(srcRate - targetRate) < 1.0 {
            return mono.map { Self.floatToInt16($0) }
        }
        // Continuous anti-aliased box-average decimation across chunk boundaries
        // so 44.1kHz/48kHz ReplayKit .audioMic produces clean 16kHz speech with no aliasing or clicks.
        if abs(srcRate - lastSrcRate) > 1.0 {
            lastSrcRate = srcRate
            resampleAccum.removeAll(keepingCapacity: true)
            resamplePos = 0
        }
        resampleAccum.append(contentsOf: mono)
        let ratio = srcRate / targetRate
        var out: [Int16] = []
        out.reserveCapacity(Int(Double(resampleAccum.count) / ratio) + 1)
        let total = resampleAccum.count
        while resamplePos + ratio <= Double(total) {
            let startIdx = Int(resamplePos)
            let endPos = resamplePos + ratio
            let endIdx = min(total, Int(ceil(endPos)))
            var sum: Float = 0
            var weightSum: Float = 0
            for i in startIdx..<endIdx {
                let s = Double(i)
                let e = s + 1.0
                let w = Float(min(e, endPos) - max(s, resamplePos))
                if w > 0 {
                    sum += resampleAccum[i] * w
                    weightSum += w
                }
            }
            let val = weightSum > 0 ? (sum / weightSum) : 0
            out.append(Self.floatToInt16(val))
            resamplePos += ratio
        }
        let consumed = Int(floor(resamplePos))
        if consumed > 0 {
            resampleAccum.removeFirst(min(consumed, resampleAccum.count))
            resamplePos -= Double(consumed)
        }
        return out.isEmpty ? nil : out
    }

    private static func floatToInt16(_ v: Float) -> Int16 {
        let clamped = max(-1.0, min(0.99996948, v))
        return Int16(clamped * 32767.0)
    }

    private func convertWithAVAudioConverter(sampleBuffer: CMSampleBuffer, formatDesc: CMFormatDescription) -> [Int16]? {
        let srcFormat = AVAudioFormat(cmAudioFormatDescription: formatDesc)
        guard srcFormat.sampleRate > 0, srcFormat.channelCount > 0 else { return nil }
        let frameCount = AVAudioFrameCount(CMSampleBufferGetNumSamples(sampleBuffer))
        guard frameCount > 0,
              let srcBuffer = AVAudioPCMBuffer(pcmFormat: srcFormat, frameCapacity: frameCount) else { return nil }
        srcBuffer.frameLength = frameCount
        let status = CMSampleBufferCopyPCMDataIntoAudioBufferList(
            sampleBuffer, at: 0, frameCount: Int32(frameCount), into: srcBuffer.mutableAudioBufferList
        )
        guard status == noErr else { return nil }

        if cachedSourceFormat != srcFormat || cachedConverter == nil {
            cachedSourceFormat = srcFormat
            cachedConverter = AVAudioConverter(from: srcFormat, to: targetFormat)
        }
        guard let converter = cachedConverter else { return nil }
        let ratio = targetRate / max(8000.0, srcFormat.sampleRate)
        let outCap = AVAudioFrameCount(Double(frameCount) * ratio + 32)
        guard let dst = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: outCap) else { return nil }
        var consumed = false
        var convError: NSError?
        converter.convert(to: dst, error: &convError) { _, outStatus in
            if consumed {
                outStatus.pointee = .noDataNow
                return nil
            }
            consumed = true
            outStatus.pointee = .haveData
            return srcBuffer
        }
        if convError != nil {
            reset()
            return nil
        }
        guard dst.frameLength > 0, let ptr = dst.int16ChannelData?[0] else { return nil }
        return Array(UnsafeBufferPointer(start: ptr, count: Int(dst.frameLength)))
    }
}
