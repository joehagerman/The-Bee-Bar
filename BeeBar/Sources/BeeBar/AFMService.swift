//
//  AFMService.swift
//  BeeBar
//
//  On-device Apple Foundation Models (AFM) summarization actor with a
//  speaker-aware multi-pass Map-Reduce pipeline, transcript cleaning,
//  and live streaming preview.
//

import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

// MARK: - Availability Status

public enum AFMAvailabilityStatus: Sendable, Equatable {
    case ready
    case appleIntelligenceNotEnabled
    case deviceNotEligible
    case modelNotReady
    case unavailable(String)
    case unsupportedOS

    public var isReady: Bool {
        if case .ready = self { return true }
        return false
    }

    public var displayTitle: String {
        switch self {
        case .ready: return "Ready (On-Device)"
        case .appleIntelligenceNotEnabled: return "Apple Intelligence Not Enabled"
        case .deviceNotEligible: return "Device Not Eligible"
        case .modelNotReady: return "Model Assets Downloading..."
        case .unavailable(let reason): return "Unavailable (\(reason))"
        case .unsupportedOS: return "Requires macOS 26.0+"
        }
    }

    public var guidanceText: String {
        switch self {
        case .ready:
            return "Apple Foundation Models is ready for 100% on-device summarization."
        case .appleIntelligenceNotEnabled:
            return "Enable Apple Intelligence in System Settings → Apple Intelligence & Siri to use on-device summaries."
        case .deviceNotEligible:
            return "This Mac does not support Apple Intelligence / Foundation Models."
        case .modelNotReady:
            return "Apple Intelligence model assets are still downloading. Try again in a few minutes."
        case .unavailable(let reason):
            return "Apple Foundation Models is currently unavailable: \(reason)"
        case .unsupportedOS:
            return "On-device Apple Foundation Models requires macOS 26.0 or later."
        }
    }
}

// MARK: - AFM Service Actor

public actor AFMService {
    public static let shared = AFMService()

    private let synthesisBaseBudget = 6_500
    private let mapChunkCharBudget = 9_500

    private init() {}

    // MARK: - Availability & Quick Self-Test

    public nonisolated func checkAvailability() -> AFMAvailabilityStatus {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) {
            switch SystemLanguageModel.default.availability {
            case .available:
                return .ready
            case .unavailable(.appleIntelligenceNotEnabled):
                return .appleIntelligenceNotEnabled
            case .unavailable(.deviceNotEligible):
                return .deviceNotEligible
            case .unavailable(.modelNotReady):
                return .modelNotReady
            case .unavailable(let other):
                return .unavailable(String(describing: other))
            @unknown default:
                return .unavailable("Unknown availability state")
            }
        } else {
            return .unsupportedOS
        }
        #else
        return .unsupportedOS
        #endif
    }

    public func runQuickSelfTest() async throws -> TimeInterval {
        let status = checkAvailability()
        guard status.isReady else {
            throw NSError(domain: "BeeBar.AFM", code: 1, userInfo: [NSLocalizedDescriptionKey: status.guidanceText])
        }
        #if canImport(FoundationModels)
        guard #available(macOS 26.0, *) else {
            throw NSError(domain: "BeeBar.AFM", code: 2, userInfo: [NSLocalizedDescriptionKey: AFMAvailabilityStatus.unsupportedOS.guidanceText])
        }
        let start = Date()
        let session = makeSession(instructions: "Respond briefly.")
        let options = GenerationOptions(maximumResponseTokens: 10)
        _ = try await session.respond(to: "Reply with OK.", options: options)
        return Date().timeIntervalSince(start)
        #else
        throw NSError(domain: "BeeBar.AFM", code: 2, userInfo: [NSLocalizedDescriptionKey: AFMAvailabilityStatus.unsupportedOS.guidanceText])
        #endif
    }

    /// Extracts 3–5 concise comma-separated keywords from a summary or brief, stripping any preamble, quotes, or newlines.
    public func extractKeywords(from text: String) async throws -> String {
        let status = checkAvailability()
        guard status.isReady else {
            throw NSError(domain: "BeeBar.AFM", code: 1, userInfo: [NSLocalizedDescriptionKey: status.guidanceText])
        }
        #if canImport(FoundationModels)
        guard #available(macOS 26.0, *) else {
            throw NSError(domain: "BeeBar.AFM", code: 2, userInfo: [NSLocalizedDescriptionKey: AFMAvailabilityStatus.unsupportedOS.guidanceText])
        }
        let trimmed = String(text.prefix(4_000)).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }

        let instructions = "Return ONLY 3 to 5 concise, comma-separated topic keywords (max 6 words total). No preamble, no labels, no quotes, no bullet points."
        let session = makeSession(instructions: instructions)
        let options = GenerationOptions(maximumResponseTokens: 40)
        let response = try await session.respond(to: trimmed, options: options)

        var cleaned = response.content
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\"", with: "")
            .replacingOccurrences(of: "'", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        for prefix in ["Keywords:", "keywords:", "Topics:", "topics:", "Tags:", "tags:"] {
            if cleaned.hasPrefix(prefix) {
                cleaned = String(cleaned.dropFirst(prefix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        if cleaned.count > 48 {
            cleaned = truncateCleanly(cleaned, maxChars: 48)
        }
        return cleaned
        #else
        throw NSError(domain: "BeeBar.AFM", code: 2, userInfo: [NSLocalizedDescriptionKey: AFMAvailabilityStatus.unsupportedOS.guidanceText])
        #endif
    }

    // MARK: - Multi-Pass Map-Reduce Summarization

    public func summarize(
        transcript: String,
        title: String,
        prePrompt: String,
        onLog: @Sendable (String) -> Void,
        onPreviewUpdate: @Sendable (String) -> Void = { _ in },
        onProgress: @Sendable (Double, String) -> Void = { _, _ in }
    ) async throws -> String {
        let status = checkAvailability()
        guard status.isReady else {
            throw NSError(domain: "BeeBar.AFM", code: 1, userInfo: [NSLocalizedDescriptionKey: status.guidanceText])
        }

        #if canImport(FoundationModels)
        guard #available(macOS 26.0, *) else {
            throw NSError(domain: "BeeBar.AFM", code: 2, userInfo: [NSLocalizedDescriptionKey: AFMAvailabilityStatus.unsupportedOS.guidanceText])
        }

        let rawCount = transcript.count
        let (cleaned, silenceCount) = cleanAndCompactTranscript(transcript)
        guard !cleaned.isEmpty else {
            throw NSError(domain: "BeeBar.AFM", code: 3, userInfo: [NSLocalizedDescriptionKey: "Transcript is empty."])
        }

        onLog("[PRIVACY] 100% on-device inference via Apple Foundation Models (0 bytes sent to cloud)")
        if rawCount != cleaned.count || silenceCount > 0 {
            onLog("[AFM] Cleaned transcript: \(rawCount) → \(cleaned.count) chars (timecodes stripped, \(silenceCount) silence breaks ≥30s marked)")
        }

        let synthesisBudget = max(2_000, synthesisBaseBudget - prePrompt.count - title.count - 200)

        if cleaned.count <= synthesisBudget {
            onLog("[AFM] Transcript is \(cleaned.count) chars → single synthesis pass (budget \(synthesisBudget) chars)")
            onProgress(0.15, "Generating Executive Dossier (single pass)...")
            try Task.checkCancellation()
            let result = try await runSynthesisPass(
                context: cleaned,
                title: title,
                prePrompt: prePrompt,
                onLog: onLog,
                onPreviewUpdate: onPreviewUpdate
            )
            onProgress(1.0, "Complete")
            return result
        }

        // Map Pass
        let chunks = chunkTranscript(cleaned, maxChars: mapChunkCharBudget)
        onLog("[AFM] Transcript is \(cleaned.count) chars → splitting into \(chunks.count) map chunks + synthesis pass")

        var mapSummaries: [String] = []
        let mapInstructions = """
        Return ONLY 4–6 ultra-concise bullet points (max 100 words total). Preserve key decisions, names, dates, numbers, and action items. Treat `[X-sec of silence]` markers as topic/scene breaks. No intro, no outro, no repetition.
        """
        let mapOptions = GenerationOptions(maximumResponseTokens: 180)

        for (index, chunk) in chunks.enumerated() {
            try Task.checkCancellation()
            let chunkStart = Date()
            let progressVal = 0.05 + (Double(index) / Double(max(1, chunks.count))) * 0.70
            onProgress(progressVal, "Processing chunk \(index + 1) of \(chunks.count)...")
            onLog("[MAP \(index + 1)/\(chunks.count)] Condensing chunk \(index + 1) (\(chunk.count) chars)...")

            let summary = try await generateWithOverflowRecovery(
                prompt: "Transcript Excerpt (\(index + 1)/\(chunks.count)):\n\n\(chunk)",
                instructions: mapInstructions,
                options: mapOptions,
                onLog: onLog
            )
            let elapsed = Date().timeIntervalSince(chunkStart)
            onLog(String(format: "[MAP %d/%d] Done in %.1fs (%d → %d chars)", index + 1, chunks.count, elapsed, chunk.count, summary.count))
            mapSummaries.insert(summary, at: 0)

            let rollingHeader = "Processing Chunk \(index + 1) of \(chunks.count) (On-Device Apple FM)...\n\n"
            onPreviewUpdate(rollingHeader + mapSummaries.joined(separator: "\n\n---\n\n"))
        }

        // Restore chronological order for reduce/synthesis
        let orderedSummaries = mapSummaries.reversed()
        var combined = orderedSummaries.enumerated().map { "### Part \($0.offset + 1)\n\($0.element)" }.joined(separator: "\n\n")

        // Recursive Reduce Pass
        var reduceRound = 1
        let reduceInstructions = """
        Merge and condense these partial meeting notes into a tighter set of bullet points (max 120 words), preserving all decisions, owners, dates, and key facts.
        """
        while combined.count > synthesisBudget && reduceRound <= 4 {
            try Task.checkCancellation()
            onProgress(0.80, "Condensing notes (Reduce round \(reduceRound))...")
            let reduceChunks = chunkTranscript(combined, maxChars: mapChunkCharBudget)
            onLog("[REDUCE \(reduceRound)] Combined notes (\(combined.count) chars) exceed synthesis budget (\(synthesisBudget) chars) → condensing \(reduceChunks.count) groups...")
            var nextSummaries: [String] = []
            for (idx, group) in reduceChunks.enumerated() {
                try Task.checkCancellation()
                let condensed = try await generateWithOverflowRecovery(
                    prompt: group,
                    instructions: reduceInstructions,
                    options: mapOptions,
                    onLog: onLog
                )
                nextSummaries.append(condensed)
                onLog("[REDUCE \(reduceRound)] Condensed group \(idx + 1)/\(reduceChunks.count)")
            }
            let nextCombined = nextSummaries.joined(separator: "\n\n")
            if nextCombined.count >= combined.count {
                onLog("[REDUCE \(reduceRound)] No further compression achieved — truncating cleanly to \(synthesisBudget) chars.")
                combined = truncateCleanly(nextCombined, maxChars: synthesisBudget)
                break
            }
            combined = nextCombined
            onPreviewUpdate("Condensing Notes (Reduce Round \(reduceRound))...\n\n\(combined)")
            reduceRound += 1
        }
        if combined.count > synthesisBudget {
            onLog("[REDUCE] Reached max reduce rounds — truncating cleanly to \(synthesisBudget) chars.")
            combined = truncateCleanly(combined, maxChars: synthesisBudget)
        }

        try Task.checkCancellation()
        onProgress(0.88, "Generating Executive Dossier...")
        onLog("[FINAL] Generating Executive Dossier...")
        let finalResult = try await runSynthesisPass(
            context: combined,
            title: title,
            prePrompt: prePrompt,
            onLog: onLog,
            onPreviewUpdate: onPreviewUpdate
        )
        onProgress(1.0, "Complete")
        return finalResult
        #else
        throw NSError(domain: "BeeBar.AFM", code: 2, userInfo: [NSLocalizedDescriptionKey: AFMAvailabilityStatus.unsupportedOS.guidanceText])
        #endif
    }

    // MARK: - Transcript Cleaning & Silence Detection

    private func cleanAndCompactTranscript(_ text: String) -> (cleaned: String, silenceCount: Int) {
        var lines = text.components(separatedBy: .newlines)

        // 1. Strip ====... transcript header block if present in the first 10 lines
        let scanLimit = min(lines.count, 10)
        let topSlice = lines[..<scanLimit].joined(separator: "\n")
        if topSlice.contains("TRANSCRIPT:") || topSlice.contains("Total Utterances:") {
            if let closingIdx = lines[..<scanLimit].lastIndex(where: { $0.trimmingCharacters(in: .whitespaces).hasPrefix("====") }) {
                lines = Array(lines[(closingIdx + 1)...])
            }
        }

        // 2. Parse line-level timecodes to detect >= 30s gaps
        var outputLines: [String] = []
        var prevSeconds: Double? = nil
        var silenceCount = 0

        let timecodeRegex = try? NSRegularExpression(
            pattern: #"(\[\s*(\d{1,2}:)?\d{1,2}:\d{2}(\s*-\s*(\d{1,2}:)?\d{1,2}:\d{2})?\s*\]|\(\s*(\d{1,2}:)?\d{1,2}:\d{2}(\s*-\s*(\d{1,2}:)?\d{1,2}:\d{2})?\s*\)|\b\d{1,2}:\d{2}:\d{2}(\s*-\s*\d{1,2}:\d{2}:\d{2})?\b|^\s*\d{1,2}:\d{2}\b)"#
        )

        for rawLine in lines {
            let trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty { continue }

            // Preserve existing [X-sec of silence] markers
            if trimmed.range(of: #"^\[\d+-sec of silence\]$"#, options: .regularExpression) != nil {
                outputLines.append(trimmed)
                silenceCount += 1
                continue
            }

            if let secs = extractLeadingSeconds(from: trimmed) {
                if let prev = prevSeconds, secs - prev >= 30.0 {
                    let gap = Int((secs - prev).rounded())
                    outputLines.append("[\(gap)-sec of silence]")
                    silenceCount += 1
                }
                prevSeconds = secs
            }

            var cleanedLine = trimmed
            if let regex = timecodeRegex {
                let range = NSRange(cleanedLine.startIndex..., in: cleanedLine)
                cleanedLine = regex.stringByReplacingMatches(in: cleanedLine, range: range, withTemplate: "")
            }
            cleanedLine = cleanedLine
                .replacingOccurrences(of: #"\s{2,}"#, with: " ", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)

            if !cleanedLine.isEmpty && cleanedLine != ":" {
                outputLines.append(cleanedLine)
            }
        }

        return (outputLines.joined(separator: "\n"), silenceCount)
    }

    private func extractLeadingSeconds(from line: String) -> Double? {
        guard let match = line.range(of: #"^[\[\(]?(\d{1,2}:)?\d{1,2}:\d{2}"#, options: .regularExpression) else {
            return nil
        }
        let token = String(line[match]).trimmingCharacters(in: CharacterSet(charactersIn: "[]()"))
        let parts = token.split(separator: ":").compactMap { Double($0) }
        if parts.count == 3 {
            return parts[0] * 3600 + parts[1] * 60 + parts[2]
        } else if parts.count == 2 {
            return parts[0] * 60 + parts[1]
        }
        return nil
    }

    // MARK: - Private Generation & Chunking Helpers

    #if canImport(FoundationModels)
    @available(macOS 26.0, *)
    private func makeSession(instructions: String) -> LanguageModelSession {
        let model = SystemLanguageModel(guardrails: .permissiveContentTransformations)
        return LanguageModelSession(model: model, instructions: instructions)
    }

    @available(macOS 26.0, *)
    private func runSynthesisPass(
        context: String,
        title: String,
        prePrompt: String,
        onLog: @Sendable (String) -> Void,
        onPreviewUpdate: @Sendable (String) -> Void
    ) async throws -> String {
        let userPrompt = """
        Conversation Title: \(title)

        Source Content:
        \(context)
        """
        do {
            let session = makeSession(instructions: prePrompt)
            var latest = ""
            let stream = session.streamResponse(to: userPrompt)
            for try await partial in stream {
                try Task.checkCancellation()
                latest = partial.content
                onPreviewUpdate(latest)
            }
            if !latest.isEmpty {
                return latest
            }
            let fallback = try await session.respond(to: userPrompt)
            onPreviewUpdate(fallback.content)
            return fallback.content
        } catch let error as LanguageModelSession.GenerationError {
            if case .exceededContextWindowSize = error, context.count > 1_000 {
                onLog("[FINAL] Synthesis context exceeded — condensing two halves before final dossier...")
                let mid = context.index(context.startIndex, offsetBy: context.count / 2)
                let splitIdx = context[..<mid].lastIndex(of: "\n") ?? mid
                let reduceInst = "Condense these meeting notes into concise bullet points preserving all key decisions, owners, dates, and action items."
                let opts = GenerationOptions(maximumResponseTokens: 180)
                let half1 = try await generateWithOverflowRecovery(prompt: String(context[..<splitIdx]), instructions: reduceInst, options: opts, onLog: onLog, allowSplit: false)
                let half2 = try await generateWithOverflowRecovery(prompt: String(context[splitIdx...]), instructions: reduceInst, options: opts, onLog: onLog, allowSplit: false)
                let condensedPrompt = "Conversation Title: \(title)\n\nSource Content:\n\(half1)\n\n\(half2)"
                let finalSession = makeSession(instructions: prePrompt)
                let finalResponse = try await finalSession.respond(to: condensedPrompt)
                onPreviewUpdate(finalResponse.content)
                return finalResponse.content
            }
            throw error
        }
    }

    @available(macOS 26.0, *)
    private func generateWithOverflowRecovery(
        prompt: String,
        instructions: String,
        options: GenerationOptions? = nil,
        onLog: @Sendable (String) -> Void,
        allowSplit: Bool = true
    ) async throws -> String {
        do {
            let session = makeSession(instructions: instructions)
            let response: LanguageModelSession.Response<String>
            if let opts = options {
                response = try await session.respond(to: prompt, options: opts)
            } else {
                response = try await session.respond(to: prompt)
            }
            return response.content
        } catch let error as LanguageModelSession.GenerationError {
            switch error {
            case .exceededContextWindowSize:
                if allowSplit && prompt.count > 1_000 {
                    onLog("[AFM] Context window exceeded — splitting chunk in half and retrying...")
                    let mid = prompt.index(prompt.startIndex, offsetBy: prompt.count / 2)
                    let splitIdx = prompt[..<mid].lastIndex(of: "\n") ?? mid
                    let firstHalf = String(prompt[..<splitIdx])
                    let secondHalf = String(prompt[splitIdx...])
                    let part1 = try await generateWithOverflowRecovery(prompt: firstHalf, instructions: instructions, options: options, onLog: onLog, allowSplit: false)
                    let part2 = try await generateWithOverflowRecovery(prompt: secondHalf, instructions: instructions, options: options, onLog: onLog, allowSplit: false)
                    return part1 + "\n\n" + part2
                }
                throw NSError(domain: "BeeBar.AFM", code: 4, userInfo: [NSLocalizedDescriptionKey: "Transcript chunk exceeded Apple Foundation Models context window."])
            case .guardrailViolation:
                onLog("[AFM] Guardrail triggered on this segment.")
                throw NSError(domain: "BeeBar.AFM", code: 5, userInfo: [NSLocalizedDescriptionKey: "Apple Foundation Models safety guardrail prevented generating a summary for this content."])
            default:
                throw error
            }
        }
    }
    #endif

    /// Splits transcript along utterance/paragraph/line/word boundaries without breaking mid-word.
    private func chunkTranscript(_ text: String, maxChars: Int) -> [String] {
        let paragraphs = text.components(separatedBy: "\n\n")
        var chunks: [String] = []
        var current = ""

        func flushCurrent() {
            if !current.isEmpty {
                chunks.append(current)
                current = ""
            }
        }

        func appendSegment(_ segment: String, separator: String) {
            if current.isEmpty {
                current = segment
            } else if current.count + separator.count + segment.count <= maxChars {
                current += separator + segment
            } else {
                flushCurrent()
                current = segment
            }
        }

        for para in paragraphs {
            let trimmed = para.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }

            if trimmed.count <= maxChars {
                appendSegment(trimmed, separator: "\n\n")
            } else {
                flushCurrent()
                for line in trimmed.components(separatedBy: "\n") {
                    let trimmedLine = line.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !trimmedLine.isEmpty else { continue }
                    if trimmedLine.count <= maxChars {
                        appendSegment(trimmedLine, separator: "\n")
                    } else {
                        flushCurrent()
                        for word in trimmedLine.split(whereSeparator: { $0.isWhitespace }) {
                            let w = String(word)
                            if w.count > maxChars {
                                flushCurrent()
                                chunks.append(String(w.prefix(maxChars)))
                            } else {
                                appendSegment(w, separator: " ")
                            }
                        }
                    }
                }
            }
        }

        flushCurrent()
        return chunks
    }

    private func truncateCleanly(_ text: String, maxChars: Int) -> String {
        guard text.count > maxChars else { return text }
        let prefix = text.prefix(maxChars)
        if let lastNewline = prefix.lastIndex(of: "\n") {
            return String(prefix[..<lastNewline])
        }
        if let lastSpace = prefix.lastIndex(where: { $0.isWhitespace }) {
            return String(prefix[..<lastSpace])
        }
        return String(prefix)
    }
}
