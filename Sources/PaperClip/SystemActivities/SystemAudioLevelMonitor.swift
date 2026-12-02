import AudioToolbox
import Combine
import CoreAudio
import Foundation
import OSLog

@MainActor
final class SystemAudioLevelMonitor: ObservableObject {
    enum Status: Equatable, Sendable {
        case disabled
        case starting
        case active
        case permissionDenied
        case unavailable
    }

    static let restingLevels = [Double](repeating: 0, count: 5)

    @Published private(set) var levels = restingLevels
    @Published private(set) var status: Status = .disabled

    private var generation = 0
    private var stopCapture: (@Sendable () -> Void)?

    func setEnabled(_ enabled: Bool) {
        guard enabled != (status != .disabled) else { return }
        generation += 1

        guard enabled else {
            stopCapture?()
            stopCapture = nil
            levels = Self.restingLevels
            status = .disabled
            return
        }

        guard #available(macOS 14.2, *),
              Bundle.main.object(forInfoDictionaryKey: "NSAudioCaptureUsageDescription") != nil else {
            status = .unavailable
            return
        }

        let generation = generation
        let capture = SystemAudioTap()
        stopCapture = { capture.stop() }
        status = .starting
        capture.start(onStatus: { [weak self] status in
            DispatchQueue.main.async {
                guard let self, self.generation == generation else { return }
                self.status = status
                if status != .active { self.stopCapture = nil }
            }
        }, onLevels: { [weak self] levels in
            DispatchQueue.main.async {
                guard let self, self.generation == generation, self.levels != levels else { return }
                self.levels = levels
            }
        })
    }

    deinit { stopCapture?() }
}

@available(macOS 14.2, *)
private final class SystemAudioTap: @unchecked Sendable {
    // Serialize HAL setup and teardown across sessions without blocking the UI or the audio callback.
    private static let controlQueue = DispatchQueue(label: "dev.paperclip.system-audio.control", qos: .userInitiated)
    private static let logger = Logger(subsystem: "dev.paperclip", category: "SystemAudioLevels")

    private var tap: AudioObjectID = kAudioObjectUnknown
    private var device: AudioObjectID = kAudioObjectUnknown
    private var ioProc: AudioDeviceIOProcID?
    private var started = false

    func start(
        onStatus: @escaping @Sendable (SystemAudioLevelMonitor.Status) -> Void,
        onLevels: @escaping @Sendable ([Double]) -> Void
    ) {
        Self.controlQueue.async {
            do {
                try self.open(onLevels: onLevels)
                onStatus(.active)
            } catch {
                self.close()
                Self.logger.error("System audio level monitor could not start: \(String(describing: error), privacy: .public)")
                onStatus((error as? CaptureError)?.status ?? .unavailable)
            }
        }
    }

    func stop() {
        Self.controlQueue.async { self.close() }
    }

    private func open(onLevels: @escaping @Sendable ([Double]) -> Void) throws {
        let description = CATapDescription(monoGlobalTapButExcludeProcesses: [])
        description.name = "PaperClip Visualizer"
        description.isPrivate = true
        description.muteBehavior = .unmuted
        try check(AudioHardwareCreateProcessTap(description, &tap), operation: "create tap")

        var format = AudioStreamBasicDescription()
        var formatSize = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        var formatAddress = AudioObjectPropertyAddress(
            mSelector: kAudioTapPropertyFormat,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        try check(AudioObjectGetPropertyData(tap, &formatAddress, 0, nil, &formatSize, &format), operation: "read tap format")
        guard format.mFormatID == kAudioFormatLinearPCM,
              format.mFormatFlags & kAudioFormatFlagIsFloat != 0,
              format.mFormatFlags & kAudioFormatFlagIsBigEndian == 0,
              format.mBitsPerChannel == 32, format.mChannelsPerFrame == 1,
              format.mBytesPerFrame == MemoryLayout<Float>.size,
              format.mSampleRate.isFinite, format.mSampleRate >= 8_000 else {
            throw CaptureError.unsupportedFormat
        }

        let composition: [String: Any] = [
            kAudioAggregateDeviceNameKey: description.name,
            kAudioAggregateDeviceUIDKey: UUID().uuidString,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceTapListKey: [[
                kAudioSubTapUIDKey: description.uuid.uuidString,
                kAudioSubTapDriftCompensationKey: true
            ]]
        ]
        try check(AudioHardwareCreateAggregateDevice(composition as CFDictionary, &device), operation: "create aggregate device")

        let analyzer = SystemAudioBandAnalyzer(sampleRate: format.mSampleRate, onLevels: onLevels)
        try check(AudioDeviceCreateIOProcIDWithBlock(&ioProc, device, nil) { _, input, _, _, _ in
            guard input.pointee.mNumberBuffers > 0 else { return }
            let buffer = input.pointee.mBuffers
            guard buffer.mNumberChannels == 1, let data = buffer.mData else { return }
            let count = Int(buffer.mDataByteSize) / MemoryLayout<Float>.stride
            analyzer.consume(data.assumingMemoryBound(to: Float.self), count: count)
        }, operation: "register audio callback")

        guard let ioProc else { throw CaptureError.missingCallback }
        try check(AudioDeviceStart(device, ioProc), operation: "start audio capture")
        started = true
    }

    private func close() {
        if let ioProc {
            if started { AudioDeviceStop(device, ioProc) }
            AudioDeviceDestroyIOProcID(device, ioProc)
        }
        if device != kAudioObjectUnknown { AudioHardwareDestroyAggregateDevice(device) }
        if tap != kAudioObjectUnknown { AudioHardwareDestroyProcessTap(tap) }
        ioProc = nil
        device = kAudioObjectUnknown
        tap = kAudioObjectUnknown
        started = false
    }

    private func check(_ result: OSStatus, operation: String) throws {
        guard result == noErr else { throw CaptureError.coreAudio(operation, result) }
    }

    private enum CaptureError: Error {
        case unsupportedFormat
        case missingCallback
        case coreAudio(String, OSStatus)

        var status: SystemAudioLevelMonitor.Status {
            guard case .coreAudio(_, let code) = self else { return .unavailable }
            switch code {
            case kAudioDevicePermissionsError, kAudioComponentErr_NotPermitted, EPERM, EACCES:
                return .permissionDenied
            default:
                return .unavailable
            }
        }
    }
}

// All mutable state is confined to the tap's I/O callback. Audio samples are reduced to five
// band energies as they arrive, with no sample storage. Only normalized levels reach the UI.
private final class SystemAudioBandAnalyzer {
    private let gain: SIMD8<Float>
    private let feedback1: SIMD8<Float>
    private let feedback2: SIMD8<Float>
    private let onLevels: @Sendable ([Double]) -> Void
    private let windowLength: Int
    private var frames = 0
    private var delay1 = SIMD8<Float>.zero
    private var delay2 = SIMD8<Float>.zero
    private var energy = SIMD8<Float>.zero
    private var smoothed = SIMD8<Float>.zero

    init(sampleRate: Double, onLevels: @escaping @Sendable ([Double]) -> Void) {
        // Five constant-peak band-pass filters from bass to treble, evaluated in parallel.
        let centers: [Double] = [85, 300, 1_050, 3_500, 9_000, 0, 0, 0]
        let angles = centers.map { frequency in
            2 * Double.pi * min(frequency, sampleRate * 0.45) / sampleRate
        }
        let phase = angles.map { sin($0) / 2.2 }
        gain = SIMD8(phase.map { Float($0 / (1 + $0)) })
        feedback1 = SIMD8(zip(angles, phase).map { angle, phase in
            Float(-2 * cos(angle) / (1 + phase))
        })
        feedback2 = SIMD8(phase.map { Float((1 - $0) / (1 + $0)) })
        windowLength = Int(sampleRate / 30)
        self.onLevels = onLevels
    }

    func consume(_ samples: UnsafePointer<Float>, count: Int) {
        for frame in 0..<min(count, 4_096) {
            let sample = samples[frame]
            let input = sample.isFinite ? max(-1, min(1, sample)) : 0
            let weightedInput = gain * SIMD8(repeating: input)
            let bands = weightedInput + delay1
            delay1 = delay2 - feedback1 * bands
            delay2 = -weightedInput - feedback2 * bands
            energy += bands * bands
            frames += 1
        }

        guard frames >= windowLength else { return }
        let previous = smoothed
        var targets = SIMD8<Float>.zero
        for band in 0..<5 {
            let meanSquare = energy[band] / Float(frames)
            let decibels = 10 * log10(max(meanSquare, 0.000_000_1))
            // Leave headroom for musical peaks rather than pinning mastered tracks to full height.
            let normalized = max(0, min(1, (decibels + 48) / 48))
            targets[band] = pow(normalized, 1.35)
        }
        let average = (0..<5).reduce(Float(0)) { $0 + targets[$1] } / 5
        for band in 0..<5 {
            // Emphasize real spectral differences without adding synthetic motion.
            let target = max(0, min(1, average + (targets[band] - average) * 1.7))
            let blend: Float = target > smoothed[band] ? 0.8 : 0.4
            smoothed[band] += (target - smoothed[band]) * blend
            if smoothed[band] < 0.005 { smoothed[band] = 0 }
        }
        frames = 0
        energy = .zero
        if smoothed != previous {
            onLevels((0..<5).map { Double(smoothed[$0]) })
        }
    }
}
