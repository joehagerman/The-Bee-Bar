//
//  BeeSyncEngine.swift
//  BeeBar
//
//  Background actor responsible for communicating with the Bee API (local proxy or cloud),
//  downloading conversation records and utterances, formatting Markdown and plain-text
//  exports, aligning file creation/modification timestamps with conversation times,
//  and rebuilding the local `metadata.json` index.
//

import Foundation

// MARK: - Connection Test Result

/// Result of verifying connectivity against the Bee API `/v1/me` endpoint.
public struct TestConnectionResult: Sendable {
    public let success: Bool
    public let message: String

    public init(success: Bool, message: String) {
        self.success = success
        self.message = message
    }
}

// MARK: - Synchronization Actor

/// Actor that performs network requests and file export generation off the main thread.
public actor BeeSyncEngine {
    private var config: BeeConfig

    public init(config: BeeConfig) {
        self.config = config
    }

    /// Updates the engine's active configuration.
    public func updateConfig(_ newConfig: BeeConfig) {
        self.config = newConfig
    }

    // MARK: - Connection Verification

    /// Verifies API reachability and authentication via `GET /v1/me`.
    public func testConnection() async -> TestConnectionResult {
        guard let url = URL(string: "\(cleanEndpoint())/v1/me") else {
            return TestConnectionResult(success: false, message: "Invalid endpoint URL")
        }

        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 10
        applyAuthHeader(to: &request)

        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let httpResponse = response as? HTTPURLResponse else {
                return TestConnectionResult(success: false, message: "No HTTP response")
            }

            if httpResponse.statusCode == 200 {
                let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
                let user = json?["user"] as? [String: Any]
                let name = validProfileString(user?["display_name"])
                    ?? validProfileString(user?["full_name"])
                    ?? validProfileString(user?["name"])
                    ?? combinedName(first: user?["first_name"], last: user?["last_name"])
                    ?? validProfileString(user?["username"])
                    ?? validProfileString(user?["email"])
                    ?? validProfileString(json?["display_name"])
                    ?? validProfileString(json?["full_name"])
                    ?? validProfileString(json?["name"])
                    ?? combinedName(first: json?["first_name"], last: json?["last_name"])
                    ?? validProfileString(json?["username"])
                    ?? validProfileString(json?["email"])
                    ?? "Bee Account"
                return TestConnectionResult(success: true, message: "Connected: \(name)")
            } else {
                let errStr = String(data: data, encoding: .utf8) ?? "HTTP \(httpResponse.statusCode)"
                return TestConnectionResult(success: false, message: "Status \(httpResponse.statusCode): \(errStr)")
            }
        } catch {
            return TestConnectionResult(success: false, message: error.localizedDescription)
        }
    }

    // MARK: - Synchronization Pipeline

    /// Fetches conversations from the Bee API, caches new or incomplete records locally,
    /// writes `.json`, `.md`, and `.txt` exports with conversation-matched file dates,
    /// and updates `metadata.json`.
    ///
    /// - Parameter onProgress: Callback reporting human-readable status and progress (`0.0...1.0`).
    /// - Returns: Count of newly downloaded or updated conversations.
    public func sync(fullArchive: Bool = false, onProgress: @Sendable (String, Double) -> Void) async throws -> BeeSyncReport {
        let startTime = Date()
        var report = BeeSyncReport(wasFullArchive: fullArchive)
        ensureDirectories()
        onProgress("Checking Bee API connection...", 0.05)

        var convList: [[String: Any]] = []
        var cursor: String? = nil
        var cursorParamName: String = "cursor"
        var pageCount = 0
        var fetchedCompleteList = false

        repeat {
            pageCount += 1
            onProgress("Fetching conversation list (page \(pageCount))...", 0.08)
            guard var components = URLComponents(string: "\(cleanEndpoint())/v1/conversations") else {
                throw NSError(domain: "BeeBar", code: 1, userInfo: [NSLocalizedDescriptionKey: "Invalid API endpoint"])
            }
            var queryItems: [URLQueryItem] = components.queryItems ?? []
            if fullArchive {
                queryItems.append(URLQueryItem(name: "limit", value: "100"))
            }
            if let c = cursor, !c.isEmpty {
                queryItems.append(URLQueryItem(name: cursorParamName, value: c))
            }
            if !queryItems.isEmpty {
                components.queryItems = queryItems
            }
            guard let url = components.url else {
                throw NSError(domain: "BeeBar", code: 1, userInfo: [NSLocalizedDescriptionKey: "Invalid API endpoint"])
            }

            var request = URLRequest(url: url)
            request.httpMethod = "GET"
            request.timeoutInterval = 30
            applyAuthHeader(to: &request)

            let (data, response) = try await URLSession.shared.data(for: request)
            guard let httpResponse = response as? HTTPURLResponse, httpResponse.statusCode == 200 else {
                let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                throw NSError(domain: "BeeBar", code: 2, userInfo: [NSLocalizedDescriptionKey: "Failed to fetch conversations (HTTP \(status))"])
            }

            guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                throw NSError(domain: "BeeBar", code: 3, userInfo: [NSLocalizedDescriptionKey: "Invalid JSON response"])
            }

            let pageItems = (json["conversations"] as? [[String: Any]]) ?? []
            if pageItems.isEmpty {
                fetchedCompleteList = true
                break
            }
            convList.append(contentsOf: pageItems)

            let (normalizedNext, nextParam) = extractPaginationToken(from: json)
            if normalizedNext == nil || normalizedNext == cursor {
                cursor = nil
                fetchedCompleteList = true
            } else {
                cursor = normalizedNext
                cursorParamName = nextParam
            }
        } while fullArchive && cursor != nil && pageCount < 100

        let total = convList.count
        onProgress("Found \(total) conversations. Updating local cache...", 0.15)

        var newOrUpdatedCount = 0
        var serverActiveIDs = Set<String>()
        let fm = FileManager.default

        for (idx, item) in convList.enumerated() {
            guard let id = item["id"] as? String ?? (item["id"] as? Int).map(String.init) else { continue }
            let safeId = id.replacingOccurrences(of: "[^a-zA-Z0-9_-]", with: "_", options: .regularExpression)
            serverActiveIDs.insert(safeId)
            let jsonPath = (config.storageDir as NSString).appendingPathComponent("conversations/\(safeId).json")
            let mdPath = (config.storageDir as NSString).appendingPathComponent("conversations/\(safeId).md")
            let txtPath = (config.storageDir as NSString).appendingPathComponent("transcripts/\(safeId)_transcript.txt")
            let mdTranscriptPath = (config.storageDir as NSString).appendingPathComponent("transcripts/\(safeId)_transcript.md")

            var fullConv: [String: Any] = item

            let jsonSize = (try? fm.attributesOfItem(atPath: jsonPath)[.size] as? Int) ?? 0
            let fileExists = fm.fileExists(atPath: jsonPath) && jsonSize > 10

            if fileExists {
                var needsWrite = !fm.fileExists(atPath: txtPath) || !fm.fileExists(atPath: mdPath)
                if let cachedData = try? Data(contentsOf: URL(fileURLWithPath: jsonPath)),
                   let cachedJson = try? JSONSerialization.jsonObject(with: cachedData) as? [String: Any] {
                    let cachedConv = (cachedJson["conversation"] as? [String: Any]) ?? cachedJson
                    fullConv = cachedConv

                    // Re-attempt detail fetch once if cached utterances are empty and conversation is < 24h old
                    if extractUtterances(cachedConv).isEmpty {
                        let cachedDate = parseTimestamp(cachedConv["start_time"])
                            ?? parseTimestamp(cachedConv["created_at"])
                            ?? parseTimestamp(cachedConv["timestamp"])
                        if let cd = cachedDate, Date().timeIntervalSince(cd) < 86400 {
                            if let detail = try? await fetchConversationDetail(id: id), !detail.isEmpty {
                                let newUtterances = extractUtterances(detail)
                                let oldSummary = (cachedConv["summary"] as? String) ?? ""
                                let newSummary = (detail["summary"] as? String) ?? ""
                                let summaryChanged = !newSummary.isEmpty && newSummary != oldSummary
                                if !newUtterances.isEmpty || summaryChanged {
                                    fullConv = detail
                                    needsWrite = true
                                    newOrUpdatedCount += 1
                                }
                            }
                        }
                    }
                }
                if !needsWrite {
                    continue
                }
            } else {
                let progress = 0.15 + (Double(idx) / Double(max(1, total))) * 0.75
                onProgress("Downloading transcript (\(idx + 1)/\(total))...", progress)
                if let detail = try? await fetchConversationDetail(id: id), !detail.isEmpty {
                    fullConv = detail
                    newOrUpdatedCount += 1
                } else {
                    report.warnings.append("Conversation \(safeId): failed to fetch full details")
                    continue
                }
            }

            // 1. Save Raw JSON
            if let serialized = try? JSONSerialization.data(withJSONObject: fullConv, options: [.prettyPrinted]) {
                try? serialized.write(to: URL(fileURLWithPath: jsonPath), options: [.atomic])
            }

            // 2. Save Markdown Summary
            let mdContent = formatConversationMarkdown(conv: fullConv, id: safeId)
            try? mdContent.write(to: URL(fileURLWithPath: mdPath), atomically: true, encoding: .utf8)

            // 3. Save Verbatim Transcripts (.txt and .md)
            let txtContent = formatPureTranscriptText(conv: fullConv, id: safeId)
            try? txtContent.write(to: URL(fileURLWithPath: txtPath), atomically: true, encoding: .utf8)

            let mdTrContent = formatPureTranscriptMarkdown(conv: fullConv, id: safeId)
            try? mdTrContent.write(to: URL(fileURLWithPath: mdTranscriptPath), atomically: true, encoding: .utf8)

            // 4. Stamp file creation & modification dates to match the actual conversation timestamp
            let convDate = parseTimestamp(fullConv["start_time"])
                ?? parseTimestamp(fullConv["created_at"])
                ?? parseTimestamp(fullConv["timestamp"])
                ?? Date()
            setFileDate(path: jsonPath, date: convDate)
            setFileDate(path: mdPath, date: convDate)
            setFileDate(path: txtPath, date: convDate)
            setFileDate(path: mdTranscriptPath, date: convDate)
        }

        // P2: Reconcile deleted conversations ONLY on a complete full-archive fetch
        if fullArchive && fetchedCompleteList && !serverActiveIDs.isEmpty && config.deletedItemsPolicy != .keepLocally {
            report.archivedOrTrashedCount = reconcileDeletedConversations(serverActiveIDs: serverActiveIDs, policy: config.deletedItemsPolicy)
        }

        // P1: Sync additional Bee entities (isolated per entity type)
        if config.entitySyncOptions.journals {
            onProgress("Syncing journals...", 0.86)
            do {
                report.journalsCount = try await syncJournals()
            } catch {
                report.warnings.append("Journals: \(error.localizedDescription)")
            }
        }
        if config.entitySyncOptions.todos {
            onProgress("Syncing todos...", 0.89)
            do {
                report.todosCount = try await syncTodos()
            } catch {
                report.warnings.append("Todos: \(error.localizedDescription)")
            }
        }
        if config.entitySyncOptions.facts {
            onProgress("Syncing facts...", 0.92)
            do {
                report.factsCount = try await syncFacts()
            } catch {
                report.warnings.append("Facts: \(error.localizedDescription)")
            }
        }
        if config.entitySyncOptions.dailySummaries {
            onProgress("Syncing daily summaries...", 0.94)
            do {
                report.dailiesCount = try await syncDailySummaries()
            } catch {
                report.warnings.append("Daily Summaries: \(error.localizedDescription)")
            }
        }

        let forceRebuild = (newOrUpdatedCount > 0 || report.archivedOrTrashedCount > 0)
        onProgress("Updating local index...", 0.96)
        updateLocalMetadata(forceRebuild: forceRebuild)

        report.newOrUpdatedConversations = newOrUpdatedCount
        report.durationSeconds = Date().timeIntervalSince(startTime)
        onProgress("Sync complete!", 1.0)
        return report
    }

    // MARK: - API Networking Helpers

    /// Fetches the full conversation record (including transcriptions/utterances) for a given conversation ID.
    private func fetchConversationDetail(id: String) async throws -> [String: Any] {
        guard let url = URL(string: "\(cleanEndpoint())/v1/conversations/\(id)") else {
            throw NSError(domain: "BeeBar", code: 4, userInfo: [NSLocalizedDescriptionKey: "Invalid detail URL"])
        }

        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 20
        applyAuthHeader(to: &request)

        let (data, response) = try await URLSession.shared.data(for: request)
        if let httpResponse = response as? HTTPURLResponse, httpResponse.statusCode == 200,
           let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            return (json["conversation"] as? [String: Any]) ?? json
        }
        return [:]
    }

    /// Normalizes the configured endpoint URL by removing any trailing slash.
    private func cleanEndpoint() -> String {
        var ep = config.endpoint.trimmingCharacters(in: .whitespacesAndNewlines)
        if ep.hasSuffix("/") { ep = String(ep.dropLast()) }
        return ep
    }

    /// Applies the Bearer token only for non-proxy endpoints so a saved Cloud token is preserved when using Local Proxy.
    private func applyAuthHeader(to request: inout URLRequest) {
        if !BeeConfig.isLocalProxyEndpoint(cleanEndpoint()) && !config.token.isEmpty {
            request.setValue("Bearer \(config.token)", forHTTPHeaderField: "Authorization")
        }
    }

    /// Extracts pagination token and query parameter name (`page` for `next_page`, `cursor` otherwise).
    private func extractPaginationToken(from json: [String: Any]) -> (String?, String) {
        if let token = stringToken(from: json["next_page"]) {
            return (token, "page")
        }
        for key in ["next_cursor", "nextCursor", "cursor"] {
            if let token = stringToken(from: json[key]) {
                return (token, "cursor")
            }
        }
        return (nil, "cursor")
    }

    private func stringToken(from value: Any?) -> String? {
        guard let value = value else { return nil }
        if let s = value as? String {
            return s.isEmpty ? nil : s
        }
        if let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() {
            return n.stringValue
        }
        if let i = value as? Int {
            return String(i)
        }
        return nil
    }

    // MARK: - Local Metadata Index Builder

    /// Scans `<storageDir>/conversations/*.json`, enforces file timestamps, classifies topics,
    /// and writes the sorted conversation index to `<storageDir>/metadata.json`.
    private func updateLocalMetadata(forceRebuild: Bool = true) {
        let convDir = (config.storageDir as NSString).appendingPathComponent("conversations")
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(atPath: convDir) else { return }
        let jsonFiles = files.filter { $0.hasSuffix(".json") }

        let metaURL = URL(fileURLWithPath: (config.storageDir as NSString).appendingPathComponent("metadata.json"))
        if !forceRebuild,
           let existingData = try? Data(contentsOf: metaURL),
           var metaDict = try? JSONSerialization.jsonObject(with: existingData) as? [String: Any],
           let existingConvs = metaDict["conversations"] as? [[String: Any]],
           existingConvs.count == jsonFiles.count {
            metaDict["lastSyncedAt"] = Date().timeIntervalSince1970 * 1000
            if let outData = try? JSONSerialization.data(withJSONObject: metaDict, options: [.prettyPrinted]) {
                try? outData.write(to: metaURL, options: [.atomic])
            }
            return
        }

        var items: [[String: Any]] = []

        for f in jsonFiles {
            let fullPath = (convDir as NSString).appendingPathComponent(f)
            guard let data = try? Data(contentsOf: URL(fileURLWithPath: fullPath)),
                  let raw = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }

            let c = (raw["conversation"] as? [String: Any]) ?? raw
            let safeId = f.replacingOccurrences(of: ".json", with: "")

            let title = (c["short_summary"] as? String) ?? (c["title"] as? String) ?? "Conversation \(safeId)"
            let createdAt = c["start_time"] ?? c["created_at"] ?? c["timestamp"]
            let summary = (c["summary"] as? String) ?? (c["short_summary"] as? String) ?? ""
            let snippet = String(summary.replacingOccurrences(of: "\n", with: " ").prefix(200))

            if let date = parseTimestamp(createdAt) {
                let mdPath = (convDir as NSString).appendingPathComponent("\(safeId).md")
                let transcriptsDir = (config.storageDir as NSString).appendingPathComponent("transcripts")
                let txtPath = (transcriptsDir as NSString).appendingPathComponent("\(safeId)_transcript.txt")
                let mdTrPath = (transcriptsDir as NSString).appendingPathComponent("\(safeId)_transcript.md")
                setFileDate(path: fullPath, date: date)
                setFileDate(path: mdPath, date: date)
                setFileDate(path: txtPath, date: date)
                setFileDate(path: mdTrPath, date: date)
            }

            let utterances = extractUtterances(c)
            let (tags, keywords) = classify(title: title, summary: summary)

            var dict: [String: Any] = [
                "id": safeId,
                "title": title,
                "summarySnippet": snippet,
                "utteranceCount": utterances.count,
                "tags": tags,
                "keywords": keywords
            ]
            if let ca = createdAt { dict["created_at"] = ca }
            if let dur = c["duration_ms"] as? Double { dict["duration_ms"] = dur }
            if let loc = (c["primary_location"] as? [String: Any])?["address"] as? String {
                dict["location"] = loc
            }

            items.append(dict)
        }

        // Sort newest conversations first
        items.sort { a, b in
            let aTime = parseTimestamp(a["created_at"])?.timeIntervalSince1970 ?? 0
            let bTime = parseTimestamp(b["created_at"])?.timeIntervalSince1970 ?? 0
            return aTime > bTime
        }

        var metaDict: [String: Any] = [:]
        var existingKeywordsById: [String: String] = [:]
        if let existingData = try? Data(contentsOf: metaURL),
           let existing = try? JSONSerialization.jsonObject(with: existingData) as? [String: Any] {
            metaDict = existing
            if let existingConvs = existing["conversations"] as? [[String: Any]] {
                for conv in existingConvs {
                    if let cid = conv["id"] as? String,
                       let kw = conv["afmKeywords"] as? String,
                       !kw.isEmpty {
                        existingKeywordsById[cid] = kw
                    }
                }
            }
        }

        let mergedItems: [[String: Any]] = items.map { item in
            var copy = item
            if let cid = copy["id"] as? String, let kw = existingKeywordsById[cid] {
                copy["afmKeywords"] = kw
            }
            return copy
        }

        metaDict["lastSyncedAt"] = Date().timeIntervalSince1970 * 1000
        metaDict["conversations"] = mergedItems

        if let outData = try? JSONSerialization.data(withJSONObject: metaDict, options: [.prettyPrinted]) {
            try? outData.write(to: metaURL, options: [.atomic])
        }
    }

    // MARK: - Markdown & Transcript Formatting

    /// Extracts utterance dictionaries from either top-level `utterances` or nested `transcriptions`.
    private func extractUtterances(_ conv: [String: Any]) -> [[String: Any]] {
        if let direct = conv["utterances"] as? [[String: Any]], !direct.isEmpty {
            return direct
        }
        if let transcriptions = conv["transcriptions"] as? [[String: Any]] {
            var all: [[String: Any]] = []
            for t in transcriptions {
                if let u = t["utterances"] as? [[String: Any]] {
                    all.append(contentsOf: u)
                }
            }
            return all
        }
        return []
    }

    /// Formats a complete Markdown document containing frontmatter, executive summary, and audio transcript.
    private func formatConversationMarkdown(conv: [String: Any], id: String) -> String {
        let title = (conv["short_summary"] as? String) ?? (conv["title"] as? String) ?? "Conversation \(id)"
        let summary = (conv["summary"] as? String) ?? (conv["short_summary"] as? String) ?? "No summary available."
        let utterances = extractUtterances(conv)

        var md = """
        ---
        id: "\(id)"
        title: "\(title.replacingOccurrences(of: "\"", with: "\\\""))"
        type: conversation
        source: bee.computer
        ---

        # \(title)

        - **ID:** `\(id)`
        - **Utterances:** \(utterances.count)

        ## Executive Summary
        \(summary)

        """

        if !utterances.isEmpty {
            md += "\n## Audio Transcript\n\n"
            for u in utterances {
                let speaker = (u["speaker"] as? String) ?? "Speaker"
                let text = (u["text"] as? String) ?? ""
                md += "**\(speaker)**: \(text)\n\n"
            }
        }
        return md
    }

    /// Formats a clean plain-text verbatim transcript (`transcripts/<id>_transcript.txt`).
    private func formatPureTranscriptText(conv: [String: Any], id: String) -> String {
        let title = (conv["short_summary"] as? String) ?? (conv["title"] as? String) ?? "Conversation \(id)"
        let utterances = extractUtterances(conv)

        var out = "================================================================================\n"
        out += "TRANSCRIPT: \(title)\n"
        out += "ID: \(id)\n"
        out += "Total Utterances: \(utterances.count)\n"
        out += "================================================================================\n\n"

        if utterances.isEmpty {
            out += "[No verbatim utterances captured for this session]\n"
            return out
        }

        for u in utterances {
            let speaker = (u["speaker"] as? String) ?? "Unknown"
            let text = (u["text"] as? String) ?? ""
            out += "\(speaker): \(text)\n\n"
        }
        return out
    }

    /// Formats a Markdown verbatim transcript (`transcripts/<id>_transcript.md`).
    private func formatPureTranscriptMarkdown(conv: [String: Any], id: String) -> String {
        let title = (conv["short_summary"] as? String) ?? (conv["title"] as? String) ?? "Conversation \(id)"
        let utterances = extractUtterances(conv)

        var md = """
        ---
        id: "\(id)"
        title: "Transcript: \(title.replacingOccurrences(of: "\"", with: "\\\""))"
        type: transcript
        ---

        # Transcript: \(title)

        """

        for u in utterances {
            let speaker = (u["speaker"] as? String) ?? "Unknown"
            let text = (u["text"] as? String) ?? ""
            md += "> **\(speaker)**: \(text)\n\n"
        }
        return md
    }

    // MARK: - Automatic Topic Classification

    /// Assigns topical category tags and keywords based on conversation title and summary content.
    private func classify(title: String, summary: String) -> ([String], [String]) {
        let text = (title + " " + summary).lowercased()
        var tags: [String] = []
        var keywords: [String] = []

        if text.contains("meeting") || text.contains("sync") || text.contains("standup") || text.contains("call") {
            tags.append("Meetings"); keywords.append("Meetings")
        }
        if text.contains("project") || text.contains("roadmap") || text.contains("milestone") || text.contains("sprint") {
            tags.append("Work & Projects"); keywords.append("Projects")
        }
        if text.contains("doctor") || text.contains("dentist") || text.contains("health") || text.contains("workout") || text.contains("medical") {
            tags.append("Health"); keywords.append("Health")
        }
        if text.contains("budget") || text.contains("invoice") || text.contains("tax") || text.contains("bank") || text.contains("finance") {
            tags.append("Finance"); keywords.append("Finance")
        }
        if text.contains("flight") || text.contains("hotel") || text.contains("trip") || text.contains("travel") {
            tags.append("Travel"); keywords.append("Travel")
        }
        if text.contains("family") || text.contains("personal") || text.contains("dinner") || text.contains("home") {
            tags.append("Family & Personal"); keywords.append("Personal")
        }
        if tags.isEmpty { tags.append("General") }
        return (tags, keywords)
    }

    // MARK: - File System & Timestamp Utilities

    /// Ensures all required export subdirectories exist inside `config.storageDir`.
    private func ensureDirectories() {
        let fm = FileManager.default
        let dirs = ["conversations", "transcripts", "daily", "todos", "facts", "journals"]
        for d in dirs {
            let p = (config.storageDir as NSString).appendingPathComponent(d)
            if !fm.fileExists(atPath: p) {
                try? fm.createDirectory(atPath: p, withIntermediateDirectories: true)
            }
        }
    }

    /// Parses numeric epoch timestamps (seconds or milliseconds) or ISO-8601 date strings.
    private func parseTimestamp(_ raw: Any?) -> Date? {
        guard let raw = raw else { return nil }
        if let d = raw as? Double {
            return Date(timeIntervalSince1970: d > 1e11 ? d / 1000.0 : d)
        }
        if let i = raw as? Int {
            let d = Double(i)
            return Date(timeIntervalSince1970: d > 1e11 ? d / 1000.0 : d)
        }
        if let s = raw as? String {
            if let d = Double(s) {
                return Date(timeIntervalSince1970: d > 1e11 ? d / 1000.0 : d)
            }
            let iso = ISO8601DateFormatter()
            iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            if let date = iso.date(from: s) { return date }
            iso.formatOptions = [.withInternetDateTime]
            return iso.date(from: s)
        }
        return nil
    }

    /// Sets both the creation date and modification date of a file on disk to match the conversation time,
    /// skipping the write when existing timestamps are already within 2.0 seconds to avoid iCloud/Obsidian churn.
    private func setFileDate(path: String, date: Date) {
        let fm = FileManager.default
        if let attrs = try? fm.attributesOfItem(atPath: path),
           let existingMod = attrs[.modificationDate] as? Date,
           let existingCreate = attrs[.creationDate] as? Date,
           abs(existingMod.timeIntervalSince(date)) < 2.0,
           abs(existingCreate.timeIntervalSince(date)) < 2.0 {
            return
        }
        try? fm.setAttributes([
            .creationDate: date,
            .modificationDate: date
        ], ofItemAtPath: path)
    }

    // MARK: - P2: Deleted-Conversation Reconciliation

    @discardableResult
    private func reconcileDeletedConversations(serverActiveIDs: Set<String>, policy: DeletedItemsPolicy) -> Int {
        guard policy != .keepLocally else { return 0 }
        let fm = FileManager.default
        let convDir = (config.storageDir as NSString).appendingPathComponent("conversations")
        guard let files = try? fm.contentsOfDirectory(atPath: convDir) else { return 0 }

        var localCachedIDs = Set<String>()
        for f in files where f.hasSuffix(".json") {
            let safeId = f.replacingOccurrences(of: ".json", with: "")
            localCachedIDs.insert(safeId)
        }

        let deletedIDs = localCachedIDs.subtracting(serverActiveIDs)
        guard !deletedIDs.isEmpty else { return 0 }

        let archiveDir = (config.storageDir as NSString).appendingPathComponent("_archived")
        if policy == .archiveAndHide && !fm.fileExists(atPath: archiveDir) {
            try? fm.createDirectory(atPath: archiveDir, withIntermediateDirectories: true)
        }

        var reconciledCount = 0
        for id in deletedIDs {
            let candidatePaths = [
                (config.storageDir as NSString).appendingPathComponent("conversations/\(id).md"),
                (config.storageDir as NSString).appendingPathComponent("conversations/\(id).json"),
                (config.storageDir as NSString).appendingPathComponent("conversations/\(id)_afm_brief.md"),
                (config.storageDir as NSString).appendingPathComponent("transcripts/\(id)_transcript.txt"),
                (config.storageDir as NSString).appendingPathComponent("transcripts/\(id)_transcript.md")
            ]

            var touched = false
            for path in candidatePaths where fm.fileExists(atPath: path) {
                let srcURL = URL(fileURLWithPath: path)
                switch policy {
                case .keepLocally:
                    break
                case .archiveAndHide:
                    let destURL = URL(fileURLWithPath: (archiveDir as NSString).appendingPathComponent(srcURL.lastPathComponent))
                    if fm.fileExists(atPath: destURL.path) {
                        try? fm.removeItem(at: destURL)
                    }
                    try? fm.moveItem(at: srcURL, to: destURL)
                    touched = true
                case .moveToTrash:
                    try? fm.trashItem(at: srcURL, resultingItemURL: nil)
                    touched = true
                }
            }
            if touched { reconciledCount += 1 }
        }
        return reconciledCount
    }

    // MARK: - P1: Additional Entity Syncers

    private func fetchPaginatedEntities<T: Decodable>(path: String) async throws -> [T] {
        var allItems: [T] = []
        var cursor: String? = nil
        var paramName: String = "cursor"
        var pageCount = 0

        repeat {
            pageCount += 1
            guard var components = URLComponents(string: "\(cleanEndpoint())\(path)") else {
                throw NSError(domain: "BeeBar", code: 10, userInfo: [NSLocalizedDescriptionKey: "Invalid URL: \(path)"])
            }
            if let c = cursor, !c.isEmpty {
                var items = components.queryItems ?? []
                items.append(URLQueryItem(name: paramName, value: c))
                components.queryItems = items
            }

            guard let url = components.url else {
                throw NSError(domain: "BeeBar", code: 10, userInfo: [NSLocalizedDescriptionKey: "Invalid URL: \(path)"])
            }

            var request = URLRequest(url: url)
            request.httpMethod = "GET"
            request.timeoutInterval = 30
            applyAuthHeader(to: &request)

            let (data, response) = try await URLSession.shared.data(for: request)
            guard let httpResponse = response as? HTTPURLResponse, httpResponse.statusCode == 200 else {
                let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                throw NSError(domain: "BeeBar", code: 11, userInfo: [NSLocalizedDescriptionKey: "HTTP \(status) for \(path)"])
            }

            let decoded = try JSONDecoder().decode(BeePaginatedResponse<T>.self, from: data)
            if decoded.items.isEmpty {
                break
            }
            allItems.append(contentsOf: decoded.items)
            if decoded.nextCursor == cursor {
                break
            }
            cursor = decoded.nextCursor
            paramName = decoded.nextParamName
        } while cursor != nil && pageCount < 50

        return allItems
    }

    private func fetchEntityDetail<T: Decodable>(path: String, wrapperKeys: [String]) async -> T? {
        guard let url = URL(string: "\(cleanEndpoint())\(path)") else { return nil }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 20
        applyAuthHeader(to: &request)
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              let httpResponse = response as? HTTPURLResponse, httpResponse.statusCode == 200 else {
            return nil
        }
        if let direct = try? JSONDecoder().decode(T.self, from: data) {
            return direct
        }
        if let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            for key in wrapperKeys {
                if let sub = dict[key],
                   let subData = try? JSONSerialization.data(withJSONObject: sub),
                   let decoded = try? JSONDecoder().decode(T.self, from: subData) {
                    return decoded
                }
            }
        }
        return nil
    }

    private func syncJournals() async throws -> Int {
        let journals: [BeeJournal] = try await fetchPaginatedEntities(path: "/v1/journals")
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]

        for var journal in journals {
            let safeId = journal.id.safeFileId
            let jsonPath = (config.storageDir as NSString).appendingPathComponent("journals/journal_\(safeId).json")
            let mdPath = (config.storageDir as NSString).appendingPathComponent("journals/journal_\(safeId).md")

            if journal.displayText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                let cachedExists = FileManager.default.fileExists(atPath: jsonPath)
                    && ((try? FileManager.default.attributesOfItem(atPath: jsonPath)[.size] as? Int) ?? 0) > 10
                if cachedExists {
                    continue
                }
                if let hydrated: BeeJournal = await fetchEntityDetail(path: "/v1/journals/\(journal.idString)", wrapperKeys: ["journal", "data"]) {
                    journal = hydrated
                }
            }

            if let jsonData = try? encoder.encode(journal) {
                writeIfChanged(jsonData, to: URL(fileURLWithPath: jsonPath))
            }

            let title = (journal.title?.isEmpty == false) ? journal.title! : "Journal \(safeId)"
            var md = "# \(title)\n\n"
            if let date = journal.createdDate {
                md += "**Date:** \(DateFormatter.localizedString(from: date, dateStyle: .medium, timeStyle: .short))\n\n"
            }
            md += journal.displayText.isEmpty ? "_No content._\n" : "\(journal.displayText)\n"
            if let mdData = md.data(using: .utf8) {
                writeIfChanged(mdData, to: URL(fileURLWithPath: mdPath))
            }

            if let date = journal.createdDate {
                setFileDate(path: jsonPath, date: date)
                setFileDate(path: mdPath, date: date)
            }
        }
        return journals.count
    }

    private func syncTodos() async throws -> Int {
        let todos: [BeeTodo] = try await fetchPaginatedEntities(path: "/v1/todos")
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]

        let jsonPath = (config.storageDir as NSString).appendingPathComponent("todos/todos.json")
        let mdPath = (config.storageDir as NSString).appendingPathComponent("todos/todos.md")

        if let jsonData = try? encoder.encode(todos) {
            writeIfChanged(jsonData, to: URL(fileURLWithPath: jsonPath))
        }

        let openTodos = todos.filter { !$0.isDone }
        let completedTodos = todos.filter { $0.isDone }

        let df = DateFormatter()
        df.dateStyle = .medium
        df.timeStyle = .short

        var md = "# Bee Todos\n\n## Open\n\n"
        if openTodos.isEmpty {
            md += "_No open todos._\n"
        } else {
            for t in openTodos {
                let dueSuffix = t.dueDate.map { " *(Due: \(df.string(from: $0)))*" } ?? ""
                md += "- [ ] \(t.displayText)\(dueSuffix)\n"
            }
        }

        md += "\n## Completed\n\n"
        if completedTodos.isEmpty {
            md += "_No completed todos._\n"
        } else {
            for t in completedTodos {
                let dueSuffix = t.dueDate.map { " *(Due: \(df.string(from: $0)))*" } ?? ""
                md += "- [x] \(t.displayText)\(dueSuffix)\n"
            }
        }

        if let mdData = md.data(using: .utf8) {
            writeIfChanged(mdData, to: URL(fileURLWithPath: mdPath))
        }
        return todos.count
    }

    private func syncFacts() async throws -> Int {
        let facts: [BeeFact] = try await fetchPaginatedEntities(path: "/v1/facts")
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]

        let jsonPath = (config.storageDir as NSString).appendingPathComponent("facts/facts.json")
        let mdPath = (config.storageDir as NSString).appendingPathComponent("facts/facts.md")

        if let jsonData = try? encoder.encode(facts) {
            writeIfChanged(jsonData, to: URL(fileURLWithPath: jsonPath))
        }

        let confirmed = facts.filter { $0.isConfirmed }
        let unconfirmed = facts.filter { !$0.isConfirmed }

        var md = "# Bee Facts\n\n## Confirmed\n\n"
        if confirmed.isEmpty {
            md += "_No confirmed facts._\n"
        } else {
            for f in confirmed where !f.displayText.isEmpty {
                md += "- \(f.displayText)\n"
            }
        }

        md += "\n## Unconfirmed\n\n"
        if unconfirmed.isEmpty {
            md += "_No unconfirmed facts._\n"
        } else {
            for f in unconfirmed where !f.displayText.isEmpty {
                md += "- \(f.displayText)\n"
            }
        }

        if let mdData = md.data(using: .utf8) {
            writeIfChanged(mdData, to: URL(fileURLWithPath: mdPath))
        }
        return facts.count
    }

    private func syncDailySummaries() async throws -> Int {
        let dailies: [BeeDailySummary] = try await fetchPaginatedEntities(path: "/v1/daily")
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]

        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd"

        for var daily in dailies {
            let dateLabel = daily.dateLabel
            let jsonPath = (config.storageDir as NSString).appendingPathComponent("daily/daily_\(dateLabel).json")
            let mdPath = (config.storageDir as NSString).appendingPathComponent("daily/daily_\(dateLabel).md")

            if !daily.hasAnyContent {
                let cachedExists = FileManager.default.fileExists(atPath: jsonPath)
                    && ((try? FileManager.default.attributesOfItem(atPath: jsonPath)[.size] as? Int) ?? 0) > 10
                if cachedExists {
                    continue
                }
                if let hydrated: BeeDailySummary = await fetchEntityDetail(path: "/v1/daily/\(daily.idString)", wrapperKeys: ["daily", "data"]) {
                    daily = hydrated
                }
            }

            if let jsonData = try? encoder.encode(daily) {
                writeIfChanged(jsonData, to: URL(fileURLWithPath: jsonPath))
            }

            var md = "# Daily Summary — \(dateLabel)\n\n"
            var sections: [String] = []
            if let ss = daily.short_summary, !ss.isEmpty {
                sections.append("## Overview\n\n\(ss)")
            }
            if let s = daily.summary, !s.isEmpty, s != daily.short_summary {
                sections.append("## Summary\n\n\(s)")
            }
            if let ms = daily.morning_summary, !ms.isEmpty {
                sections.append("## Morning\n\n\(ms)")
            }
            if let es = daily.evening_summary, !es.isEmpty {
                sections.append("## Evening\n\n\(es)")
            }
            if let ems = daily.email_summary, !ems.isEmpty {
                sections.append("## Email Digest\n\n\(ems)")
            }
            if sections.isEmpty {
                md += daily.displayText.isEmpty ? "_No summary available._\n" : "\(daily.displayText)\n"
            } else {
                md += sections.joined(separator: "\n\n") + "\n"
            }
            if let mdData = md.data(using: .utf8) {
                writeIfChanged(mdData, to: URL(fileURLWithPath: mdPath))
            }

            if let fileDate = daily.created_at?.toDate() ?? df.date(from: dateLabel) {
                setFileDate(path: jsonPath, date: fileDate)
                setFileDate(path: mdPath, date: fileDate)
            }
        }
        return dailies.count
    }

    private func validProfileString(_ value: Any?) -> String? {
        guard let str = value as? String else { return nil }
        let trimmed = str.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let lower = trimmed.lowercased()
        if ["none", "null", "nil", "n/a", "unknown"].contains(lower) {
            return nil
        }
        return trimmed
    }

    private func combinedName(first: Any?, last: Any?) -> String? {
        let parts = [validProfileString(first), validProfileString(last)].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }

    private func writeIfChanged(_ data: Data, to url: URL) {
        if let existing = try? Data(contentsOf: url), existing == data {
            return
        }
        try? data.write(to: url, options: [.atomic])
    }
}
