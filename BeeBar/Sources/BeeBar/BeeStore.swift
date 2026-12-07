//
//  BeeStore.swift
//  BeeBar
//
//  Central @MainActor state container coordinating configuration, local metadata indexing,
//  background synchronization scheduling, and Finder file system operations.
//

import Foundation
import AppKit
import Combine
import IOKit.ps

/// Local export counts surfaced in the menu bar dashboard.
public struct LocalExportStats: Sendable {
    public var conversations: Int = 0
    public var journals: Int = 0
    public var todos: Int = 0
    public var facts: Int = 0
    public var dailies: Int = 0
}

/// Observable application state store for BeeBar.
@MainActor
public final class BeeStore: ObservableObject {
    public static let shared = BeeStore()

    // MARK: - Published State

    @Published public var config: BeeConfig
    @Published public var conversations: [BeeConversationItem] = []
    @Published public var isSyncing: Bool = false
    @Published public var syncMessage: String = ""
    @Published public var syncProgress: Double = 0.0
    @Published public var isConnected: Bool = false
    @Published public var connectionDetails: String = "Connecting..."
    @Published public var lastSyncTimeText: String = "Never"
    @Published public var showingSettings: Bool = false
    @Published public var lastSyncError: String? = nil
    @Published public var lastVerifiedAt: Date? = nil
    @Published public var exportStats: LocalExportStats = LocalExportStats()
    @Published public var lastSyncReport: BeeSyncReport? = nil
    @Published public var activityLog: [BeeActivityEvent] = []
    @Published public var nextScheduledSyncDate: Date? = nil
    @Published public var isGeneratingSummary: Bool = false {
        didSet {
            guard oldValue != isGeneratingSummary else { return }
            if isGeneratingSummary && isAutoSummarizingBatch {
                wasBatchPreemptedByManual = true
                stopAutoAFMBatch()
            } else if !isGeneratingSummary && wasBatchPreemptedByManual && config.autoSummarizeWithAFM && !isAutoSummarizingBatch {
                wasBatchPreemptedByManual = false
                startAutoAFMBatch()
            }
        }
    }
    @Published public var afmBriefConversationIDs: Set<String> = []
    @Published public var isAutoSummarizingBatch: Bool = false
    @Published public var batchSummaryCompletedCount: Int = 0
    @Published public var batchSummaryTotalCount: Int = 0
    @Published public var batchSummaryCurrentTitle: String = ""
    @Published public var batchPauseReason: String? = nil

    // MARK: - Private Properties

    private let syncEngine: BeeSyncEngine
    private var syncTimer: Timer?
    private var batchSummaryTask: Task<Void, Never>?
    private var keywordBackfillTask: Task<Void, Never>?
    private var activeBatchSessionID = UUID()
    private var wasBatchPreemptedByManual = false
    private var powerObserver: NSObjectProtocol?

    // MARK: - Initialization

    private init() {
        let loadedConfig = ConfigManager.shared.load()
        self.config = loadedConfig
        self.syncEngine = BeeSyncEngine(config: loadedConfig)

        loadLocalData()
        setupTimer()

        let hasCredentialsOrProxy = BeeConfig.isLocalProxyEndpoint(loadedConfig.endpoint) || !loadedConfig.token.isEmpty
        if loadedConfig.hasCompletedOnboarding && hasCredentialsOrProxy {
            Task {
                let res = await checkConnection()
                if res.success {
                    await performSync()
                }
            }
        } else {
            self.isConnected = false
            self.connectionDetails = "Needs Setup"
        }

        if loadedConfig.autoSummarizeWithAFM {
            Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                self?.startAutoAFMBatch()
            }
        }

        powerObserver = NotificationCenter.default.addObserver(
            forName: Notification.Name.NSProcessInfoPowerStateDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.handlePowerStateChange()
            }
        }
    }

    // MARK: - Configuration & Local Cache

    /// Updates the active configuration asynchronously, normalizing paths and awaiting engine update before verifying.
    public func applyConfig(_ newConfig: BeeConfig, verifyConnection: Bool = true) async {
        var normalized = newConfig
        normalized.storageDir = (newConfig.storageDir as NSString).expandingTildeInPath
        self.config = normalized
        ConfigManager.shared.save(normalized)
        setupTimer()
        loadLocalData()
        if normalized.menuBarDisplayMode == .afmKeywords {
            backfillMissingAFMKeywords()
        }
        await syncEngine.updateConfig(normalized)
        if verifyConnection {
            await checkConnection()
        }
    }

    /// Updates the active configuration, persists it to disk, and restarts the background sync schedule.
    public func updateConfig(_ newConfig: BeeConfig) {
        Task {
            await applyConfig(newConfig, verifyConnection: true)
        }
    }

    /// Lightweight synchronous update for menu bar icon style without restarting timers or re-verifying connection.
    public func setMenuBarIconStyle(_ style: BeeMenuBarIconStyle) {
        self.config.menuBarIconStyle = style
        ConfigManager.shared.save(self.config)
    }

    /// Lightweight synchronous update for menu bar icon shape without restarting timers or re-verifying connection.
    public func setMenuBarIconShape(_ shape: BeeMenuBarIconShape) {
        self.config.menuBarIconShape = shape
        ConfigManager.shared.save(self.config)
    }

    /// Lightweight synchronous update for menu bar conversation row display mode.
    public func setMenuBarDisplayMode(_ mode: MenuBarDisplayMode) {
        self.config.menuBarDisplayMode = mode
        ConfigManager.shared.save(self.config)
        if mode == .afmKeywords {
            backfillMissingAFMKeywords()
        }
    }

    /// Reads `<storageDir>/metadata.json` and updates the in-memory `conversations` array.
    public func loadLocalData() {
        let metaPath = (config.storageDir as NSString).appendingPathComponent("metadata.json")
        guard FileManager.default.fileExists(atPath: metaPath),
              let data = try? Data(contentsOf: URL(fileURLWithPath: metaPath)) else {
            self.conversations = []
            self.lastSyncTimeText = "Never"
            refreshExportStats()
            return
        }

        do {
            let meta = try JSONDecoder().decode(BeeMetadata.self, from: data)
            if let list = meta.conversations {
                self.conversations = list
            }
            if let last = meta.lastSyncedAt {
                let date = Date(timeIntervalSince1970: last / 1000)
                self.lastSyncTimeText = Self.formatSyncTimestamp(date)
            }
            refreshExportStats()
        } catch {
            print("Failed to decode metadata.json: \(error)")
        }
    }

    // MARK: - Synchronization & Connectivity

    /// Checks connectivity against the configured Bee API endpoint (`GET /v1/me`).
    @discardableResult
    public func checkConnection() async -> TestConnectionResult {
        let result = await syncEngine.testConnection()
        self.isConnected = result.success
        self.connectionDetails = result.message
        self.lastVerifiedAt = Date()
        return result
    }

    /// Counts exported local files across all entity directories.
    public func refreshExportStats() {
        let fm = FileManager.default
        let base = config.storageDir as NSString
        let countFiles: (String, String) -> Int = { subdir, ext in
            let dir = base.appendingPathComponent(subdir)
            let files = (try? fm.contentsOfDirectory(atPath: dir)) ?? []
            return files.filter { $0.hasSuffix(ext) }.count
        }

        let convFiles = (try? fm.contentsOfDirectory(atPath: base.appendingPathComponent("conversations"))) ?? []
        var briefIDs = Set<String>()
        for f in convFiles where f.hasSuffix("_afm_brief.md") {
            briefIDs.insert(String(f.dropLast("_afm_brief.md".count)))
        }
        self.afmBriefConversationIDs = briefIDs

        var stats = LocalExportStats()
        stats.conversations = conversations.count
        stats.journals = countFiles("journals", ".md")
        stats.dailies = countFiles("daily", ".md")

        let todosPath = base.appendingPathComponent("todos/todos.json")
        if let data = try? Data(contentsOf: URL(fileURLWithPath: todosPath)),
           let arr = try? JSONSerialization.jsonObject(with: data) as? [Any] {
            stats.todos = arr.count
        }

        let factsPath = base.appendingPathComponent("facts/facts.json")
        if let data = try? Data(contentsOf: URL(fileURLWithPath: factsPath)),
           let arr = try? JSONSerialization.jsonObject(with: data) as? [Any] {
            stats.facts = arr.count
        }
        self.exportStats = stats
    }

    /// Runs a sync against the Bee API and refreshes local conversation data.
    @discardableResult
    public func performSync(fullArchive: Bool = false) async -> Bool {
        guard !isSyncing else { return false }
        self.isSyncing = true
        self.syncProgress = 0.0
        self.lastSyncError = nil
        self.syncMessage = fullArchive ? "Starting full archive sync..." : "Starting sync..."

        do {
            let report = try await syncEngine.sync(fullArchive: fullArchive) { [weak self] message, progress in
                Task { @MainActor [weak self] in
                    self?.syncMessage = message
                    self?.syncProgress = progress
                }
            }

            self.lastSyncReport = report
            self.loadLocalData()
            self.lastSyncTimeText = Self.formatSyncTimestamp(Date())
            self.syncMessage = "Synced successfully"
            self.isConnected = true
            self.isSyncing = false

            if self.connectionDetails.hasPrefix("Sync error")
                || self.connectionDetails == "Connecting..."
                || self.connectionDetails == "Needs Setup" {
                await checkConnection()
            }

            let summaryDetail = "New/updated: \(report.newOrUpdatedConversations), Total conv: \(self.exportStats.conversations)"
            if report.warnings.isEmpty {
                recordActivity(.success, title: fullArchive ? "Full archive sync complete" : "Sync complete", detail: summaryDetail)
            } else {
                recordActivity(.warning, title: "Sync completed with \(report.warnings.count) warning(s)", detail: report.warnings.joined(separator: "; "))
            }
            if config.autoSummarizeWithAFM {
                startAutoAFMBatch()
            }
            return true
        } catch {
            self.lastSyncError = error.localizedDescription
            self.syncMessage = "Sync failed: \(error.localizedDescription)"
            self.isConnected = false
            self.connectionDetails = "Sync error — \(error.localizedDescription)"
            self.isSyncing = false
            recordActivity(.error, title: "Sync failed", detail: error.localizedDescription)
            return false
        }
    }

    // MARK: - Finder & Workspace Operations

    /// Opens the configured exports folder in macOS Finder, creating it first if needed.
    public func openFolderInFinder() {
        let url = URL(fileURLWithPath: config.storageDir)
        if !FileManager.default.fileExists(atPath: url.path) {
            try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        }
        NSWorkspace.shared.open(url)
    }

    /// Opens a specific exported file in its default macOS application, or falls back to opening the exports directory.
    public func openFile(atPath path: String) {
        if FileManager.default.fileExists(atPath: path) {
            NSWorkspace.shared.open(URL(fileURLWithPath: path))
        } else {
            openFolderInFinder()
        }
    }

    /// Highlights and selects a specific file in macOS Finder.
    public func revealInFinder(atPath path: String) {
        let url = URL(fileURLWithPath: path)
        if FileManager.default.fileExists(atPath: path) {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        } else {
            openFolderInFinder()
        }
    }

    // MARK: - Background Timer Scheduling

    /// Configures the recurring background sync timer based on `config.syncIntervalMinutes`.
    /// Passing `0` ("Manual Only") disables automatic background syncing.
    private func setupTimer() {
        syncTimer?.invalidate()
        syncTimer = nil

        let mins = config.syncIntervalMinutes
        guard mins > 0 else {
            self.nextScheduledSyncDate = nil
            return
        }

        self.nextScheduledSyncDate = Date().addingTimeInterval(Double(mins * 60))
        syncTimer = Timer.scheduledTimer(
            timeInterval: Double(mins * 60),
            target: self,
            selector: #selector(handleSyncTimerTick(_:)),
            userInfo: nil,
            repeats: true
        )
    }

    @objc private func handleSyncTimerTick(_ timer: Timer) {
        let mins = config.syncIntervalMinutes
        if mins > 0 {
            self.nextScheduledSyncDate = Date().addingTimeInterval(Double(mins * 60))
        }
        Task {
            await performSync()
        }
    }

    // MARK: - Activity Log, Error Guidance & Redacted Diagnostics

    private static func formatSyncTimestamp(_ date: Date) -> String {
        let timeStr = DateFormatter.localizedString(from: date, dateStyle: .none, timeStyle: .short)
        let cal = Calendar.current
        if cal.isDateInToday(date) {
            return timeStr
        } else if cal.isDateInYesterday(date) {
            return "Yesterday, \(timeStr)"
        } else {
            let df = DateFormatter()
            df.dateFormat = "MMM d"
            return "\(df.string(from: date)), \(timeStr)"
        }
    }

    public func recordActivity(_ level: ActivityLevel, title: String, detail: String = "") {
        let event = BeeActivityEvent(level: level, title: title, detail: detail)
        self.activityLog.insert(event, at: 0)
        if activityLog.count > 25 {
            activityLog = Array(activityLog.prefix(25))
        }
    }

    // MARK: - Apple FM Brief Index & Background Batch Runner

    public func markAFMBriefSaved(conversationID: String) {
        afmBriefConversationIDs.insert(conversationID)
    }

    /// Persists extracted AFM keywords for a conversation into `metadata.json` and updates in-memory state.
    public func setAFMKeywords(_ keywords: String, for conversationID: String) {
        let trimmed = keywords.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        if let idx = conversations.firstIndex(where: { $0.id == conversationID }) {
            let old = conversations[idx]
            conversations[idx] = BeeConversationItem(
                id: old.id,
                title: old.title,
                created_at: old.created_at,
                duration_ms: old.duration_ms,
                summarySnippet: old.summarySnippet,
                utteranceCount: old.utteranceCount,
                tags: old.tags,
                keywords: old.keywords,
                afmKeywords: trimmed,
                location: old.location
            )
        }

        let metaPath = (config.storageDir as NSString).appendingPathComponent("metadata.json")
        let metaURL = URL(fileURLWithPath: metaPath)
        guard let data = try? Data(contentsOf: metaURL),
              var metaDict = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              var convs = metaDict["conversations"] as? [[String: Any]] else {
            return
        }
        for i in convs.indices {
            if (convs[i]["id"] as? String) == conversationID {
                convs[i]["afmKeywords"] = trimmed
                break
            }
        }
        metaDict["conversations"] = convs
        if let outData = try? JSONSerialization.data(withJSONObject: metaDict, options: [.prettyPrinted]) {
            try? outData.write(to: metaURL, options: [.atomic])
        }
    }

    /// Backfills AFM keywords from existing `_afm_brief.md` files for conversations that lack `afmKeywords`.
    public func backfillMissingAFMKeywords() {
        guard keywordBackfillTask == nil else { return }
        guard AFMService.shared.checkAvailability().isReady else { return }
        let storageDir = config.storageDir
        let candidates = conversations.filter { conv in
            afmBriefConversationIDs.contains(conv.id) && (conv.afmKeywords?.isEmpty != false)
        }
        guard !candidates.isEmpty else { return }

        keywordBackfillTask = Task.detached(priority: .utility) { [weak self] in
            for conv in candidates {
                let briefPath = conv.afmBriefPath(storageDir: storageDir)
                guard let briefText = try? String(contentsOfFile: briefPath, encoding: .utf8),
                      !briefText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
                if let kw = try? await AFMService.shared.extractKeywords(from: briefText), !kw.isEmpty {
                    await MainActor.run {
                        self?.setAFMKeywords(kw, for: conv.id)
                    }
                }
            }
            await MainActor.run {
                self?.keywordBackfillTask = nil
            }
        }
    }

    public func setAutoSummarizeSettings(enabled: Bool, pauseOnBattery: Bool) {
        self.config.autoSummarizeWithAFM = enabled
        self.config.pauseAutoSummarizeOnBattery = pauseOnBattery
        ConfigManager.shared.save(self.config)
        if enabled {
            startAutoAFMBatch()
        } else {
            wasBatchPreemptedByManual = false
            batchPauseReason = nil
            stopAutoAFMBatch()
        }
    }

    public func currentPowerPauseReason() -> String? {
        if ProcessInfo.processInfo.isLowPowerModeEnabled {
            return "Paused (Low Power Mode)"
        }
        if config.pauseAutoSummarizeOnBattery,
           let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
           let sourceType = IOPSGetProvidingPowerSourceType(info)?.takeRetainedValue() as String?,
           sourceType == kIOPSBatteryPowerValue {
            return "Paused on battery power"
        }
        return nil
    }

    private func handlePowerStateChange() {
        if let reason = currentPowerPauseReason() {
            if isAutoSummarizingBatch {
                batchPauseReason = reason
                stopAutoAFMBatch(clearPauseReason: false)
                recordActivity(.info, title: "Auto-Summarize paused", detail: reason)
            }
        } else {
            batchPauseReason = nil
            if config.autoSummarizeWithAFM && !isAutoSummarizingBatch && !isGeneratingSummary {
                startAutoAFMBatch()
            }
        }
    }

    public func startAutoAFMBatch(ignorePowerGuard: Bool = false) {
        guard !isAutoSummarizingBatch, !isGeneratingSummary else { return }

        if !ignorePowerGuard, let pauseReason = currentPowerPauseReason() {
            self.batchPauseReason = pauseReason
            recordActivity(.info, title: "Auto-Summarize deferred", detail: pauseReason)
            return
        }
        self.batchPauseReason = nil

        let availability = AFMService.shared.checkAvailability()
        guard availability.isReady else {
            recordActivity(.warning, title: "Auto-Summarize skipped", detail: availability.displayTitle)
            return
        }

        if config.menuBarDisplayMode == .afmKeywords {
            backfillMissingAFMKeywords()
        }

        let pending = conversations
            .filter { !afmBriefConversationIDs.contains($0.id) }
            .sorted { ($0.createdDate ?? .distantPast) > ($1.createdDate ?? .distantPast) }

        guard !pending.isEmpty else { return }

        let sessionID = UUID()
        activeBatchSessionID = sessionID
        isAutoSummarizingBatch = true
        batchSummaryCompletedCount = 0
        batchSummaryTotalCount = pending.count
        batchSummaryCurrentTitle = pending.first?.title ?? ""

        let storageDir = config.storageDir
        let prompt = config.summaryPrompt

        batchSummaryTask = Task { [weak self] in
            guard let self = self else { return }
            var succeededCount = 0

            for (idx, conv) in pending.enumerated() {
                if Task.isCancelled || self.isGeneratingSummary || self.activeBatchSessionID != sessionID { break }

                if !ignorePowerGuard, let reason = self.currentPowerPauseReason() {
                    await MainActor.run {
                        if self.activeBatchSessionID == sessionID {
                            self.batchPauseReason = reason
                            self.isAutoSummarizingBatch = false
                            self.batchSummaryCurrentTitle = ""
                            self.recordActivity(.info, title: "Auto-Summarize paused", detail: reason)
                        }
                    }
                    return
                }

                await MainActor.run {
                    if self.activeBatchSessionID == sessionID {
                        self.batchSummaryCurrentTitle = conv.title
                    }
                }

                let sourceText = await Task.detached(priority: .utility) {
                    conv.buildCleanAFMTranscript(storageDir: storageDir)
                }.value

                guard !sourceText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }

                do {
                    let brief = try await AFMService.shared.summarize(
                        transcript: sourceText,
                        title: conv.title,
                        prePrompt: prompt,
                        onLog: { _ in }
                    )
                    if Task.isCancelled || self.isGeneratingSummary || self.activeBatchSessionID != sessionID { break }

                    try await Task.detached(priority: .utility) {
                        let outPath = conv.afmBriefPath(storageDir: storageDir)
                        let convDir = (outPath as NSString).deletingLastPathComponent
                        try FileManager.default.createDirectory(atPath: convDir, withIntermediateDirectories: true)
                        try brief.write(toFile: outPath, atomically: true, encoding: .utf8)
                        if let fileDate = conv.createdDate {
                            try? FileManager.default.setAttributes([
                                .creationDate: fileDate,
                                .modificationDate: fileDate
                            ], ofItemAtPath: outPath)
                        }
                    }.value

                    let kw = (try? await AFMService.shared.extractKeywords(from: brief)) ?? ""

                    succeededCount += 1
                    let currentSucceeded = succeededCount
                    await MainActor.run {
                        if self.activeBatchSessionID == sessionID {
                            self.markAFMBriefSaved(conversationID: conv.id)
                            if !kw.isEmpty {
                                self.setAFMKeywords(kw, for: conv.id)
                            }
                            self.batchSummaryCompletedCount = currentSucceeded
                        }
                    }
                } catch {
                    await MainActor.run {
                        self.recordActivity(.warning, title: "Batch summary failed: \(conv.title)", detail: error.localizedDescription)
                    }
                }

                if idx + 1 < pending.count {
                    try? await Task.sleep(nanoseconds: 1_500_000_000)
                }
            }

            let finalSucceeded = succeededCount
            await MainActor.run {
                guard self.activeBatchSessionID == sessionID else { return }
                self.isAutoSummarizingBatch = false
                self.batchSummaryCurrentTitle = ""
                if finalSucceeded > 0 {
                    self.recordActivity(.success, title: "Background Apple FM batch finished", detail: "Summarized \(finalSucceeded) conversation(s)")
                }
            }
        }
    }

    public func stopAutoAFMBatch(clearPauseReason: Bool = true) {
        activeBatchSessionID = UUID()
        batchSummaryTask?.cancel()
        batchSummaryTask = nil
        isAutoSummarizingBatch = false
        batchSummaryCurrentTitle = ""
        if clearPauseReason {
            batchPauseReason = nil
        }
    }

    public func friendlyErrorGuidance(for errorMessage: String, endpoint: String) -> String {
        let lower = errorMessage.lowercased()
        if BeeConfig.isLocalProxyEndpoint(endpoint) && (lower.contains("could not connect") || lower.contains("connection refused") || lower.contains("offline") || lower.contains("timed out")) {
            return "Local proxy isn't running. Run 'bee proxy' in Terminal or switch to Public Cloud API in Setup Wizard."
        }
        if lower.contains("401") || lower.contains("403") || lower.contains("unauthorized") || lower.contains("forbidden") {
            return "Authentication rejected. Your Bearer token may be missing or expired — update it in Setup Wizard or Preferences."
        }
        if lower.contains("timed out") || lower.contains("internet connection") || lower.contains("offline") || lower.contains("-1009") || lower.contains("-1001") {
            return "Cannot reach Bee's cloud servers. Check your internet connection; The Bee Bar will retry automatically."
        }
        return errorMessage
    }

    public func buildRedactedDiagnosticsText() -> String {
        let appVersion = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.3.2"
        let osVersion = ProcessInfo.processInfo.operatingSystemVersionString
        let mode = BeeConfig.isLocalProxyEndpoint(config.endpoint) ? "Local Proxy" : "Public Cloud API"
        let tokenStatus = config.token.isEmpty ? "Not set" : "Configured (redacted)"
        let afmStatus = AFMService.shared.checkAvailability().displayTitle

        var lines: [String] = [
            "The Bee Bar Diagnostics (Redacted)",
            "App Version: \(appVersion)",
            "macOS: \(osVersion)",
            "Connection Mode: \(mode)",
            "Endpoint: \(config.endpoint)",
            "Bearer Token: \(tokenStatus)",
            "Apple FM Status: \(afmStatus)",
            "Auto-Summarize: \(config.autoSummarizeWithAFM ? "Enabled" : "Disabled") (Pause on Battery: \(config.pauseAutoSummarizeOnBattery ? "Yes" : "No"))",
            "Connected: \(isConnected ? "Yes" : "No") (\(connectionDetails))",
            "Last Sync: \(lastSyncTimeText)",
            "Last Error: \(lastSyncError ?? "None")",
            "Local Counts: \(exportStats.conversations) conv, \(exportStats.journals) journals, \(exportStats.todos) todos, \(exportStats.facts) facts, \(exportStats.dailies) daily"
        ]

        if let report = lastSyncReport {
            lines.append("Last Report: +\(report.newOrUpdatedConversations) conv, archived/trashed=\(report.archivedOrTrashedCount), warnings=\(report.warnings.count), duration=\(String(format: "%.1fs", report.durationSeconds))")
        }

        if !activityLog.isEmpty {
            lines.append("")
            lines.append("Recent Activity:")
            let tf = DateFormatter()
            tf.dateFormat = "HH:mm:ss"
            for ev in activityLog.prefix(15) {
                lines.append("[\(tf.string(from: ev.timestamp))] [\(ev.level.rawValue.uppercased())] \(ev.title) — \(ev.detail)")
            }
        }
        return lines.joined(separator: "\n")
    }
}
