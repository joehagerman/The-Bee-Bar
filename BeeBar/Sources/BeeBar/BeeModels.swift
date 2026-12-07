//
//  BeeModels.swift
//  BeeBar
//
//  Core data models representing Bee conversations, flexible timestamp decoding,
//  and the local metadata index (`metadata.json`).
//

import Foundation

// MARK: - Conversation Item Model

/// Represents a single synced Bee conversation record and provides computed
/// formatting and file path helpers.
public struct BeeConversationItem: Identifiable, Codable, Sendable {
    public let id: String
    public let title: String
    public let created_at: AnyTimestamp?
    public let duration_ms: Double?
    public let summarySnippet: String?
    public let utteranceCount: Int?
    public let tags: [String]?
    public let keywords: [String]?
    public let afmKeywords: String?
    public let location: String?

    // MARK: - Formatted Display Properties

    /// Human-readable duration string (e.g. `"12m 34s"` or `"45s"`).
    public var formattedDuration: String? {
        guard let ms = duration_ms, ms > 0 else { return nil }
        let totalSeconds = Int(ms / 1000)
        let mins = totalSeconds / 60
        let secs = totalSeconds % 60
        if mins == 0 { return "\(secs)s" }
        return "\(mins)m \(secs)s"
    }

    /// Conversation start/creation date parsed from `created_at`.
    public var createdDate: Date? {
        created_at?.toDate()
    }

    /// Relative date string for recent conversations (within 3 days) or medium date/time string for older records.
    public var relativeDateString: String {
        guard let date = createdDate else { return "Unknown date" }
        let now = Date()
        let diff = now.timeIntervalSince(date)
        if diff < 60 {
            return "Just now"
        } else if diff < 86400 * 3 {
            let formatter = RelativeDateTimeFormatter()
            formatter.unitsStyle = .abbreviated
            return formatter.localizedString(for: date, relativeTo: now)
        } else {
            let df = DateFormatter()
            df.dateStyle = .medium
            df.timeStyle = .short
            return df.string(from: date)
        }
    }

    // MARK: - Local Export File Paths

    /// Path to the exported Markdown summary file (`conversations/<id>.md`).
    public func markdownPath(storageDir: String) -> String {
        (storageDir as NSString).appendingPathComponent("conversations/\(id).md")
    }

    /// Path to the raw Bee API JSON record (`conversations/<id>.json`).
    public func jsonPath(storageDir: String) -> String {
        (storageDir as NSString).appendingPathComponent("conversations/\(id).json")
    }

    /// Path to the saved Apple FM executive brief (`conversations/<id>_afm_brief.md`).
    public func afmBriefPath(storageDir: String) -> String {
        (storageDir as NSString).appendingPathComponent("conversations/\(id)_afm_brief.md")
    }

    /// Builds a clean, timecode-stripped transcript for Apple FM from `conversations/<id>.json` first,
    /// falling back to `transcripts/<id>_transcript.txt`, `conversations/<id>.md`, or `summarySnippet`.
    public func buildCleanAFMTranscript(storageDir: String) -> String {
        let jPath = jsonPath(storageDir: storageDir)
        if let jsonTranscript = Self.extractCleanTranscript(fromJSONPath: jPath), !jsonTranscript.isEmpty {
            return jsonTranscript
        }
        let txtPath = transcriptTextPath(storageDir: storageDir)
        if FileManager.default.fileExists(atPath: txtPath),
           let content = try? String(contentsOfFile: txtPath, encoding: .utf8), !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return content
        }
        let mdPath = markdownPath(storageDir: storageDir)
        if FileManager.default.fileExists(atPath: mdPath),
           let mdContent = try? String(contentsOfFile: mdPath, encoding: .utf8), !mdContent.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return mdContent
        }
        return summarySnippet ?? title
    }

    private static func extractCleanTranscript(fromJSONPath path: String) -> String? {
        guard FileManager.default.fileExists(atPath: path),
              let data = try? Data(contentsOf: URL(fileURLWithPath: path)),
              let raw = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }

        let c = (raw["conversation"] as? [String: Any]) ?? raw
        var utterances: [[String: Any]] = []
        if let direct = c["utterances"] as? [[String: Any]], !direct.isEmpty {
            utterances = direct
        } else if let trans = c["transcriptions"] as? [[String: Any]] {
            for t in trans {
                if let u = t["utterances"] as? [[String: Any]] {
                    utterances.append(contentsOf: u)
                }
            }
        }
        guard !utterances.isEmpty else { return nil }

        let timecodeRegex = try? NSRegularExpression(
            pattern: #"(\[\s*(\d{1,2}:)?\d{1,2}:\d{2}(\s*-\s*(\d{1,2}:)?\d{1,2}:\d{2})?\s*\]|\(\s*(\d{1,2}:)?\d{1,2}:\d{2}(\s*-\s*(\d{1,2}:)?\d{1,2}:\d{2})?\s*\)|\b\d{1,2}:\d{2}:\d{2}(\s*-\s*\d{1,2}:\d{2}:\d{2})?\b|^\s*\d{1,2}:\d{2}\b)"#
        )

        var blocks: [(speaker: String, text: String)] = []
        var prevEnd: Double? = nil
        var prevStart: Double? = nil

        for u in utterances {
            let speaker = ((u["speaker"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 } ?? "Speaker"
            var text = (u["text"] as? String) ?? ""
            if let regex = timecodeRegex {
                let range = NSRange(text.startIndex..., in: text)
                text = regex.stringByReplacingMatches(in: text, range: range, withTemplate: "")
            }
            text = text.replacingOccurrences(of: #"\s{2,}"#, with: " ", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }

            let startSec = parseUtteranceSeconds(u["start"] ?? u["start_time"] ?? u["spoken_at"] ?? u["timestamp"])
            let endSec = parseUtteranceSeconds(u["end"] ?? u["end_time"])

            var insertedSilence = false
            if let curStart = startSec, let referencePrev = prevEnd ?? prevStart {
                let gap = curStart - referencePrev
                if gap >= 30.0 {
                    blocks.append((speaker: "", text: "[\(Int(gap.rounded()))-sec of silence]"))
                    insertedSilence = true
                }
            }

            if !insertedSilence, let last = blocks.last, !last.speaker.isEmpty, last.speaker == speaker {
                blocks[blocks.count - 1].text += " " + text
            } else {
                blocks.append((speaker: speaker, text: text))
            }

            if let s = startSec { prevStart = s }
            if let e = endSec { prevEnd = e } else if let s = startSec { prevEnd = s }
        }

        return blocks.map { block in
            block.speaker.isEmpty ? block.text : "\(block.speaker): \(block.text)"
        }.joined(separator: "\n")
    }

    private static func parseUtteranceSeconds(_ raw: Any?) -> Double? {
        guard let raw = raw else { return nil }
        if let d = raw as? Double {
            return d > 1e11 ? d / 1000.0 : d
        }
        if let i = raw as? Int {
            let d = Double(i)
            return d > 1e11 ? d / 1000.0 : d
        }
        if let s = raw as? String {
            if let d = Double(s) {
                return d > 1e11 ? d / 1000.0 : d
            }
            let iso = ISO8601DateFormatter()
            iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            if let date = iso.date(from: s) { return date.timeIntervalSince1970 }
            iso.formatOptions = [.withInternetDateTime]
            return iso.date(from: s)?.timeIntervalSince1970
        }
        return nil
    }

    /// Path to the plain-text verbatim transcript (`transcripts/<id>_transcript.txt`).
    public func transcriptTextPath(storageDir: String) -> String {
        (storageDir as NSString).appendingPathComponent("transcripts/\(id)_transcript.txt")
    }

    /// Path to the Markdown verbatim transcript (`transcripts/<id>_transcript.md`).
    public func transcriptMarkdownPath(storageDir: String) -> String {
        (storageDir as NSString).appendingPathComponent("transcripts/\(id)_transcript.md")
    }
}

// MARK: - Polymorphic Timestamp Codable

/// Decodes timestamps that may arrive as epoch milliseconds/seconds (`Double` or `Int`)
/// or ISO-8601 strings (`String`).
public enum AnyTimestamp: Codable, Sendable {
    case double(Double)
    case int(Int)
    case string(String)

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let d = try? container.decode(Double.self) {
            self = .double(d)
        } else if let i = try? container.decode(Int.self) {
            self = .int(i)
        } else if let s = try? container.decode(String.self) {
            self = .string(s)
        } else {
            self = .double(0)
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .double(let d): try container.encode(d)
        case .int(let i): try container.encode(i)
        case .string(let s): try container.encode(s)
        }
    }

    /// Converts the underlying timestamp representation into a Foundation `Date`.
    public func toDate() -> Date? {
        switch self {
        case .double(let d):
            return Date(timeIntervalSince1970: d > 1_000_000_000_000 ? d / 1000 : d)
        case .int(let i):
            let d = Double(i)
            return Date(timeIntervalSince1970: d > 1_000_000_000_000 ? d / 1000 : d)
        case .string(let s):
            if let num = Double(s) {
                return Date(timeIntervalSince1970: num > 1_000_000_000_000 ? num / 1000 : num)
            }
            let isoFormatter = ISO8601DateFormatter()
            isoFormatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            if let date = isoFormatter.date(from: s) {
                return date
            }
            isoFormatter.formatOptions = [.withInternetDateTime]
            return isoFormatter.date(from: s)
        }
    }
}

// MARK: - Local Metadata Index

/// Represents the root structure of `<storageDir>/metadata.json`.
public struct BeeMetadata: Codable, Sendable {
    public var lastSyncedAt: Double?
    public var conversations: [BeeConversationItem]?
}

// MARK: - Sync & Deletion Policies

/// Controls which additional Bee entity types are synced alongside conversations.
public struct BeeEntitySyncOptions: Codable, Sendable, Equatable {
    public var journals: Bool
    public var todos: Bool
    public var facts: Bool
    public var dailySummaries: Bool

    public init(
        journals: Bool = true,
        todos: Bool = true,
        facts: Bool = true,
        dailySummaries: Bool = true
    ) {
        self.journals = journals
        self.todos = todos
        self.facts = facts
        self.dailySummaries = dailySummaries
    }
}

/// Controls how local exports and menu items are handled when a conversation is deleted in Bee.
public enum DeletedItemsPolicy: String, Codable, CaseIterable, Sendable {
    case keepLocally = "keepLocally"
    case archiveAndHide = "archiveAndHide"
    case moveToTrash = "moveToTrash"

    public var displayName: String {
        switch self {
        case .keepLocally: return "Keep in Bee Exports (Default)"
        case .archiveAndHide: return "Archive & Hide from Menu"
        case .moveToTrash: return "Move to macOS Trash"
        }
    }

    public var helperText: String {
        switch self {
        case .keepLocally:
            return "Backup-safe default: local files and menu items are never removed when deleted in Bee."
        case .archiveAndHide:
            return "Hides deleted items from the menu bar and moves their files to ~/Documents/Bee Exports/_archived/."
        case .moveToTrash:
            return "Removes deleted items from the menu bar and moves their files to the macOS Trash (recoverable)."
        }
    }
}

/// Controls what text is displayed for each conversation row in the menu bar dropdown.
public enum MenuBarDisplayMode: String, Codable, CaseIterable, Sendable {
    case beeDefault = "beeDefault"
    case afmSummary = "afmSummary"
    case dateTimeOnly = "dateTimeOnly"
    case afmKeywords = "afmKeywords"

    public var displayName: String {
        switch self {
        case .beeDefault: return "Bee Transcript / Default"
        case .afmSummary: return "AFM Summary"
        case .dateTimeOnly: return "Date & Time Only"
        case .afmKeywords: return "AFM Keywords"
        }
    }
}

/// Menu bar icon shape (Emoji 🐝 vs. Classic Bee tray icon).
public enum BeeMenuBarIconShape: String, Codable, CaseIterable, Sendable {
    case emoji = "emoji"
    case classic = "classic"

    public var displayName: String {
        switch self {
        case .emoji: return "Emoji Bee (\u{1F41D})"
        case .classic: return "Classic Bee Icon"
        }
    }
}

/// Menu bar icon appearance style.
public enum BeeMenuBarIconStyle: String, Codable, CaseIterable, Sendable {
    case white = "white"
    case emoji = "emoji"
    case yellow = "yellow"
    case statusDynamic = "statusDynamic"

    public var displayName: String {
        switch self {
        case .white: return "White (Monochrome)"
        case .emoji: return "Emoji Colored (\u{1F41D})"
        case .yellow: return "All Yellow"
        case .statusDynamic: return "Dynamic (Changes with Status)"
        }
    }
}

// MARK: - Defensive Entity Decoding Helpers

/// Decodes an identifier that may arrive as either a `String` or an `Int64`.
public struct FlexibleID: Codable, Sendable, Hashable {
    public let value: String

    public init(_ value: String) {
        self.value = value
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let str = try? container.decode(String.self) {
            self.value = str
        } else if let intVal = try? container.decode(Int64.self) {
            self.value = String(intVal)
        } else if let doubleVal = try? container.decode(Double.self) {
            self.value = String(Int64(doubleVal))
        } else {
            throw DecodingError.typeMismatch(
                String.self,
                DecodingError.Context(codingPath: decoder.codingPath, debugDescription: "Expected String or Int64 ID")
            )
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(value)
    }

    public var safeFileId: String {
        value.replacingOccurrences(of: "[^a-zA-Z0-9_-]", with: "_", options: .regularExpression)
    }
}

/// Decodes either a bare JSON array `[T]` or a keyed pagination envelope `{ "<key>": [T], "next_cursor": ... }`.
public struct BeePaginatedResponse<T: Decodable>: Decodable {
    public let items: [T]
    public let nextCursor: String?
    public let nextParamName: String

    private struct DynamicCodingKey: CodingKey {
        var stringValue: String
        var intValue: Int? { nil }
        init?(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { nil }
    }

    public init(from decoder: Decoder) throws {
        if let single = try? decoder.singleValueContainer(),
           let array = try? single.decode([T].self) {
            self.items = array
            self.nextCursor = nil
            self.nextParamName = "cursor"
            return
        }

        let container = try decoder.container(keyedBy: DynamicCodingKey.self)
        let candidateKeys = ["journals", "todos", "facts", "dailies", "daily", "items", "data", "results"]
        var foundItems: [T] = []
        for keyName in candidateKeys {
            if let key = DynamicCodingKey(stringValue: keyName),
               let decoded = try? container.decode([T].self, forKey: key) {
                foundItems = decoded
                break
            }
        }
        self.items = foundItems

        var cursor: String? = nil
        var paramName = "cursor"
        for cursorKeyName in ["next_cursor", "next_page", "nextCursor", "cursor"] {
            if let key = DynamicCodingKey(stringValue: cursorKeyName) {
                if let str = try? container.decode(String.self, forKey: key), !str.isEmpty {
                    cursor = str
                    paramName = (cursorKeyName == "next_page") ? "page" : "cursor"
                    break
                } else if let intVal = try? container.decode(Int64.self, forKey: key) {
                    cursor = String(intVal)
                    paramName = (cursorKeyName == "next_page") ? "page" : "cursor"
                    break
                }
            }
        }
        self.nextCursor = cursor
        self.nextParamName = paramName
    }
}

// MARK: - Bee Entity Models (P1)

/// Represents a Bee Journal / Voice Note (`/v1/journals`).
public struct BeeJournal: Identifiable, Codable, Sendable {
    public let id: FlexibleID
    public let title: String?
    public let text: String?
    public let content: String?
    public let body: String?
    public let summary: String?
    public let created_at: AnyTimestamp?
    public let updated_at: AnyTimestamp?

    public var idString: String { id.value }
    public var displayText: String {
        text ?? content ?? body ?? summary ?? ""
    }
    public var createdDate: Date? {
        created_at?.toDate() ?? updated_at?.toDate()
    }
}

/// Represents a Bee Todo item (`/v1/todos`).
public struct BeeTodo: Identifiable, Codable, Sendable {
    public let id: FlexibleID
    public let text: String?
    public let title: String?
    public let completed: Bool?
    public let is_completed: Bool?
    public let alarm_at: AnyTimestamp?
    public let due_at: AnyTimestamp?
    public let created_at: AnyTimestamp?

    public var idString: String { id.value }
    public var isDone: Bool { completed ?? is_completed ?? false }
    public var displayText: String { text ?? title ?? "Untitled Todo" }
    public var dueDate: Date? { alarm_at?.toDate() ?? due_at?.toDate() }
}

/// Represents a Bee Fact (`/v1/facts`).
public struct BeeFact: Identifiable, Codable, Sendable {
    public let id: FlexibleID
    public let text: String?
    public let fact: String?
    public let content: String?
    public let confirmed: Bool?
    public let is_confirmed: Bool?
    public let created_at: AnyTimestamp?

    public var idString: String { id.value }
    public var isConfirmed: Bool { confirmed ?? is_confirmed ?? false }
    public var displayText: String { text ?? fact ?? content ?? "" }
}

/// Represents a Bee Daily Summary (`/v1/daily`).
public struct BeeDailySummary: Identifiable, Codable, Sendable {
    public let id: FlexibleID
    public let date: String?
    public let day: String?
    public let summary: String?
    public let short_summary: String?
    public let morning_summary: String?
    public let evening_summary: String?
    public let email_summary: String?
    public let text: String?
    public let content: String?
    public let created_at: AnyTimestamp?

    public var idString: String { id.value }
    public var hasAnyContent: Bool {
        let fields = [summary, short_summary, morning_summary, evening_summary, email_summary, text, content]
        return fields.contains { ($0?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false) }
    }
    public var displayText: String {
        if let s = summary, !s.isEmpty { return s }
        if let t = text, !t.isEmpty { return t }
        if let c = content, !c.isEmpty { return c }
        if let ss = short_summary, !ss.isEmpty { return ss }
        return ""
    }
    public var dateLabel: String {
        if let d = date, !d.isEmpty { return String(d.prefix(10)) }
        if let d = day, !d.isEmpty { return String(d.prefix(10)) }
        if let parsed = created_at?.toDate() {
            let df = DateFormatter()
            df.dateFormat = "yyyy-MM-dd"
            return df.string(from: parsed)
        }
        return id.safeFileId
    }
}

// MARK: - Sync Telemetry & Activity Log (Part 2)

/// Severity level for rolling activity log events.
public enum ActivityLevel: String, Codable, Sendable {
    case info
    case success
    case warning
    case error
}

/// A single timestamped event in the rolling in-memory activity log.
public struct BeeActivityEvent: Identifiable, Sendable {
    public let id: UUID
    public let timestamp: Date
    public let level: ActivityLevel
    public let title: String
    public let detail: String

    public init(id: UUID = UUID(), timestamp: Date = Date(), level: ActivityLevel, title: String, detail: String = "") {
        self.id = id
        self.timestamp = timestamp
        self.level = level
        self.title = title
        self.detail = detail
    }
}

/// Structured summary returned by `BeeSyncEngine.sync(fullArchive:onProgress:)`.
public struct BeeSyncReport: Sendable {
    public var newOrUpdatedConversations: Int = 0
    public var archivedOrTrashedCount: Int = 0
    public var journalsCount: Int? = nil
    public var todosCount: Int? = nil
    public var factsCount: Int? = nil
    public var dailiesCount: Int? = nil
    public var warnings: [String] = []
    public var durationSeconds: Double = 0
    public var wasFullArchive: Bool = false

    public init(
        newOrUpdatedConversations: Int = 0,
        archivedOrTrashedCount: Int = 0,
        journalsCount: Int? = nil,
        todosCount: Int? = nil,
        factsCount: Int? = nil,
        dailiesCount: Int? = nil,
        warnings: [String] = [],
        durationSeconds: Double = 0,
        wasFullArchive: Bool = false
    ) {
        self.newOrUpdatedConversations = newOrUpdatedConversations
        self.archivedOrTrashedCount = archivedOrTrashedCount
        self.journalsCount = journalsCount
        self.todosCount = todosCount
        self.factsCount = factsCount
        self.dailiesCount = dailiesCount
        self.warnings = warnings
        self.durationSeconds = durationSeconds
        self.wasFullArchive = wasFullArchive
    }
}
