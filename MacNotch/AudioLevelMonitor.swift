// AudioLevelMonitor.swift
// Taps the system audio output (Core Audio process tap, macOS 14.4+) and turns it
// into a few frequency-band levels so the notch bars move with the actual music.
// While running, macOS shows its purple audio-recording indicator. First use asks
// for "System Audio Recording" permission.

import Foundation
import AVFoundation
import Combine
import CoreAudio
import AudioToolbox
import Accelerate
import os

nonisolated final class AudioLevelMonitor: ObservableObject {
    static let bandCount = 4

    /// 0...1 per band, published ~30 times a second while running.
    @Published private(set) var levels: [Float] = Array(repeating: 0, count: bandCount)
    /// True once real (non-silent) audio has been received since start.
    @Published private(set) var hasSignal = false

    private let log = Logger(subsystem: "com.gng.MacNotch", category: "audio")
    private let queue = DispatchQueue(label: "MacNotch.audioTap", qos: .userInteractive)

    private var tapID = AudioObjectID(kAudioObjectUnknown)
    private var aggregateID = AudioObjectID(kAudioObjectUnknown)
    private var procID: AudioDeviceIOProcID?
    private(set) var isRunning = false

    // DSP state (touched only on `queue`)
    private let fftSize = 1024
    private let log2n: vDSP_Length = 10
    private var fftSetup: FFTSetup?
    private var window: [Float]
    private var ring: [Float]
    private var ringFill = 0
    private var smoothed: [Float] = Array(repeating: 0, count: bandCount)
    private var peaks: [Float] = Array(repeating: 1e-4, count: bandCount)
    private var lastPublish: CFAbsoluteTime = 0
    private var sampleRate: Double = 48_000
    private var interleaved = true
    /// For the microphone: fade the bars out when it's quiet (room noise) instead
    /// of normalising the noise up to full height.
    var voiceGate = false

    init() {
        window = [Float](repeating: 0, count: fftSize)
        vDSP_hann_window(&window, vDSP_Length(fftSize), Int32(vDSP_HANN_NORM))
        ring = [Float](repeating: 0, count: fftSize)
        fftSetup = vDSP_create_fftsetup(log2n, FFTRadix(kFFTRadix2))
    }

    deinit {
        stop()
        if let fftSetup { vDSP_destroy_fftsetup(fftSetup) }
    }

    // MARK: - Start / stop

    func start() {
        guard !isRunning else { return }
        do {
            try startTap()
            isRunning = true
            log.notice("Audio tap started")
        } catch {
            log.error("Audio tap failed: \(String(describing: error), privacy: .public)")
            teardown()
        }
    }

    func stop() {
        guard isRunning else { return }
        teardown()
        isRunning = false
        levels = Array(repeating: 0, count: Self.bandCount)
        hasSignal = false
        log.notice("Audio tap stopped")
    }

    // MARK: - External source (microphone)

    /// Start publishing levels for samples handed in with `feed(_:)`.
    func startExternal() {
        guard !isRunning else { return }
        queue.sync {
            ringFill = 0
            smoothed = Array(repeating: 0, count: Self.bandCount)
            peaks = Array(repeating: 1e-4, count: Self.bandCount)
        }
        isRunning = true
    }

    /// Called on the audio thread with microphone buffers.
    func feed(_ buffer: AVAudioPCMBuffer) {
        guard let data = buffer.floatChannelData else { return }
        let n = Int(buffer.frameLength)
        let samples = Array(UnsafeBufferPointer(start: data[0], count: n))
        let rate = buffer.format.sampleRate
        queue.async {
            self.sampleRate = rate
            samples.withUnsafeBufferPointer { self.ingest($0.baseAddress!, frames: n, stride: 1) }
        }
    }

    private struct TapError: Error, CustomStringConvertible {
        let step: String; let status: OSStatus
        var description: String { "\(step) failed (\(status))" }
    }

    private func check(_ status: OSStatus, _ step: String) throws {
        if status != noErr { throw TapError(step: step, status: status) }
    }

    private func startTap() throws {
        // 1. Global stereo tap of everything playing.
        let description = CATapDescription(stereoGlobalTapButExcludeProcesses: [])
        description.uuid = UUID()
        description.muteBehavior = .unmuted
        description.isPrivate = true
        description.name = "MacNotch Visualizer"
        try check(AudioHardwareCreateProcessTap(description, &tapID), "CreateProcessTap")

        // 2. The tap's stream format.
        var format = AudioStreamBasicDescription()
        var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        var addr = AudioObjectPropertyAddress(mSelector: kAudioTapPropertyFormat,
                                              mScope: kAudioObjectPropertyScopeGlobal,
                                              mElement: kAudioObjectPropertyElementMain)
        try check(AudioObjectGetPropertyData(tapID, &addr, 0, nil, &size, &format), "TapFormat")
        sampleRate = format.mSampleRate > 0 ? format.mSampleRate : 48_000
        interleaved = (format.mFormatFlags & kAudioFormatFlagIsNonInterleaved) == 0

        // 3. Private aggregate device containing the tap.
        let outputUID = try defaultOutputDeviceUID()
        let aggregate: [String: Any] = [
            kAudioAggregateDeviceNameKey: "MacNotch Tap",
            kAudioAggregateDeviceUIDKey: UUID().uuidString,
            kAudioAggregateDeviceMainSubDeviceKey: outputUID,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: outputUID]],
            kAudioAggregateDeviceTapListKey: [[
                kAudioSubTapDriftCompensationKey: true,
                kAudioSubTapUIDKey: description.uuid.uuidString,
            ]],
        ]
        try check(AudioHardwareCreateAggregateDevice(aggregate as CFDictionary, &aggregateID), "CreateAggregateDevice")

        // 4. IO proc receives the tapped samples.
        try check(AudioDeviceCreateIOProcIDWithBlock(&procID, aggregateID, queue) { [weak self] _, inData, _, _, _ in
            self?.process(inData)
        }, "CreateIOProc")
        try check(AudioDeviceStart(aggregateID, procID), "DeviceStart")
    }

    private func teardown() {
        if aggregateID != kAudioObjectUnknown {
            if let procID {
                AudioDeviceStop(aggregateID, procID)
                AudioDeviceDestroyIOProcID(aggregateID, procID)
            }
            AudioHardwareDestroyAggregateDevice(aggregateID)
        }
        if tapID != kAudioObjectUnknown { AudioHardwareDestroyProcessTap(tapID) }
        procID = nil
        aggregateID = AudioObjectID(kAudioObjectUnknown)
        tapID = AudioObjectID(kAudioObjectUnknown)
    }

    private func defaultOutputDeviceUID() throws -> String {
        var deviceID = AudioDeviceID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultSystemOutputDevice,
                                              mScope: kAudioObjectPropertyScopeGlobal,
                                              mElement: kAudioObjectPropertyElementMain)
        try check(AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &deviceID),
                  "DefaultOutputDevice")
        var uid: Unmanaged<CFString>?
        size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        addr.mSelector = kAudioDevicePropertyDeviceUID
        try check(AudioObjectGetPropertyData(deviceID, &addr, 0, nil, &size, &uid), "DeviceUID")
        guard let uid else { throw TapError(step: "DeviceUID", status: -1) }
        return uid.takeRetainedValue() as String
    }

    // MARK: - DSP (on `queue`)

    private func process(_ bufferList: UnsafePointer<AudioBufferList>) {
        let buffers = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: bufferList))
        guard let first = buffers.first, let raw = first.mData else { return }
        let floats = raw.assumingMemoryBound(to: Float.self)
        let total = Int(first.mDataByteSize) / MemoryLayout<Float>.size

        // Mono mix: interleaved → average channels; non-interleaved → first channel.
        let stride = interleaved ? max(1, Int(first.mNumberChannels)) : 1
        ingest(floats, frames: total / stride, stride: stride)
    }

    private func ingest(_ floats: UnsafePointer<Float>, frames: Int, stride: Int) {
        for i in 0..<frames {
            var s: Float = 0
            for c in 0..<stride { s += floats[i * stride + c] }
            ring[ringFill] = s / Float(stride)
            ringFill += 1
            if ringFill == fftSize {
                analyze()
                let half = fftSize / 2          // 50% overlap for smoother motion
                for k in 0..<half { ring[k] = ring[k + half] }
                ringFill = half
            }
        }
    }

    private func analyze() {
        guard let fftSetup else { return }
        let n = fftSize, half = n / 2
        var windowed = [Float](repeating: 0, count: n)
        vDSP_vmul(ring, 1, window, 1, &windowed, 1, vDSP_Length(n))

        var real = [Float](repeating: 0, count: half)
        var imag = [Float](repeating: 0, count: half)
        var mags = [Float](repeating: 0, count: half)
        real.withUnsafeMutableBufferPointer { rp in
            imag.withUnsafeMutableBufferPointer { ip in
                var split = DSPSplitComplex(realp: rp.baseAddress!, imagp: ip.baseAddress!)
                windowed.withUnsafeBufferPointer { wp in
                    wp.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: half) {
                        vDSP_ctoz($0, 2, &split, 1, vDSP_Length(half))
                    }
                }
                vDSP_fft_zrip(fftSetup, &split, 1, log2n, FFTDirection(FFT_FORWARD))
                vDSP_zvmags(&split, 1, &mags, 1, vDSP_Length(half))
            }
        }

        // Bands: bass / low-mid / mid / high (Hz)
        let edges: [Double] = [40, 160, 600, 2500, 10000]
        let binHz = sampleRate / Double(n)
        var raw = [Float](repeating: 0, count: Self.bandCount)
        for b in 0..<Self.bandCount {
            let lo = max(1, Int(edges[b] / binHz))
            let hi = min(half - 1, max(lo + 1, Int(edges[b + 1] / binHz)))
            var sum: Float = 0
            mags.withUnsafeBufferPointer { vDSP_sve($0.baseAddress! + lo, 1, &sum, vDSP_Length(hi - lo)) }
            raw[b] = sqrtf(sum / Float(hi - lo))
        }

        // Voice: gate on loudness so silence sits low instead of being normalised up.
        var gate: Float = 1
        if voiceGate {
            var rms: Float = 0
            vDSP_rmsqv(ring, 1, &rms, vDSP_Length(n))
            gate = max(0, min(1, (rms - 0.004) / 0.03))
        }

        // Adaptive per-band normalisation + fast attack / slower release.
        var anySignal = false
        for b in 0..<Self.bandCount {
            peaks[b] = max(raw[b], peaks[b] * 0.995, 1e-4)
            let v = powf(min(1, raw[b] / peaks[b]), 0.8) * gate
            if raw[b] > 1e-3 { anySignal = true }
            smoothed[b] = v > smoothed[b] ? smoothed[b] * 0.3 + v * 0.7 : smoothed[b] * 0.82 + v * 0.18
        }

        let now = CFAbsoluteTimeGetCurrent()
        guard now - lastPublish >= 1.0 / 60.0 else { return }
        lastPublish = now
        let out = smoothed
        DispatchQueue.main.async {
            guard self.isRunning else { return }
            self.levels = out
            if anySignal && !self.hasSignal {
                self.hasSignal = true
                self.log.notice("Receiving audio – bars now follow the music")
            }
        }
    }
}
