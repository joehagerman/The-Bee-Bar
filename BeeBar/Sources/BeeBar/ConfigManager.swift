//
//  ConfigManager.swift
//  BeeBar
//
//  Manages reading and writing user configuration to `~/.bee-desktop/config.json`.
//  Preserves external keys in `config.json` that may be used by companion CLI or desktop tools.
//

import Foundation

// MARK: - Configuration Model

/// User preferences and API settings for BeeBar.
public struct BeeConfig: Codable, Sendable {
    public static let defaultEndpoint = "http://127.0.0.1:8787"
    public static let publicCloudEndpoint = "https://api.developer.bee.amazon.dev"

    /// Returns `true` when the given endpoint targets a local `bee proxy` instance.
    public static func isLocalProxyEndpoint(_ endpoint: String) -> Bool {
        let lower = endpoint.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return lower.contains("127.0.0.1") || lower.contains("localhost") || lower.contains(":8787")
    }
    public static let defaultMaxItemsToShow = 15
    public static let defaultSummaryPrompt = """
You are an elite executive intelligence assistant. Analyze and summarize the following conversation transcript into a comprehensive, highly descriptive executive intelligence report:

### Discussion Overview & Context
Provide a thorough, multi-paragraph synthesis of the discussion. Detail the overarching objective, the background context, key participants and perspectives, and the core narrative trajectory of the conversation.

### In-Depth Discussion & Core Topics
Break down each major topic discussed in descriptive detail:
- Specific topics explored, technical or operational challenges raised, and context provided.
- Key arguments, perspectives, insights, and nuances contributed by different speakers.
- Relevant data points, milestones, metrics, or requirements mentioned.

### Key Decisions & Strategic Takeaways
- Explicit decisions agreed upon, including the underlying rationale and business or technical context.
- Alternative options or viewpoints that were evaluated, deferred, or rejected.

### Action Items, Deliverables & Owners
- [ ] Task description (Owner / Assignee | Target Date or Timeline if discussed)
- [ ] Explicit commitments, deliverables, and follow-up responsibilities.

### Open Questions, Risks & Follow-ups
- Unresolved issues, pending dependencies, or questions requiring future clarification.
- Potential risks, blockers, or timeline sensitivities discussed.
"""

    public var endpoint: String
    public var token: String
    public var storageDir: String
    public var syncIntervalMinutes: Int
    public var lastSyncedAt: Double?
    public var summaryPrompt: String
    public var maxItemsToShow: Int
    public var entitySyncOptions: BeeEntitySyncOptions
    public var deletedItemsPolicy: DeletedItemsPolicy
    public var hasCompletedOnboarding: Bool
    public var menuBarIconStyle: BeeMenuBarIconStyle
    public var menuBarIconShape: BeeMenuBarIconShape
    public var autoSummarizeWithAFM: Bool
    public var pauseAutoSummarizeOnBattery: Bool
    public var menuBarDisplayMode: MenuBarDisplayMode

    /// Default exports directory (`~/Documents/Bee Exports`).
    public static var defaultStorageDirectory: String {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Documents/Bee Exports")
            .path
    }

    public init(
        endpoint: String = BeeConfig.publicCloudEndpoint,
        token: String = "",
        storageDir: String = "",
        syncIntervalMinutes: Int = 5,
        lastSyncedAt: Double? = nil,
        summaryPrompt: String = BeeConfig.defaultSummaryPrompt,
        maxItemsToShow: Int = BeeConfig.defaultMaxItemsToShow,
        entitySyncOptions: BeeEntitySyncOptions = BeeEntitySyncOptions(),
        deletedItemsPolicy: DeletedItemsPolicy = .keepLocally,
        hasCompletedOnboarding: Bool = false,
        menuBarIconStyle: BeeMenuBarIconStyle = .emoji,
        menuBarIconShape: BeeMenuBarIconShape = .emoji,
        autoSummarizeWithAFM: Bool = false,
        pauseAutoSummarizeOnBattery: Bool = true,
        menuBarDisplayMode: MenuBarDisplayMode = .beeDefault
    ) {
        self.endpoint = endpoint.isEmpty ? BeeConfig.publicCloudEndpoint : endpoint
        self.token = token
        let rawDir = storageDir.isEmpty ? BeeConfig.defaultStorageDirectory : storageDir
        self.storageDir = (rawDir as NSString).expandingTildeInPath
        self.syncIntervalMinutes = syncIntervalMinutes
        self.lastSyncedAt = lastSyncedAt
        self.summaryPrompt = summaryPrompt.isEmpty ? BeeConfig.defaultSummaryPrompt : summaryPrompt
        self.maxItemsToShow = maxItemsToShow > 0 ? maxItemsToShow : BeeConfig.defaultMaxItemsToShow
        self.entitySyncOptions = entitySyncOptions
        self.deletedItemsPolicy = deletedItemsPolicy
        self.hasCompletedOnboarding = hasCompletedOnboarding
        self.menuBarIconStyle = menuBarIconStyle
        self.menuBarIconShape = menuBarIconShape
        self.autoSummarizeWithAFM = autoSummarizeWithAFM
        self.pauseAutoSummarizeOnBattery = pauseAutoSummarizeOnBattery
        self.menuBarDisplayMode = menuBarDisplayMode
    }
}

// MARK: - Configuration Persistence Manager

/// Thread-safe manager responsible for loading and saving `BeeConfig` at `~/.bee-desktop/config.json`.
public final class ConfigManager: Sendable {
    public static let shared = ConfigManager()

    private let configURL: URL

    private init() {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let beeDesktopDir = home.appendingPathComponent(".bee-desktop", isDirectory: true)
        if !FileManager.default.fileExists(atPath: beeDesktopDir.path) {
            try? FileManager.default.createDirectory(at: beeDesktopDir, withIntermediateDirectories: true)
        }
        self.configURL = beeDesktopDir.appendingPathComponent("config.json")
    }

    /// Loads `BeeConfig` from disk, falling back to sensible defaults for any missing fields.
    public func load() -> BeeConfig {
        guard FileManager.default.fileExists(atPath: configURL.path),
              let data = try? Data(contentsOf: configURL) else {
            return BeeConfig()
        }

        do {
            struct PartialConfig: Codable {
                var endpoint: String?
                var token: String?
                var storageDir: String?
                var syncIntervalMinutes: Int?
                var lastSyncedAt: Double?
                var summaryPrompt: String?
                var maxItemsToShow: Int?
                var entitySyncOptions: BeeEntitySyncOptions?
                var deletedItemsPolicy: DeletedItemsPolicy?
                var hasCompletedOnboarding: Bool?
                var menuBarIconStyle: BeeMenuBarIconStyle?
                var menuBarIconShape: BeeMenuBarIconShape?
                var autoSummarizeWithAFM: Bool?
                var pauseAutoSummarizeOnBattery: Bool?
                var menuBarDisplayMode: MenuBarDisplayMode?
            }

            let decoded = try JSONDecoder().decode(PartialConfig.self, from: data)
            let resolvedStorageDir = ((decoded.storageDir ?? BeeConfig.defaultStorageDirectory) as NSString).expandingTildeInPath
            let metadataExists = FileManager.default.fileExists(
                atPath: (resolvedStorageDir as NSString).appendingPathComponent("metadata.json")
            )
            let inferredOnboarded = !(decoded.token ?? "").isEmpty
                || decoded.lastSyncedAt != nil
                || BeeConfig.isLocalProxyEndpoint(decoded.endpoint ?? "")
                || metadataExists
            return BeeConfig(
                endpoint: decoded.endpoint ?? BeeConfig.publicCloudEndpoint,
                token: decoded.token ?? "",
                storageDir: decoded.storageDir ?? BeeConfig.defaultStorageDirectory,
                syncIntervalMinutes: decoded.syncIntervalMinutes ?? 5,
                lastSyncedAt: decoded.lastSyncedAt,
                summaryPrompt: decoded.summaryPrompt ?? BeeConfig.defaultSummaryPrompt,
                maxItemsToShow: decoded.maxItemsToShow ?? BeeConfig.defaultMaxItemsToShow,
                entitySyncOptions: decoded.entitySyncOptions ?? BeeEntitySyncOptions(),
                deletedItemsPolicy: decoded.deletedItemsPolicy ?? .keepLocally,
                hasCompletedOnboarding: decoded.hasCompletedOnboarding ?? inferredOnboarded,
                menuBarIconStyle: decoded.menuBarIconStyle ?? .emoji,
                menuBarIconShape: decoded.menuBarIconShape ?? .emoji,
                autoSummarizeWithAFM: decoded.autoSummarizeWithAFM ?? false,
                pauseAutoSummarizeOnBattery: decoded.pauseAutoSummarizeOnBattery ?? true,
                menuBarDisplayMode: decoded.menuBarDisplayMode ?? .beeDefault
            )
        } catch {
            return BeeConfig()
        }
    }

    /// Saves `BeeConfig` to `~/.bee-desktop/config.json`, merging into existing JSON so companion tool keys remain intact.
    public func save(_ config: BeeConfig) {
        do {
            var existingDict: [String: Any] = [:]
            if let data = try? Data(contentsOf: configURL),
               let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                existingDict = json
            }

            let cleanDir = (config.storageDir as NSString).expandingTildeInPath
            existingDict["endpoint"] = config.endpoint
            existingDict["token"] = config.token
            existingDict["storageDir"] = cleanDir
            existingDict["syncIntervalMinutes"] = config.syncIntervalMinutes
            existingDict["hasCompletedOnboarding"] = config.hasCompletedOnboarding
            existingDict["summaryPrompt"] = config.summaryPrompt
            existingDict["maxItemsToShow"] = config.maxItemsToShow
            existingDict["deletedItemsPolicy"] = config.deletedItemsPolicy.rawValue
            existingDict["menuBarIconStyle"] = config.menuBarIconStyle.rawValue
            existingDict["menuBarIconShape"] = config.menuBarIconShape.rawValue
            existingDict["autoSummarizeWithAFM"] = config.autoSummarizeWithAFM
            existingDict["pauseAutoSummarizeOnBattery"] = config.pauseAutoSummarizeOnBattery
            existingDict["menuBarDisplayMode"] = config.menuBarDisplayMode.rawValue
            if let syncOptsData = try? JSONEncoder().encode(config.entitySyncOptions),
               let syncOptsDict = try? JSONSerialization.jsonObject(with: syncOptsData) as? [String: Any] {
                existingDict["entitySyncOptions"] = syncOptsDict
            }
            if let last = config.lastSyncedAt {
                existingDict["lastSyncedAt"] = last
            }

            let outData = try JSONSerialization.data(withJSONObject: existingDict, options: [.prettyPrinted])
            try outData.write(to: configURL, options: [.atomic])
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: configURL.path)
        } catch {
            print("Failed to save config: \(error)")
        }
    }
}
