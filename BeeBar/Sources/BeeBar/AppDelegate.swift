//
//  AppDelegate.swift
//  BeeBar
//
//  Main application delegate managing the macOS menu bar NSStatusItem, dynamic NSMenu
//  construction, left-side hover summary preview panel, clipboard actions, Apple FM
//  summarization triggers, and Preferences window lifecycle.
//

import AppKit
import SwiftUI
import Combine
import UserNotifications

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {

    // MARK: - Properties

    var statusItem: NSStatusItem!
    var mainMenu: NSMenu!
    var preferencesWindow: NSWindow?
    var wizardWindow: NSWindow?
    private var cancellables = Set<AnyCancellable>()
    private var statusBadgeLayer: CALayer?
    private var currentBadgeState: BeeStatusIndicatorState?
    private var lastRenderedIconKey: (BeeMenuBarIconShape, BeeMenuBarIconStyle, BeeStatusIndicatorState, Bool)?
    private var rainbowTimer: Timer?
    private var rainbowHue: CGFloat = 0
    private var isRainbowMode: Bool = false
    private var optionClickTimestamps: [Date] = []

    // MARK: - Application Lifecycle

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Prevent macOS Automatic Termination from closing this accessory menu bar app when idle
        ProcessInfo.processInfo.disableAutomaticTermination("BeeBar status item")
        ProcessInfo.processInfo.disableSuddenTermination()

        // Run purely as an accessory menu bar application (no Dock icon)
        NSApp.setActivationPolicy(.accessory)
        NSApp.applicationIconImage = BeeIcon.createAppIconImage(size: 512)

        // Request user notification permissions
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }

        // Enable standard macOS Edit menu shortcuts (⌘V, ⌘C, ⌘X, ⌘A, ⌘Z) for all modal and settings text fields
        setupStandardEditMenu()

        // Configure NSStatusItem in the system menu bar
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.autosaveName = "computer.bee.beebar.statusItem"
        statusItem.behavior = [.removalAllowed]
        statusItem.isVisible = true
        if let button = statusItem.button {
            button.image = BeeIcon.createIcon()
            button.imagePosition = .imageOnly
            button.imageScaling = .scaleProportionallyDown
            button.wantsLayer = true
            button.target = self
            button.action = #selector(handleStatusItemClick(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            button.toolTip = "Bee Menu Bar (⌘-drag to reposition)"
        }

        // Attach dynamic NSMenu (assigned transiently on normal click so Option-click works)
        mainMenu = NSMenu()
        mainMenu.delegate = self

        updateStatusItemAppearance()
        DispatchQueue.main.async { [weak self] in
            if let state = self?.currentBadgeState {
                self?.updateStatusBadgeLayer(state: state)
            }
        }

        BeeStore.shared.objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                DispatchQueue.main.async {
                    self?.updateStatusItemAppearance()
                }
            }
            .store(in: &cancellables)

        // Automatically open the Setup Wizard on first launch if unconfigured
        if !BeeStore.shared.config.hasCompletedOnboarding {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
                self?.openSetupWizard()
            }
        }

        if !UserDefaults.standard.bool(forKey: "hasShownLaunchTip") {
            UserDefaults.standard.set(true, forKey: "hasShownLaunchTip")
            showNotification(
                title: "The Bee Bar is Active",
                body: "Look for the Bee icon in your menu bar. Tip: Hold ⌘ and drag the icon to reposition it."
            )
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    /// Configures the hidden application Edit menu so standard keyboard shortcuts (Paste, Copy, Cut, Select All, Undo) work inside `NSTextField` and SwiftUI `TextField` views.
    private func setupStandardEditMenu() {
        let appMenu = NSMenu()
        let editMenuItem = NSMenuItem()
        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        editMenu.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        editMenu.addItem(NSMenuItem.separator())
        editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editMenuItem.submenu = editMenu
        appMenu.addItem(editMenuItem)
        NSApp.mainMenu = appMenu
    }

    // MARK: - Status Item Click & Rainbow Hive Easter Egg

    @objc private func handleStatusItemClick(_ sender: Any?) {
        let flags = NSApp.currentEvent?.modifierFlags.intersection(.deviceIndependentFlagsMask) ?? []

        if flags.contains(.option) && flags.contains(.shift) {
            toggleRainbowMode()
            return
        }

        if flags.contains(.option) {
            if isRainbowMode {
                stopRainbowMode()
                return
            }

            let now = Date()
            optionClickTimestamps.append(now)
            optionClickTimestamps = optionClickTimestamps.filter { now.timeIntervalSince($0) <= 2.5 }
            if optionClickTimestamps.count >= 5 {
                optionClickTimestamps.removeAll()
                startRainbowMode()
                return
            }

            let allStyles = BeeMenuBarIconStyle.allCases
            let current = BeeStore.shared.config.menuBarIconStyle
            let nextIdx = ((allStyles.firstIndex(of: current) ?? 0) + 1) % allStyles.count
            BeeStore.shared.setMenuBarIconStyle(allStyles[nextIdx])
            updateStatusItemAppearance()
            return
        }

        statusItem.menu = mainMenu
        statusItem.button?.performClick(nil)
        statusItem.menu = nil
    }

    @objc func toggleRainbowMode() {
        if isRainbowMode {
            stopRainbowMode()
        } else {
            startRainbowMode()
        }
    }

    private func startRainbowMode() {
        isRainbowMode = true
        rainbowHue = 0
        statusBadgeLayer?.removeFromSuperlayer()
        statusBadgeLayer = nil
        rainbowTimer?.invalidate()
        rainbowTimer = Timer.scheduledTimer(withTimeInterval: 0.35, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self = self, self.isRainbowMode else { return }
                self.rainbowHue += 0.06
                if self.rainbowHue >= 1.0 { self.rainbowHue -= 1.0 }
                self.statusItem?.button?.image = BeeIcon.createBeeMenuBarIcon(
                    customHue: self.rainbowHue,
                    shape: BeeStore.shared.config.menuBarIconShape
                )
            }
        }
        statusItem?.button?.image = BeeIcon.createBeeMenuBarIcon(
            customHue: rainbowHue,
            shape: BeeStore.shared.config.menuBarIconShape
        )
        statusItem?.button?.toolTip = "🐝 Rainbow Hive Easter Egg Active (⌥-click to exit)"
    }

    public func stopRainbowMode() {
        isRainbowMode = false
        rainbowTimer?.invalidate()
        rainbowTimer = nil
        updateStatusItemAppearance()
    }

    // MARK: - Dynamic Status Bar Icon & Tooltip

    private func updateStatusItemAppearance() {
        if isRainbowMode {
            statusItem?.button?.toolTip = "🐝 Rainbow Hive Easter Egg Active (⌥-click to exit)"
            return
        }

        let store = BeeStore.shared
        let state: BeeStatusIndicatorState
        if store.isGeneratingSummary || store.isAutoSummarizingBatch {
            state = .summarizing
        } else if store.isSyncing {
            state = .syncing
        } else if !store.isConnected {
            state = .offline
        } else if let warnings = store.lastSyncReport?.warnings, !warnings.isEmpty {
            state = .warning
        } else {
            state = .connected
        }

        let shape = store.config.menuBarIconShape
        let style = store.config.menuBarIconStyle
        let isLightAqua = statusItem?.button?.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .aqua
        let iconKey = (shape, style, state, isLightAqua)
        let styleChanged = lastRenderedIconKey?.1 != style

        if lastRenderedIconKey == nil || lastRenderedIconKey! != iconKey {
            lastRenderedIconKey = iconKey
            statusItem?.button?.image = BeeIcon.createBeeMenuBarIcon(
                style: style,
                state: state,
                shape: shape,
                appearance: statusItem?.button?.effectiveAppearance
            )
        }

        if currentBadgeState != state || styleChanged {
            currentBadgeState = state
            updateStatusBadgeLayer(state: state)
        } else if let badge = statusBadgeLayer, badge.frame.width == 0 {
            updateStatusBadgeLayer(state: state)
        }
        updateStatusButtonTooltip()
    }

    private func updateStatusBadgeLayer(state: BeeStatusIndicatorState) {
        guard let button = statusItem?.button else { return }
        button.wantsLayer = true
        guard let rootLayer = button.layer else { return }

        if state == .connected || BeeStore.shared.config.menuBarIconStyle == .statusDynamic || isRainbowMode {
            statusBadgeLayer?.removeFromSuperlayer()
            statusBadgeLayer = nil
            return
        }

        let badge = statusBadgeLayer ?? {
            let l = CALayer()
            l.cornerRadius = 2.75
            l.borderWidth = 1.0
            rootLayer.addSublayer(l)
            self.statusBadgeLayer = l
            return l
        }()

        button.effectiveAppearance.performAsCurrentDrawingAppearance {
            badge.borderColor = NSColor.windowBackgroundColor.cgColor
        }

        let dotSize: CGFloat = 5.5
        let bounds = button.bounds
        if bounds.width > 0 && bounds.height > 0 {
            let yPos = rootLayer.isGeometryFlipped ? max(0, bounds.height - dotSize - 2) : 2
            badge.frame = CGRect(x: max(0, bounds.width - dotSize - 2), y: yPos, width: dotSize, height: dotSize)
        }

        switch state {
        case .connected: break
        case .syncing: badge.backgroundColor = NSColor(red: 59 / 255, green: 130 / 255, blue: 246 / 255, alpha: 1).cgColor
        case .summarizing: badge.backgroundColor = NSColor(red: 168 / 255, green: 85 / 255, blue: 247 / 255, alpha: 1).cgColor
        case .warning: badge.backgroundColor = NSColor.systemOrange.cgColor
        case .offline: badge.backgroundColor = NSColor.systemRed.cgColor
        }
    }

    private func updateStatusButtonTooltip() {
        guard let button = statusItem?.button else { return }
        let store = BeeStore.shared
        let mode = BeeConfig.isLocalProxyEndpoint(store.config.endpoint) ? "Local Proxy" : "Cloud API"
        let line1: String
        if store.isGeneratingSummary {
            line1 = "The Bee Bar — Generating On-Device Summary..."
        } else if store.isAutoSummarizingBatch {
            line1 = "The Bee Bar — Auto-Summarizing (\(store.batchSummaryCompletedCount)/\(store.batchSummaryTotalCount))..."
        } else if store.isSyncing {
            let pct = Int(store.syncProgress * 100)
            line1 = "The Bee Bar — Syncing (\(pct)%): \(store.syncMessage)"
        } else if store.isConnected {
            line1 = "The Bee Bar — Connected (\(mode))"
        } else {
            line1 = "The Bee Bar — Offline — Action Needed"
        }

        let line2: String
        if let err = store.lastSyncError {
            line2 = "Error: \(formatSummaryLine(err, maxLength: 50))"
        } else {
            let nextText: String
            if let nextDate = store.nextScheduledSyncDate {
                nextText = DateFormatter.localizedString(from: nextDate, dateStyle: .none, timeStyle: .short)
            } else {
                nextText = "Manual"
            }
            line2 = "Last sync: \(store.lastSyncTimeText) · Next: \(nextText)"
        }

        let stats = store.exportStats
        let line3 = "\(stats.conversations) conversations · \(stats.journals) journals · \(stats.todos) todos · \(stats.facts) facts"
        button.toolTip = "\(line1)\n\(line2)\n\(line3)"
    }

    // MARK: - NSMenuDelegate (Dynamic Menu Construction)

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()

        let store = BeeStore.shared
        updateStatusButtonTooltip()

        // 1. LIVE CONNECTION & STATUS DASHBOARD
        let modeLabel = BeeConfig.isLocalProxyEndpoint(store.config.endpoint) ? "Local Proxy :8787" : "Bee Cloud API"
        let statusTitle: String
        let statusSymbol: String
        let statusColor: NSColor

        if store.isAutoSummarizingBatch {
            let batchItem = NSMenuItem(
                title: formatSummaryLine("Auto-Summarizing (\(store.batchSummaryCompletedCount)/\(store.batchSummaryTotalCount)): \(store.batchSummaryCurrentTitle)", maxLength: 68),
                action: nil,
                keyEquivalent: ""
            )
            batchItem.isEnabled = false
            menu.addItem(batchItem)

            let pauseBatch = NSMenuItem(title: "Pause Auto-Summarize", action: #selector(pauseAutoAFMBatch), keyEquivalent: "")
            pauseBatch.target = self
            menu.addItem(pauseBatch)
        } else if store.config.autoSummarizeWithAFM, let reason = store.batchPauseReason {
            let pauseReasonItem = NSMenuItem(title: "Auto-Summarize: \(reason)", action: nil, keyEquivalent: "")
            pauseReasonItem.isEnabled = false
            menu.addItem(pauseReasonItem)
        }

        if store.isSyncing {
            let pct = Int(store.syncProgress * 100)
            statusTitle = "Syncing (\(pct)%) — \(store.syncMessage)"
            statusSymbol = "arrow.triangle.2.circlepath.circle.fill"
            statusColor = .systemBlue
        } else if store.isConnected {
            let account = store.connectionDetails.replacingOccurrences(of: "Connected: ", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
            let hasWarnings = (store.lastSyncReport?.warnings.isEmpty == false)
            if account.isEmpty || account == "Bee Account" {
                statusTitle = hasWarnings ? "Connected with Warnings (\(modeLabel))" : "Connected (\(modeLabel))"
            } else {
                statusTitle = hasWarnings ? "Connected with Warnings: \(account)" : "Connected: \(account) (\(modeLabel))"
            }
            statusSymbol = hasWarnings ? "exclamationmark.circle.fill" : "checkmark.circle.fill"
            statusColor = hasWarnings ? .systemOrange : .systemGreen
        } else {
            statusTitle = "Offline / Needs Setup (\(modeLabel))"
            statusSymbol = "exclamationmark.triangle.fill"
            statusColor = .systemRed
        }

        let statusItemHeader = NSMenuItem(title: statusTitle, action: nil, keyEquivalent: "")
        statusItemHeader.isEnabled = false
        if let img = NSImage(systemSymbolName: statusSymbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(paletteColors: [statusColor])) {
            statusItemHeader.image = img
        }
        menu.addItem(statusItemHeader)

        let stats = store.exportStats
        let nextText = store.nextScheduledSyncDate.map { DateFormatter.localizedString(from: $0, dateStyle: .none, timeStyle: .short) } ?? "Manual"
        let subLine = "Last sync: \(store.lastSyncTimeText) • Next: \(nextText) • \(stats.conversations) conv · \(stats.journals) journals · \(stats.todos) todos · \(stats.dailies) daily"
        let statsItem = NSMenuItem(title: subLine, action: nil, keyEquivalent: "")
        statsItem.isEnabled = false
        menu.addItem(statsItem)

        if store.isSyncing {
            let activeStepItem = NSMenuItem(title: "Active: \(store.syncMessage)", action: nil, keyEquivalent: "")
            activeStepItem.isEnabled = false
            menu.addItem(activeStepItem)
        } else if let err = store.lastSyncError {
            let guidance = store.friendlyErrorGuidance(for: err, endpoint: store.config.endpoint)
            let errItem = NSMenuItem(title: formatSummaryLine(guidance, maxLength: 72), action: nil, keyEquivalent: "")
            errItem.isEnabled = false
            menu.addItem(errItem)

            let wizardCTA = NSMenuItem(title: "Troubleshoot / Run Setup Wizard...", action: #selector(openSetupWizard), keyEquivalent: "")
            wizardCTA.target = self
            wizardCTA.image = NSImage(systemSymbolName: "wand.and.stars", accessibilityDescription: nil)
            menu.addItem(wizardCTA)
        } else if !store.isConnected {
            let wizardCTA = NSMenuItem(title: "Run Guided Setup Wizard...", action: #selector(openSetupWizard), keyEquivalent: "")
            wizardCTA.target = self
            wizardCTA.image = NSImage(systemSymbolName: "wand.and.stars", accessibilityDescription: nil)
            menu.addItem(wizardCTA)
        } else if let warnings = store.lastSyncReport?.warnings, !warnings.isEmpty {
            let warnItem = NSMenuItem(title: "\(warnings.count) sync warning(s) — view Status & Activity Log", action: nil, keyEquivalent: "")
            warnItem.isEnabled = false
            if let img = NSImage(systemSymbolName: "exclamationmark.triangle.fill", accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(paletteColors: [.systemYellow])) {
                warnItem.image = img
            }
            menu.addItem(warnItem)
        }

        menu.addItem(NSMenuItem.separator())

        // 2. RECENT CONVERSATIONS (Fast: uses cached summarySnippet instead of reading 100 files on click)
        let limit = store.config.maxItemsToShow > 0 ? store.config.maxItemsToShow : BeeConfig.defaultMaxItemsToShow
        let sectionHeader = NSMenuItem(title: "Recent Conversations (Hover to preview • Click to copy)", action: nil, keyEquivalent: "")
        sectionHeader.isEnabled = false
        menu.addItem(sectionHeader)

        let conversations = Array(store.conversations.prefix(limit))
        if conversations.isEmpty {
            let emptyItem = NSMenuItem(
                title: store.isConnected ? "No conversations synced yet — click Update Now" : "Connect your Bee account to sync records",
                action: nil,
                keyEquivalent: ""
            )
            emptyItem.isEnabled = false
            menu.addItem(emptyItem)
        } else {
            for (index, conv) in conversations.enumerated() {
                menu.addItem(createFastConversationMenuItem(conv, index: index))
            }
        }

        menu.addItem(NSMenuItem.separator())

        // 3. QUICK OPEN EXPORTS & SYNC CONTROLS
        menu.addItem(buildQuickExportsMenu(store: store))

        let updateNowItem = NSMenuItem(
            title: store.isSyncing ? "Syncing..." : "Update Now (Recent Records)",
            action: #selector(updateNow),
            keyEquivalent: "r"
        )
        updateNowItem.target = self
        updateNowItem.isEnabled = !store.isSyncing
        menu.addItem(updateNowItem)

        let updateAllItem = NSMenuItem(
            title: "Update All (Full Archive Sync)",
            action: #selector(updateAll),
            keyEquivalent: ""
        )
        updateAllItem.target = self
        updateAllItem.isEnabled = !store.isSyncing
        menu.addItem(updateAllItem)

        menu.addItem(NSMenuItem.separator())

        // 4. COLLAPSED CONNECTION & SETTINGS SUBMENU
        menu.addItem(buildConnectionAndSettingsSubmenu(store: store, limit: limit))
        menu.addItem(buildActivityLogSubmenu(store: store))

        let wizardItem = NSMenuItem(title: "Setup Wizard...", action: #selector(openSetupWizard), keyEquivalent: "")
        wizardItem.target = self
        menu.addItem(wizardItem)

        let prefsItem = NSMenuItem(title: "Preferences...", action: #selector(openPreferences), keyEquivalent: ",")
        prefsItem.target = self
        menu.addItem(prefsItem)

        let quitItem = NSMenuItem(title: "Quit The Bee Bar", action: #selector(quitApp), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)
    }

    // MARK: - Fast Conversation Row Builder (No Disk I/O on Menu Open)

    private func createFastConversationMenuItem(_ conv: BeeConversationItem, index: Int) -> NSMenuItem {
        let hasAFMBrief = BeeStore.shared.afmBriefConversationIDs.contains(conv.id)
        let displayMode = BeeStore.shared.config.menuBarDisplayMode

        let previewBase = (conv.summarySnippet?.isEmpty == false) ? conv.summarySnippet! : conv.title
        let firstLine = extractFirstLine(previewBase)
        let defaultTitlePart = formatSummaryLine(firstLine.isEmpty ? conv.title : firstLine, maxLength: 46)

        let itemTitle: String
        switch displayMode {
        case .beeDefault:
            itemTitle = "\(defaultTitlePart)  ·  \(conv.relativeDateString)"
        case .afmSummary:
            if hasAFMBrief, let briefLine = readAFMBriefFirstLine(for: conv) {
                let briefPart = formatSummaryLine(briefLine, maxLength: 46)
                itemTitle = "\(briefPart)  ·  \(conv.relativeDateString)"
            } else {
                itemTitle = "\(defaultTitlePart)  ·  \(conv.relativeDateString)"
            }
        case .dateTimeOnly:
            if let date = conv.createdDate {
                itemTitle = DateFormatter.localizedString(from: date, dateStyle: .medium, timeStyle: .short)
            } else {
                itemTitle = conv.relativeDateString
            }
        case .afmKeywords:
            if let kw = conv.afmKeywords, !kw.isEmpty {
                let kwPart = formatSummaryLine(kw, maxLength: 46)
                itemTitle = "\(kwPart)  ·  \(conv.relativeDateString)"
            } else {
                itemTitle = "\(defaultTitlePart)  ·  \(conv.relativeDateString)"
            }
        }

        let rowAction: Selector = hasAFMBrief ? #selector(copyAFMBrief(_:)) : #selector(copySummary(_:))
        let item = NSMenuItem(title: itemTitle, action: rowAction, keyEquivalent: "")
        item.target = self
        item.representedObject = conv
        if hasAFMBrief,
           let sparkleImg = NSImage(systemSymbolName: "sparkles", accessibilityDescription: "Apple FM Brief")?
            .withSymbolConfiguration(.init(paletteColors: [.systemPurple])) {
            item.image = sparkleImg
        }

        let submenu = NSMenu()
        let actions: [(String, Selector)]
        if hasAFMBrief {
            actions = [
                ("Copy Apple FM Brief", #selector(copyAFMBrief(_:))),
                ("Open Apple FM Brief (.md)", #selector(openAFMBrief(_:))),
                ("Copy Bee Summary", #selector(copySummary(_:))),
                ("Copy Verbatim Transcript", #selector(copyTranscript(_:))),
                ("Regenerate Apple FM Summary", #selector(summarizeWithAFM(_:)))
            ]
        } else {
            actions = [
                ("Copy Summary", #selector(copySummary(_:))),
                ("Copy Verbatim Transcript", #selector(copyTranscript(_:))),
                ("Generate On-Device Summary (Apple FM)", #selector(summarizeWithAFM(_:)))
            ]
        }
        for (title, sel) in actions {
            let sub = NSMenuItem(title: title, action: sel, keyEquivalent: "")
            sub.target = self
            sub.representedObject = conv
            submenu.addItem(sub)
        }

        submenu.addItem(NSMenuItem.separator())

        let fileActions: [(String, Selector)] = [
            ("Open Markdown Summary (.md)", #selector(openMarkdown(_:))),
            ("Open Transcript (.txt)", #selector(openTranscript(_:))),
            ("Reveal in Finder", #selector(revealInFinder(_:)))
        ]
        for (title, sel) in fileActions {
            let sub = NSMenuItem(title: title, action: sel, keyEquivalent: "")
            sub.target = self
            sub.representedObject = conv
            submenu.addItem(sub)
        }

        item.submenu = submenu
        return item
    }

    private func readAFMBriefFirstLine(for conv: BeeConversationItem) -> String? {
        let briefURL = URL(fileURLWithPath: BeeStore.shared.config.storageDir)
            .appendingPathComponent("conversations/\(conv.id)_afm_brief.md")
        guard let content = try? String(contentsOf: briefURL, encoding: .utf8) else {
            return nil
        }
        for rawLine in content.components(separatedBy: .newlines) {
            let trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty || trimmed.hasPrefix("#") || trimmed.hasPrefix("---") { continue }
            return trimmed
        }
        return nil
    }

    // MARK: - Quick Exports & Consolidated Settings Submenus

    private func buildQuickExportsMenu(store: BeeStore) -> NSMenuItem {
        let stats = store.exportStats
        let root = NSMenuItem(title: "Open Exports", action: nil, keyEquivalent: "")
        let sub = NSMenu()

        let folderDisplay = store.config.storageDir.replacingOccurrences(
            of: FileManager.default.homeDirectoryForCurrentUser.path,
            with: "~"
        )
        let openFolder = NSMenuItem(title: "Open Folder (\(folderDisplay))", action: #selector(openFolderInFinder), keyEquivalent: "")
        openFolder.target = self
        sub.addItem(openFolder)

        sub.addItem(NSMenuItem.separator())

        let shortcuts: [(String, String)] = [
            ("Todos Checklist (\(stats.todos))", "todos/todos.md"),
            ("Memory Facts (\(stats.facts))", "facts/facts.md"),
            ("Journals / Voice Notes Folder (\(stats.journals))", "journals"),
            ("Daily Summaries Folder (\(stats.dailies))", "daily")
        ]
        for (label, relPath) in shortcuts {
            let mi = NSMenuItem(title: label, action: #selector(openRelativeExport(_:)), keyEquivalent: "")
            mi.target = self
            mi.representedObject = relPath
            sub.addItem(mi)
        }

        root.submenu = sub
        return root
    }

    private func buildConnectionAndSettingsSubmenu(store: BeeStore, limit: Int) -> NSMenuItem {
        let root = NSMenuItem(title: "Connection & Sync Settings", action: nil, keyEquivalent: "")
        let sub = NSMenu()

        let endpointInfo = NSMenuItem(title: "Endpoint: \(store.config.endpoint)", action: nil, keyEquivalent: "")
        endpointInfo.isEnabled = false
        sub.addItem(endpointInfo)

        let verifyItem = NSMenuItem(title: "Verify Connection Now (GET /v1/me)", action: #selector(testConnection), keyEquivalent: "")
        verifyItem.target = self
        sub.addItem(verifyItem)

        sub.addItem(NSMenuItem.separator())

        let cloudItem = NSMenuItem(title: "Use Public Cloud API (No Terminal)", action: #selector(switchToPublicApi), keyEquivalent: "")
        cloudItem.target = self
        if !BeeConfig.isLocalProxyEndpoint(store.config.endpoint) { cloudItem.state = .on }
        sub.addItem(cloudItem)

        let proxyItem = NSMenuItem(title: "Use Local Proxy (127.0.0.1:8787)", action: #selector(switchToProxy), keyEquivalent: "")
        proxyItem.target = self
        if BeeConfig.isLocalProxyEndpoint(store.config.endpoint) { proxyItem.state = .on }
        sub.addItem(proxyItem)

        let tokenItem = NSMenuItem(title: "Set Bearer Token...", action: #selector(promptForToken), keyEquivalent: "")
        tokenItem.target = self
        sub.addItem(tokenItem)

        sub.addItem(NSMenuItem.separator())

        let freqItem = NSMenuItem(title: "Schedule: \(formatFrequency(store.config.syncIntervalMinutes))", action: nil, keyEquivalent: "")
        let freqSub = NSMenu()
        for (label, val) in [
            ("Every 1 minute", 1),
            ("Every 5 minutes (Recommended)", 5),
            ("Every 15 minutes", 15),
            ("Daily (24 hours)", 1440),
            ("Weekly", 10080),
            ("Manual Only", 0)
        ] {
            let fi = NSMenuItem(title: label, action: #selector(setFrequency(_:)), keyEquivalent: "")
            fi.target = self
            fi.tag = val
            if store.config.syncIntervalMinutes == val { fi.state = .on }
            freqSub.addItem(fi)
        }
        freqItem.submenu = freqSub
        sub.addItem(freqItem)

        let countItem = NSMenuItem(title: "Menu Display Limit: \(limit)", action: nil, keyEquivalent: "")
        let countSub = NSMenu()
        for opt in [5, 10, 15, 20, 25, 50, 100] {
            let ci = NSMenuItem(title: opt >= 100 ? "All (100)" : "\(opt) Conversations", action: #selector(setRecordingsCount(_:)), keyEquivalent: "")
            ci.target = self
            ci.tag = opt
            if limit == opt { ci.state = .on }
            countSub.addItem(ci)
        }
        countItem.submenu = countSub
        sub.addItem(countItem)

        let modeItem = NSMenuItem(title: "Menu Item Display: \(store.config.menuBarDisplayMode.displayName)", action: nil, keyEquivalent: "")
        let modeSub = NSMenu()
        for mode in MenuBarDisplayMode.allCases {
            let mi = NSMenuItem(title: mode.displayName, action: #selector(setMenuBarDisplayMode(_:)), keyEquivalent: "")
            mi.target = self
            mi.representedObject = mode.rawValue
            if store.config.menuBarDisplayMode == mode { mi.state = .on }
            modeSub.addItem(mi)
        }
        modeItem.submenu = modeSub
        sub.addItem(modeItem)

        let changeFolderItem = NSMenuItem(title: "Change Exports Folder...", action: #selector(changeStorageFolder), keyEquivalent: "")
        changeFolderItem.target = self
        sub.addItem(changeFolderItem)

        sub.addItem(NSMenuItem.separator())

        let iconStyleItem = NSMenuItem(title: "Menu Bar Icon: \(store.config.menuBarIconStyle.displayName)", action: nil, keyEquivalent: "")
        let iconSub = NSMenu()
        for shape in BeeMenuBarIconShape.allCases {
            let shi = NSMenuItem(title: shape.displayName, action: #selector(setMenuBarIconShape(_:)), keyEquivalent: "")
            shi.target = self
            shi.representedObject = shape.rawValue
            if store.config.menuBarIconShape == shape {
                shi.state = .on
            }
            iconSub.addItem(shi)
        }
        iconSub.addItem(NSMenuItem.separator())
        for style in BeeMenuBarIconStyle.allCases {
            let si = NSMenuItem(title: style.displayName, action: #selector(setMenuBarIconStyle(_:)), keyEquivalent: "")
            si.target = self
            si.representedObject = style.rawValue
            if !isRainbowMode && store.config.menuBarIconStyle == style {
                si.state = .on
            }
            iconSub.addItem(si)
        }
        iconStyleItem.submenu = iconSub
        sub.addItem(iconStyleItem)

        root.submenu = sub
        return root
    }

    private func buildActivityLogSubmenu(store: BeeStore) -> NSMenuItem {
        let root = NSMenuItem(title: "Status & Activity Log", action: nil, keyEquivalent: "")
        let sub = NSMenu()

        if store.activityLog.isEmpty {
            let empty = NSMenuItem(title: "No activity recorded yet", action: nil, keyEquivalent: "")
            empty.isEnabled = false
            sub.addItem(empty)
        } else {
            let tf = DateFormatter()
            tf.dateFormat = "HH:mm"
            for ev in store.activityLog.prefix(8) {
                let icon: String
                switch ev.level {
                case .success: icon = "✓"
                case .warning: icon = "⚠"
                case .error: icon = "✕"
                case .info: icon = "•"
                }
                let detailPart = ev.detail.isEmpty ? "" : " — \(ev.detail)"
                let title = "[\(tf.string(from: ev.timestamp))] \(icon) \(ev.title)\(detailPart)"
                let mi = NSMenuItem(title: formatSummaryLine(title, maxLength: 78), action: nil, keyEquivalent: "")
                mi.isEnabled = false
                sub.addItem(mi)
            }
        }

        sub.addItem(NSMenuItem.separator())

        let copyDiag = NSMenuItem(title: "Copy Diagnostics to Clipboard", action: #selector(copyDiagnostics), keyEquivalent: "")
        copyDiag.target = self
        sub.addItem(copyDiag)

        root.submenu = sub
        return root
    }

    // MARK: - Conversation Actions

    /// Copies the original Bee summary (under `## Summary` without the audio transcript) to the system clipboard.
    @objc func copySummary(_ sender: NSMenuItem) {
        guard let conv = sender.representedObject as? BeeConversationItem else { return }
        let summaryText = extractOriginalBeeSummary(conv)

        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(summaryText, forType: .string)
        showNotification(title: "Summary Copied", body: "\(conv.title) summary copied to clipboard.")
    }

    /// Copies the verbatim plain-text transcript (`transcripts/<id>_transcript.txt`) to the system clipboard.
    @objc func copyTranscript(_ sender: NSMenuItem) {
        guard let conv = sender.representedObject as? BeeConversationItem else { return }
        let store = BeeStore.shared
        let txtPath = conv.transcriptTextPath(storageDir: store.config.storageDir)

        guard FileManager.default.fileExists(atPath: txtPath),
              let content = try? String(contentsOfFile: txtPath, encoding: .utf8) else {
            showNotification(title: "Transcript Missing", body: "Verbatim transcript file not found.")
            return
        }

        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(content, forType: .string)
        showNotification(title: "Transcript Copied", body: "\(conv.title) transcript copied to clipboard.")
    }

    /// Opens the floating `SummaryProgressModal` to summarize the conversation transcript using on-device Apple Foundation Models
    /// and copies the complete response to the clipboard.
    @objc func pauseAutoAFMBatch() {
        BeeStore.shared.stopAutoAFMBatch()
        updateStatusItemAppearance()
    }

    @objc func copyAFMBrief(_ sender: NSMenuItem) {
        guard let conv = sender.representedObject as? BeeConversationItem else { return }
        let path = conv.afmBriefPath(storageDir: BeeStore.shared.config.storageDir)
        guard let content = try? String(contentsOfFile: path, encoding: .utf8), !content.isEmpty else {
            showNotification(title: "Brief Not Found", body: "No saved Apple FM brief was found for this conversation.")
            return
        }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(content, forType: .string)
        showNotification(title: "Apple FM Brief Copied", body: "Copied \(content.count) characters to clipboard.")
    }

    @objc func openAFMBrief(_ sender: NSMenuItem) {
        guard let conv = sender.representedObject as? BeeConversationItem else { return }
        BeeStore.shared.openFile(atPath: conv.afmBriefPath(storageDir: BeeStore.shared.config.storageDir))
    }

    @objc func summarizeWithAFM(_ sender: NSMenuItem) {
        guard let conv = sender.representedObject as? BeeConversationItem else { return }
        let store = BeeStore.shared

        let availability = AFMService.shared.checkAvailability()
        guard availability.isReady else {
            NSApp.activate(ignoringOtherApps: true)
            let alert = NSAlert()
            alert.messageText = availability.displayTitle
            alert.informativeText = availability.guidanceText
            alert.runModal()
            return
        }

        let sourceText = conv.buildCleanAFMTranscript(storageDir: store.config.storageDir)
        SummaryProgressModal.shared.startSummarization(
            conv: conv,
            sourceText: sourceText,
            storageDir: store.config.storageDir,
            prePrompt: store.config.summaryPrompt
        )
    }

    @objc func openMarkdown(_ sender: NSMenuItem) {
        guard let conv = sender.representedObject as? BeeConversationItem else { return }
        let store = BeeStore.shared
        store.openFile(atPath: conv.markdownPath(storageDir: store.config.storageDir))
    }

    @objc func openTranscript(_ sender: NSMenuItem) {
        guard let conv = sender.representedObject as? BeeConversationItem else { return }
        let store = BeeStore.shared
        store.openFile(atPath: conv.transcriptTextPath(storageDir: store.config.storageDir))
    }

    @objc func revealInFinder(_ sender: NSMenuItem) {
        guard let conv = sender.representedObject as? BeeConversationItem else { return }
        let store = BeeStore.shared
        store.revealInFinder(atPath: conv.transcriptTextPath(storageDir: store.config.storageDir))
    }

    // MARK: - Summary Parsing & Formatting Helpers

    /// Extracts the clean summary section from the original Bee JSON record (`c["summary"]`)
    /// or Markdown file, stripping YAML frontmatter and audio transcripts.
    private func extractOriginalBeeSummary(_ conv: BeeConversationItem) -> String {
        let store = BeeStore.shared
        var text = ""

        // 1. Read directly from the original Bee JSON record
        let jsonPath = conv.jsonPath(storageDir: store.config.storageDir)
        if FileManager.default.fileExists(atPath: jsonPath),
           let data = try? Data(contentsOf: URL(fileURLWithPath: jsonPath)),
           let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            let c = (json["conversation"] as? [String: Any]) ?? json
            if let s = c["summary"] as? String, !s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                text = s
            } else if let s = c["short_summary"] as? String, !s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                text = s
            }
        }

        // 2. Fallback to Markdown file if JSON is not available
        if text.isEmpty {
            let mdPath = conv.markdownPath(storageDir: store.config.storageDir)
            if FileManager.default.fileExists(atPath: mdPath),
               let mdContent = try? String(contentsOfFile: mdPath, encoding: .utf8) {
                text = mdContent
            }
        }

        if text.isEmpty {
            return conv.summarySnippet ?? conv.title
        }

        // Strip YAML frontmatter
        if text.hasPrefix("---") {
            let parts = text.components(separatedBy: "---")
            if parts.count >= 3 {
                text = parts.dropFirst(2).joined(separator: "---").trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }

        // Strip verbatim transcript section if attached
        for marker in ["## \u{1F399}\u{FE0F} Audio Transcript", "## \u{1F399}\u{FE0F} Transcript", "## Audio Transcript", "## Transcript"] {
            if let range = text.range(of: marker) {
                text = String(text[..<range.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }

        // Extract clean text under ## Summary / # Summary up to the next section heading
        let summaryHeadings = [
            "## Summary\n", "## Summary\r\n",
            "# Summary\n", "# Summary\r\n",
            "### Summary\n", "### Summary\r\n",
            "## \u{1F4CB} Executive Summary\n", "## \u{1F4CB} Executive Summary\r\n"
        ]

        for heading in summaryHeadings {
            if let range = text.range(of: heading) {
                var chunk = String(text[range.upperBound...])
                if let nextHeading = chunk.range(of: "\n## ") ?? chunk.range(of: "\n# ") {
                    chunk = String(chunk[..<nextHeading.lowerBound])
                }
                let cleaned = chunk.trimmingCharacters(in: .whitespacesAndNewlines)
                if !cleaned.isEmpty {
                    return cleaned
                }
            }
        }

        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Returns a clean summary string suitable for the hover preview panel and menu line extraction.
    private func getCleanSummary(conv: BeeConversationItem) -> String {
        let extracted = extractOriginalBeeSummary(conv)
        return extracted
            .replacingOccurrences(of: "## Summary", with: "")
            .replacingOccurrences(of: "##", with: "")
            .replacingOccurrences(of: "#", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Extracts the first non-empty content line from a summary block.
    private func extractFirstLine(_ text: String) -> String {
        let lines = text.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        for line in lines {
            if !line.isEmpty && !line.hasPrefix("---") && !line.hasPrefix("id:") && !line.hasPrefix("title:") {
                return line
            }
        }
        return ""
    }

    /// Truncates a single-line summary string with an ellipsis if it exceeds `maxLength`.
    private func formatSummaryLine(_ line: String, maxLength: Int) -> String {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.count > maxLength {
            return String(trimmed.prefix(maxLength - 3)) + "..."
        }
        return trimmed
    }

    private func formatFrequency(_ mins: Int) -> String {
        switch mins {
        case 0: return "Manual Only"
        case 1: return "Every 1 min"
        case 5: return "Every 5 min"
        case 15: return "Every 15 min"
        case 1440: return "Daily (24h)"
        case 10080: return "Weekly"
        default: return "Every \(mins) min"
        }
    }

    // MARK: - Settings & Sync Management Actions

    @objc func openFolderInFinder() {
        BeeStore.shared.openFolderInFinder()
    }

    @objc func changeStorageFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = true
        panel.prompt = "Choose Export Folder"
        if panel.runModal() == .OK, let url = panel.url {
            var updated = BeeStore.shared.config
            updated.storageDir = url.path
            BeeStore.shared.updateConfig(updated)
            showNotification(title: "Folder Updated", body: "Bee exports will now be saved to: \(url.path)")
        }
    }

    @objc func switchToProxy() {
        var updated = BeeStore.shared.config
        updated.endpoint = BeeConfig.defaultEndpoint
        BeeStore.shared.updateConfig(updated)
        showNotification(title: "Bee Connection", body: "Switched to Local Proxy (127.0.0.1:8787).")
    }

    @objc func switchToPublicApi() {
        var updated = BeeStore.shared.config
        updated.endpoint = BeeConfig.publicCloudEndpoint
        BeeStore.shared.updateConfig(updated)
        showNotification(title: "Bee Connection", body: "Switched to Public API.")
    }

    @objc func openRelativeExport(_ sender: NSMenuItem) {
        guard let rel = sender.representedObject as? String else { return }
        let fullPath = (BeeStore.shared.config.storageDir as NSString).appendingPathComponent(rel)
        BeeStore.shared.openFile(atPath: fullPath)
    }

    @objc func testConnection() {
        Task {
            let res = await BeeStore.shared.checkConnection()
            await MainActor.run {
                self.updateStatusButtonTooltip()
                let alert = NSAlert()
                alert.messageText = res.success ? "Connection Verified" : "Connection Failed"
                alert.informativeText = res.success
                    ? "\(res.message)\n\nEndpoint: \(BeeStore.shared.config.endpoint)"
                    : BeeStore.shared.friendlyErrorGuidance(for: res.message, endpoint: BeeStore.shared.config.endpoint)
                alert.runModal()
            }
        }
    }

    @objc func setFrequency(_ sender: NSMenuItem) {
        var updated = BeeStore.shared.config
        updated.syncIntervalMinutes = sender.tag
        BeeStore.shared.updateConfig(updated)
        showNotification(title: "Sync Schedule Updated", body: "Frequency set to \(formatFrequency(sender.tag)).")
    }

    @objc func setRecordingsCount(_ sender: NSMenuItem) {
        var updated = BeeStore.shared.config
        updated.maxItemsToShow = sender.tag
        BeeStore.shared.updateConfig(updated)
        let display = sender.tag >= 100 ? "all available" : "\(sender.tag)"
        showNotification(title: "Menu Updated", body: "Showing up to \(display) recordings in menu bar.")
    }

    @objc func setMenuBarDisplayMode(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let mode = MenuBarDisplayMode(rawValue: raw) else { return }
        BeeStore.shared.setMenuBarDisplayMode(mode)
        showNotification(title: "Menu Display Updated", body: "Row format set to \(mode.displayName).")
    }

    @objc func setMenuBarIconShape(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let shape = BeeMenuBarIconShape(rawValue: raw) else { return }
        BeeStore.shared.setMenuBarIconShape(shape)
        updateStatusItemAppearance()
    }

    @objc func setMenuBarIconStyle(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let style = BeeMenuBarIconStyle(rawValue: raw) else { return }
        if isRainbowMode { stopRainbowMode() }
        BeeStore.shared.setMenuBarIconStyle(style)
        updateStatusItemAppearance()
    }

    @objc func copyDiagnostics() {
        let text = BeeStore.shared.buildRedactedDiagnosticsText()
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        showNotification(title: "Diagnostics Copied", body: "Redacted status & activity log copied to clipboard.")
    }

    @objc func updateNow() {
        Task {
            let ok = await BeeStore.shared.performSync(fullArchive: false)
            await MainActor.run {
                self.updateStatusItemAppearance()
                if ok {
                    let report = BeeStore.shared.lastSyncReport
                    let stats = BeeStore.shared.exportStats
                    let newCount = report?.newOrUpdatedConversations ?? 0
                    let body = newCount > 0
                        ? "Synced \(newCount) new/updated conversation(s) (\(stats.conversations) total), \(stats.journals) journals, \(stats.todos) todos."
                        : "Everything is up to date (0 new items)."
                    showNotification(title: "Bee Sync Complete", body: body)
                } else {
                    let err = BeeStore.shared.lastSyncError ?? "Check your connection in the menu bar."
                    let guidance = BeeStore.shared.friendlyErrorGuidance(for: err, endpoint: BeeStore.shared.config.endpoint)
                    showNotification(title: "Bee Sync Failed", body: guidance)
                }
            }
        }
    }

    @objc func updateAll() {
        Task {
            let ok = await BeeStore.shared.performSync(fullArchive: true)
            await MainActor.run {
                self.updateStatusItemAppearance()
                if ok {
                    let report = BeeStore.shared.lastSyncReport
                    let stats = BeeStore.shared.exportStats
                    let newCount = report?.newOrUpdatedConversations ?? 0
                    showNotification(
                        title: "Full Archive Synced",
                        body: "Synced \(newCount) new/updated conversation(s) (\(stats.conversations) total), \(stats.journals) journals, \(stats.todos) todos."
                    )
                } else {
                    let err = BeeStore.shared.lastSyncError ?? "Check your connection in the menu bar."
                    let guidance = BeeStore.shared.friendlyErrorGuidance(for: err, endpoint: BeeStore.shared.config.endpoint)
                    showNotification(title: "Archive Sync Failed", body: guidance)
                }
            }
        }
    }

    @objc func openSetupWizard() {
        if wizardWindow == nil {
            let win = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 580, height: 540),
                styleMask: [.titled, .closable, .miniaturizable],
                backing: .buffered,
                defer: false
            )
            win.center()
            win.title = "The Bee Bar Setup Wizard"
            win.isReleasedWhenClosed = false
            self.wizardWindow = win
        }
        let view = SetupWizardView(store: BeeStore.shared) { [weak self] in
            self?.wizardWindow?.close()
            self?.updateStatusItemAppearance()
        }
        wizardWindow?.contentView = NSHostingView(rootView: view)
        wizardWindow?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    @objc func openPreferences() {
        if preferencesWindow == nil {
            let win = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 540, height: 600),
                styleMask: [.titled, .closable, .resizable, .miniaturizable],
                backing: .buffered,
                defer: false
            )
            win.center()
            win.title = "The Bee Bar Preferences"
            win.minSize = CGSize(width: 480, height: 500)
            win.isReleasedWhenClosed = false
            self.preferencesWindow = win
        }
        let rootView = SettingsView(store: BeeStore.shared) { [weak self] in
            self?.preferencesWindow?.close()
            self?.updateStatusItemAppearance()
        }
        preferencesWindow?.contentView = NSHostingView(rootView: rootView)
        BeeStore.shared.showingSettings = true
        preferencesWindow?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    @objc func quitApp() {
        NSApp.terminate(nil)
    }

    // MARK: - User Prompts & Notifications

    @objc func promptForToken() {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "Set Bee Developer Bearer Token"
        alert.informativeText = "Paste your Bee developer Bearer token ($BEE_TOKEN):"
        let input = NSTextField(frame: NSRect(x: 0, y: 0, width: 340, height: 26))
        input.stringValue = BeeStore.shared.config.token
        input.placeholderString = "Paste token here..."
        input.isEditable = true
        input.isSelectable = true
        alert.accessoryView = input

        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Paste from Clipboard")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = input

        let resp = alert.runModal()
        if resp == .alertFirstButtonReturn {
            var updated = BeeStore.shared.config
            updated.token = input.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            BeeStore.shared.updateConfig(updated)
            showNotification(title: "Token Saved", body: "Bearer token updated.")
        } else if resp == .alertSecondButtonReturn {
            if let clip = NSPasteboard.general.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines), !clip.isEmpty {
                var updated = BeeStore.shared.config
                updated.token = clip
                BeeStore.shared.updateConfig(updated)
                showNotification(title: "Token Pasted & Saved", body: "Bearer token updated from clipboard.")
            }
        }
    }

    private func showNotification(title: String, body: String) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        let req = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(req, withCompletionHandler: nil)
    }

    // MARK: - NSMenuDelegate (Left-Side Hover Summary Preview)

    func menu(_ menu: NSMenu, willHighlight item: NSMenuItem?) {
        guard let item = item, let conv = item.representedObject as? BeeConversationItem else {
            SummaryPreviewPanel.shared.hide()
            return
        }
        let cleanSummary = getCleanSummary(conv: conv)

        // Locate the active NSMenu window frame on screen
        var menuFrame = NSRect.zero
        for w in NSApp.windows {
            let className = String(describing: type(of: w))
            if className.contains("Menu") && w.isVisible && w.frame.width > 80 {
                menuFrame = w.frame
                break
            }
        }
        if menuFrame == .zero, let button = statusItem.button, let window = button.window {
            let buttonScreen = window.convertToScreen(button.frame)
            menuFrame = NSRect(x: buttonScreen.minX - 320, y: buttonScreen.minY - 420, width: 340, height: 420)
        }

        SummaryPreviewPanel.shared.show(for: conv, summary: cleanSummary, menuFrame: menuFrame)
    }

    func menuDidClose(_ menu: NSMenu) {
        statusItem.menu = nil
        SummaryPreviewPanel.shared.hide()
    }
}
