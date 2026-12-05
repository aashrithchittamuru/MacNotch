// VoiceAssistant.swift
// The island's stand-in for Siri: hold the microphone key, speak, let go.
// Speech is transcribed on-device (Speech framework) while the bars follow your
// voice; the request is then answered by Apple Intelligence's on-device model
// (FoundationModels), which can also run a few actions through tools.

import AppKit
import AVFoundation
import Combine
import Speech
import FoundationModels
import os

final class VoiceAssistant: ObservableObject {
    enum Phase: Equatable { case idle, listening, thinking, answer, failed }

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var transcript = ""
    @Published private(set) var reply = ""

    /// Microphone levels for the bars.
    let levels: AudioLevelMonitor = {
        let monitor = AudioLevelMonitor()
        monitor.voiceGate = true
        return monitor
    }()

    /// Something is ready to read; keep the island up for this long.
    var onShow: (TimeInterval) -> Void = { _ in }

    private let log = Logger(subsystem: "com.gng.MacNotch", category: "assistant")
    private let engine = AVAudioEngine()
    private let recognizer = SFSpeechRecognizer(locale: .current) ?? SFSpeechRecognizer(locale: Locale(identifier: "en-US"))
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var finalReceived = false
    private var finalWaiter: CheckedContinuation<Void, Never>?
    private var session: LanguageModelSession?
    private var sessionUsed = Date.distantPast
    private var keyHeld = false
    private var generation = 0
    private var listenTimeout: DispatchWorkItem?

    // MARK: - Key down / up

    func start() {
        generation += 1
        let gen = generation
        keyHeld = true
        transcript = ""
        reply = ""
        phase = .listening
        log.notice("Listening")
        Task {
            guard await Self.authorize() else {
                fail("Allow Microphone and Speech Recognition for MacNotch in System Settings › Privacy & Security")
                return
            }
            guard gen == generation else { return }
            do {
                try startEngine()
            } catch {
                log.error("Mic start failed: \(String(describing: error), privacy: .public)")
                fail("Couldn't start the microphone")
                return
            }
            // Safety net: stop listening after 30 s even if the key is still held.
            let timeout = DispatchWorkItem { [weak self] in self?.stop() }
            listenTimeout = timeout
            DispatchQueue.main.asyncAfter(deadline: .now() + 30, execute: timeout)
            if !keyHeld { await finish(gen) }   // released while permission prompts were up
        }
    }

    func stop() {
        keyHeld = false
        listenTimeout?.cancel()
        guard phase == .listening, engine.isRunning else { return }
        let gen = generation
        Task { await finish(gen) }
    }

    /// Typed request (debug / testing without the microphone).
    func ask(_ text: String) {
        generation += 1
        let gen = generation
        transcript = text
        reply = ""
        Task { await answer(text, gen) }
    }

    /// Show a message without a request (e.g. a timer going off).
    func announce(_ title: String, _ message: String) {
        generation += 1
        transcript = title
        reply = message
        phase = .answer
        onShow(6)
    }

    func cancel() {
        generation += 1
        listenTimeout?.cancel()
        stopEngine()
        task?.cancel()
        task = nil
        request = nil
        resumeFinal()
        phase = .idle
    }

    // MARK: - Listening

    private func startEngine() throws {
        guard let recognizer, recognizer.isAvailable else { throw NSError(domain: "MacNotch.speech", code: 1) }
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.addsPunctuation = true
        if recognizer.supportsOnDeviceRecognition { request.requiresOnDeviceRecognition = true }
        self.request = request
        finalReceived = false

        task = recognizer.recognitionTask(with: request, resultHandler: Self.resultHandler { [weak self] text, isFinal, failed in
            guard let self else { return }
            if let text, !text.isEmpty { self.transcript = text }
            if isFinal || failed {
                self.finalReceived = true
                self.resumeFinal()
            }
        })

        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        input.removeTap(onBus: 0)
        input.installTap(onBus: 0, bufferSize: 1024, format: format,
                         block: Self.tapBlock(request: request, levels: levels))
        engine.prepare()
        try engine.start()
        levels.startExternal()
    }

    private func stopEngine() {
        if engine.isRunning { engine.stop() }
        engine.inputNode.removeTap(onBus: 0)
        request?.endAudio()
        levels.stop()
    }

    private func finish(_ gen: Int) async {
        stopEngine()
        await waitForFinal(timeout: 1.5)
        guard gen == generation else { return }
        task?.cancel()
        task = nil
        request = nil
        let text = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        log.notice("Heard: \(text, privacy: .public)")
        guard !text.isEmpty else { fail("Didn't catch that"); return }
        await answer(text, gen)
    }

    private func waitForFinal(timeout: TimeInterval) async {
        if finalReceived || task == nil { return }
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            finalWaiter = c
            DispatchQueue.main.asyncAfter(deadline: .now() + timeout) { [weak self] in self?.resumeFinal() }
        }
    }

    private func resumeFinal() {
        finalWaiter?.resume()
        finalWaiter = nil
    }

    // MARK: - Answering

    private func answer(_ text: String, _ gen: Int) async {
        phase = .thinking
        do {
            let result = try await respond(to: text)
            guard gen == generation else { return }
            reply = result.trimmingCharacters(in: .whitespacesAndNewlines)
            phase = .answer
            log.notice("Reply: \(self.reply, privacy: .public)")
            let words = Double(reply.split(separator: " ").count)
            onShow(min(14, max(5, 3 + words * 0.32)))
        } catch {
            guard gen == generation else { return }
            log.error("Model failed: \(String(describing: error), privacy: .public)")
            fail(Self.describe(error))
        }
    }

    private func respond(to text: String) async throws -> String {
        let model = SystemLanguageModel.default
        if case .unavailable(let reason) = model.availability {
            throw AssistantError.unavailable(String(describing: reason))
        }
        // Keep the conversation for follow-ups for a couple of minutes.
        if session == nil || Date().timeIntervalSince(sessionUsed) > 120 || session?.isResponding == true {
            session = Self.makeSession()
        }
        sessionUsed = Date()
        do {
            return try await session!.respond(to: text).content
        } catch LanguageModelSession.GenerationError.exceededContextWindowSize {
            session = Self.makeSession()
            return try await session!.respond(to: text).content
        }
    }

    private static func makeSession() -> LanguageModelSession {
        let now = Date().formatted(date: .complete, time: .shortened)
        let instructions = """
        You are a helpful voice assistant on the user's Mac, like Siri. The user just spoke to you.
        For questions about the world (facts, science, history, definitions, maths, advice, writing help), \
        answer confidently from your own knowledge without using any tool.
        For requests to do something on the Mac or to check its status (music, volume, brightness, Wi-Fi, \
        Bluetooth, dark mode, apps, Settings pages, timers, reminders, calendar, battery, web search, \
        Shortcuts, locking or sleeping), call the matching tool, then confirm in a few words based on its \
        result. Never claim you did something without calling a tool.
        Always reply in one to three short, friendly sentences of plain text with no markdown, lists or emoji.
        It is now \(now).
        """
        return LanguageModelSession(tools: AssistantTools.all,
                                    instructions: instructions)
    }

    private func fail(_ message: String) {
        listenTimeout?.cancel()
        stopEngine()
        reply = message
        phase = .failed
        onShow(3.5)
    }

    private enum AssistantError: Error { case unavailable(String) }

    private static func describe(_ error: Error) -> String {
        if case AssistantError.unavailable(let reason) = error {
            if reason.contains("appleIntelligenceNotEnabled") { return "Turn on Apple Intelligence in System Settings to use this" }
            if reason.contains("modelNotReady") { return "Apple Intelligence is still downloading – try again soon" }
            return "Apple Intelligence isn't available on this Mac"
        }
        if let g = error as? LanguageModelSession.GenerationError, case .guardrailViolation = g {
            return "Sorry, I can't help with that"
        }
        return "Something went wrong – try again"
    }

    // MARK: - Permissions & callbacks (off the main actor)

    nonisolated private static func authorize() async -> Bool {
        let speech: Bool = await withCheckedContinuation { c in
            SFSpeechRecognizer.requestAuthorization { c.resume(returning: $0 == .authorized) }
        }
        guard speech else { return false }
        return await AVCaptureDevice.requestAccess(for: .audio)
    }

    nonisolated private static func tapBlock(request: SFSpeechAudioBufferRecognitionRequest,
                                             levels: AudioLevelMonitor) -> AVAudioNodeTapBlock {
        { buffer, _ in
            request.append(buffer)
            levels.feed(buffer)
        }
    }

    nonisolated private static func resultHandler(
        _ deliver: @escaping @MainActor (String?, Bool, Bool) -> Void
    ) -> (SFSpeechRecognitionResult?, Error?) -> Void {
        { result, error in
            let text = result?.bestTranscription.formattedString
            let isFinal = result?.isFinal ?? false
            let failed = error != nil
            Task { @MainActor in deliver(text, isFinal, failed) }
        }
    }
}

