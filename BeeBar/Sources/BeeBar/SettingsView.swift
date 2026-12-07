//
//  SettingsView.swift
//  BeeBar
//
//  SwiftUI preferences view allowing users to configure the Bee API endpoint,
//  Bearer token, local exports folder, number of menu bar recordings to show,
//  on-device Apple Foundation Models availability, custom summary pre-prompt,
//  and background sync frequency.
//

import SwiftUI
import AppKit

/// Preference tabs.
enum SettingsTab: String, CaseIterable, Identifiable {
    case connection = "Connection & Proxy"
    case general = "Sync & Menu"
    case appleFM = "Apple FM"
    case activity = "Activity & Status"

    var id: String { rawValue }
}

/// Preferences window content view.
struct SettingsView: View {
    @ObservedObject var store: BeeStore
    var onClose: (() -> Void)? = nil

    // MARK: - State

    @State private var selectedTab: SettingsTab = .connection

    // Bee Connection State
    @State private var endpoint: String = ""
    @State private var token: String = ""
    @State private var isShowingToken: Bool = false
    @State private var testResultText: String? = nil
    @State private var testResultSucceeded: Bool = false
    @State private var isTesting: Bool = false
    @State private var copiedCommandBanner: String? = nil
    @State private var diagnosticsCopiedBanner: Bool = false

    // Sync & Menu State
    @State private var storageDir: String = ""
    @State private var syncInterval: Int = 5
    @State private var maxItemsToShow: Int = 15
    @State private var menuBarDisplayMode: MenuBarDisplayMode = .beeDefault
    @State private var entitySyncOptions: BeeEntitySyncOptions = BeeEntitySyncOptions()
    @State private var deletedItemsPolicy: DeletedItemsPolicy = .keepLocally
    @State private var menuBarIconStyle: BeeMenuBarIconStyle = .emoji
    @State private var menuBarIconShape: BeeMenuBarIconShape = .emoji
    @State private var iconPreviewClicks: [Date] = []
    @State private var rainbowUnlockedBanner: Bool = false

    // Apple FM State
    @State private var afmStatus: AFMAvailabilityStatus = AFMService.shared.checkAvailability()
    @State private var summaryPrompt: String = BeeConfig.defaultSummaryPrompt
    @State private var lastCheckedAt: Date? = nil
    @State private var isTestingAFM: Bool = false
    @State private var afmTestResult: String? = nil
    @State private var afmTestSucceeded: Bool = false
    @State private var autoSummarizeWithAFM: Bool = false
    @State private var pauseAutoSummarizeOnBattery: Bool = true

    // MARK: - Body

    var body: some View {
        VStack(spacing: 0) {
            // Header with Tab Selector
            headerBar
                .padding(.horizontal, 20)
                .padding(.top, 16)
                .padding(.bottom, 12)

            Divider()

            // Active Tab Content inside dynamic ScrollView
            ScrollView(.vertical, showsIndicators: true) {
                VStack(alignment: .leading, spacing: 18) {
                    switch selectedTab {
                    case .connection:
                        connectionTabContent
                    case .general:
                        syncAndMenuTabContent
                    case .appleFM:
                        appleFMTabContent
                    case .activity:
                        activityTabContent
                    }
                }
                .padding(20)
            }

            Divider()

            // Footer Bar with Actions
            footerBar
                .padding(.horizontal, 20)
                .padding(.vertical, 14)
        }
        .frame(minWidth: 500, idealWidth: 540, maxWidth: .infinity, minHeight: 520, idealHeight: 600, maxHeight: .infinity)
        .onAppear(perform: populateInitialValues)
    }

    // MARK: - Header Bar

    private var headerBar: some View {
        VStack(spacing: 12) {
            HStack {
                Text("The Bee Bar Settings")
                    .font(.title3)
                    .fontWeight(.semibold)

                Spacer()

                Button("Done") {
                    saveAndClose()
                }
                .buttonStyle(.borderedProminent)
                .tint(Color.amber)
                .controlSize(.small)
            }

            Picker("", selection: $selectedTab) {
                ForEach(SettingsTab.allCases) { tab in
                    Text(tab.rawValue).tag(tab)
                }
            }
            .pickerStyle(.segmented)
        }
    }

    // MARK: - Tab 1: Connection & Proxy Content

    private var connectionTabContent: some View {
        VStack(alignment: .leading, spacing: 16) {
            // Live Connection & Sync Status Card
            liveStatusCard

            // Connection Presets
            VStack(alignment: .leading, spacing: 6) {
                Text("Connection Mode")
                    .font(.subheadline)
                    .fontWeight(.semibold)

                VStack(alignment: .leading, spacing: 8) {
                    Button(action: {
                        endpoint = BeeConfig.publicCloudEndpoint
                    }) {
                        HStack(spacing: 6) {
                            Image(systemName: !BeeConfig.isLocalProxyEndpoint(endpoint) ? "checkmark.circle.fill" : "circle")
                                .foregroundColor(!BeeConfig.isLocalProxyEndpoint(endpoint) ? Color.amber : .secondary)
                            Text("Public Cloud API (Recommended — No Terminal)")
                        }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.regular)

                    Button(action: {
                        endpoint = BeeConfig.defaultEndpoint
                    }) {
                        HStack(spacing: 6) {
                            Image(systemName: BeeConfig.isLocalProxyEndpoint(endpoint) ? "checkmark.circle.fill" : "circle")
                                .foregroundColor(BeeConfig.isLocalProxyEndpoint(endpoint) ? Color.amber : .secondary)
                            Text("Local Proxy (8787 — CLI / Advanced)")
                        }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.regular)
                }

                VStack(alignment: .leading, spacing: 3) {
                    Text("No Terminal Required (Public Cloud API):")
                        .font(.caption)
                        .fontWeight(.semibold)
                    Text("1. Open the Bee iOS app → Settings.")
                        .font(.caption2)
                        .foregroundColor(.secondary)
                    Text("2. Tap App Version 5 times to unlock Developer Mode.")
                        .font(.caption2)
                        .foregroundColor(.secondary)
                    Text("3. Copy your Bearer Token, paste it below, and click Verify Connection.")
                        .font(.caption2)
                        .foregroundColor(.secondary)
                    Text("Note: Developer Mode token copy is currently iOS-only. Android users should use Local Proxy Mode via `bee login`.")
                        .font(.caption2)
                        .foregroundColor(.secondary)
                }
                .padding(.top, 4)
            }

            // Endpoint URL Input
            VStack(alignment: .leading, spacing: 4) {
                Text("API Endpoint URL")
                    .font(.caption)
                    .fontWeight(.medium)
                    .foregroundColor(.secondary)

                TextField(BeeConfig.defaultEndpoint, text: $endpoint)
                    .textFieldStyle(.roundedBorder)
            }

            // Bearer Token Input
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("Bearer Token ($BEE_TOKEN)")
                        .font(.caption)
                        .fontWeight(.medium)
                        .foregroundColor(.secondary)

                    Spacer()

                    Button("Paste") {
                        if let clip = NSPasteboard.general.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines), !clip.isEmpty {
                            self.token = clip
                        }
                    }
                    .buttonStyle(.borderless)
                    .font(.caption)
                    .foregroundColor(.accentColor)

                    Button(isShowingToken ? "Hide" : "Show") {
                        isShowingToken.toggle()
                    }
                    .buttonStyle(.borderless)
                    .font(.caption)
                    .foregroundColor(Color.amber)
                }

                if isShowingToken {
                    TextField("Leave blank if using Local Proxy", text: $token)
                        .textFieldStyle(.roundedBorder)
                } else {
                    SecureField("Leave blank if using Local Proxy", text: $token)
                        .textFieldStyle(.roundedBorder)
                }

                Text("Local Proxy mode automatically manages authentication. Token is only needed for Public Cloud API.")
                    .font(.caption2)
                    .foregroundColor(.secondary)
            }

            // Token Retrieval Helper Box (Collapsed for non-CLI users)
            DisclosureGroup("Advanced: Extract Token from macOS Keychain (CLI users)") {
                tokenRetrievalGuideCard
                    .padding(.top, 6)
            }
            .font(.caption)
            .fontWeight(.medium)

            // Test Connection Button & Status
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Button(action: testConnection) {
                        if isTesting {
                            HStack(spacing: 6) {
                                ProgressView().controlSize(.small)
                                Text("Testing Connection...")
                            }
                        } else {
                            Text("Verify Connection (GET /v1/me)")
                        }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.regular)
                    .disabled(isTesting)

                    Spacer()
                }

                if let res = testResultText {
                    Text(res)
                        .font(.callout)
                        .foregroundColor(testResultSucceeded ? .green : .red)
                        .padding(.vertical, 2)
                }
            }

            Divider()

            // Step-by-Step Proxy Setup Guide
            proxyStepByStepGuideCard
        }
    }

    // MARK: - Token Retrieval Guide Card

    private var tokenRetrievalGuideCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Image(systemName: "key.fill")
                    .foregroundColor(Color.amber)
                Text("Method 2: Extract Token Stored on Your Mac (Instant)")
                    .font(.caption)
                    .fontWeight(.semibold)
                Spacer()
            }

            Text("Because you already completed `bee login --qr` in Terminal, your Mac has already saved your authenticated token in the secure macOS Keychain.")
                .font(.caption2)
                .foregroundColor(.secondary)

            VStack(alignment: .leading, spacing: 4) {
                Text("Option A: Via Terminal")
                    .font(.caption2)
                    .fontWeight(.medium)

                Text("Run this command in Terminal:")
                    .font(.caption2)
                    .foregroundColor(.secondary)

                HStack {
                    Text("security find-generic-password -s \"bee-cli\" -a \"token:prod\" -w")
                        .font(.system(.caption2, design: .monospaced))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Color(NSColor.textBackgroundColor))
                        .cornerRadius(4)
                    Spacer()
                    copyButton(for: "security find-generic-password -s \"bee-cli\" -a \"token:prod\" -w")
                }

                Text("(macOS will display a system prompt asking you to enter your Mac user password to allow Keychain access, then print your full token). Copy and paste it into the Bearer Token field above.")
                    .font(.caption2)
                    .foregroundColor(.secondary)
            }
        }
        .padding(10)
        .background(Color(NSColor.controlBackgroundColor).opacity(0.6))
        .cornerRadius(8)
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(Color.secondary.opacity(0.2), lineWidth: 1)
        )
    }

    // MARK: - Proxy Setup Guide Card

    private var proxyStepByStepGuideCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Image(systemName: "questionmark.circle.fill")
                    .foregroundColor(Color.amber)
                Text("How to Set Up the Local Proxy Server")
                    .font(.headline)
                    .fontWeight(.semibold)
                Spacer()
                if let banner = copiedCommandBanner {
                    Text(banner)
                        .font(.caption)
                        .foregroundColor(.green)
                        .transition(.opacity)
                }
            }

            Text("The Bee local proxy (`bee proxy`) runs locally on your Mac at port 8787. It automatically signs all requests without requiring you to copy and paste API tokens.")
                .font(.caption)
                .foregroundColor(.secondary)

            VStack(alignment: .leading, spacing: 10) {
                // Step 1
                VStack(alignment: .leading, spacing: 3) {
                    Text("1. Install the Bee CLI (if needed)")
                        .font(.subheadline)
                        .fontWeight(.medium)
                    HStack {
                        Text("npm install -g @beeai/cli")
                            .font(.system(.caption, design: .monospaced))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Color(NSColor.textBackgroundColor))
                            .cornerRadius(4)
                        Spacer()
                        copyButton(for: "npm install -g @beeai/cli")
                    }
                }

                // Step 2
                VStack(alignment: .leading, spacing: 3) {
                    Text("2. Sign in with QR Code")
                        .font(.subheadline)
                        .fontWeight(.medium)
                    HStack {
                        Text("bee login --qr")
                            .font(.system(.caption, design: .monospaced))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Color(NSColor.textBackgroundColor))
                            .cornerRadius(4)
                        Spacer()
                        copyButton(for: "bee login --qr")
                    }
                    Text("Run this in Terminal, open your Bee mobile app, go to Settings, and scan the terminal QR code.")
                        .font(.caption2)
                        .foregroundColor(.secondary)
                }

                // Step 3
                VStack(alignment: .leading, spacing: 3) {
                    Text("3. Start the Local Proxy")
                        .font(.subheadline)
                        .fontWeight(.medium)
                    HStack {
                        Text("bee proxy")
                            .font(.system(.caption, design: .monospaced))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Color(NSColor.textBackgroundColor))
                            .cornerRadius(4)
                        Spacer()
                        copyButton(for: "bee proxy")
                    }
                    Text("The proxy will start on http://127.0.0.1:8787. Keep this Terminal tab open.")
                        .font(.caption2)
                        .foregroundColor(.secondary)
                }

                // Step 4
                VStack(alignment: .leading, spacing: 3) {
                    Text("4. Select 'Local Proxy (8787)' Above")
                        .font(.subheadline)
                        .fontWeight(.medium)
                    Text("Click the 'Local Proxy (8787)' button above. Leave the Bearer Token empty.")
                        .font(.caption2)
                        .foregroundColor(.secondary)
                }

                // Step 5
                VStack(alignment: .leading, spacing: 3) {
                    Text("5. Click 'Verify Connection'")
                        .font(.subheadline)
                        .fontWeight(.medium)
                    Text("Click the verify button to confirm The Bee Bar connects to your device profile.")
                        .font(.caption2)
                        .foregroundColor(.secondary)
                }
            }
            .padding(12)
            .background(Color(NSColor.controlBackgroundColor).opacity(0.6))
            .cornerRadius(8)
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .stroke(Color.secondary.opacity(0.2), lineWidth: 1)
            )
        }
    }

    private func copyButton(for command: String) -> some View {
        Button(action: {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(command, forType: .string)
            withAnimation {
                copiedCommandBanner = "Copied command!"
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
                withAnimation {
                    if self.copiedCommandBanner == "Copied command!" {
                        self.copiedCommandBanner = nil
                    }
                }
            }
        }) {
            HStack(spacing: 4) {
                Image(systemName: "doc.on.doc")
                Text("Copy")
            }
            .font(.caption)
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
    }

    // MARK: - Tab 2: Sync & Menu Content

    private var syncAndMenuTabContent: some View {
        VStack(alignment: .leading, spacing: 18) {
            // Number of Recordings in Menu
            VStack(alignment: .leading, spacing: 6) {
                Text("Menu Bar Recordings Display")
                    .font(.subheadline)
                    .fontWeight(.semibold)

                Picker("Recordings to Show in Menu:", selection: $maxItemsToShow) {
                    Text("5 recordings").tag(5)
                    Text("10 recordings").tag(10)
                    Text("15 recordings (Default)").tag(15)
                    Text("20 recordings").tag(20)
                    Text("25 recordings").tag(25)
                    Text("50 recordings").tag(50)
                    Text("All recordings (100)").tag(100)
                }
                .pickerStyle(.menu)

                Text("Sets how many recent Bee conversation recordings appear in the macOS menu bar dropdown.")
                    .font(.caption2)
                    .foregroundColor(.secondary)

                Picker("Conversation Row Display:", selection: $menuBarDisplayMode) {
                    ForEach(MenuBarDisplayMode.allCases, id: \.self) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }
                .pickerStyle(.menu)

                Text("Choose whether menu rows show the Bee title, an on-device AFM brief excerpt, date & time only, or cached AFM keywords.")
                    .font(.caption2)
                    .foregroundColor(.secondary)
            }

            Divider()

            // Storage Folder
            VStack(alignment: .leading, spacing: 6) {
                Text("Exports Storage Folder")
                    .font(.subheadline)
                    .fontWeight(.semibold)

                HStack {
                    TextField("~/Documents/Bee Exports", text: $storageDir)
                        .textFieldStyle(.roundedBorder)
                        .lineLimit(1)
                        .truncationMode(.middle)

                    Button("Browse...") {
                        chooseFolder()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.regular)

                    Button("Finder") {
                        let path = (storageDir as NSString).expandingTildeInPath
                        NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: path)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.regular)
                }

                Text("Where Markdown (.md) and raw JSON records are downloaded and stored.")
                    .font(.caption2)
                    .foregroundColor(.secondary)
            }

            Divider()

            // Background Sync Frequency
            VStack(alignment: .leading, spacing: 6) {
                Text("Background Sync Schedule")
                    .font(.subheadline)
                    .fontWeight(.semibold)

                Picker("Sync Frequency:", selection: $syncInterval) {
                    Text("Every 1 minute").tag(1)
                    Text("Every 5 minutes (Recommended)").tag(5)
                    Text("Every 15 minutes").tag(15)
                    Text("Daily (Every 24 hours)").tag(1440)
                    Text("Weekly").tag(10080)
                    Text("Manual Only (Disabled)").tag(0)
                }
                .pickerStyle(.menu)

                Text("The Bee Bar checks Bee's cloud servers on the selected schedule for new conversations and updates.")
                    .font(.caption2)
                    .foregroundColor(.secondary)
            }

            Divider()

            // Additional Bee Entities (P1)
            VStack(alignment: .leading, spacing: 6) {
                Text("Additional Bee Entities to Sync")
                    .font(.subheadline)
                    .fontWeight(.semibold)

                Toggle("Journals (Voice Notes)", isOn: $entitySyncOptions.journals)
                Toggle("Todos", isOn: $entitySyncOptions.todos)
                Toggle("Facts", isOn: $entitySyncOptions.facts)
                Toggle("Daily Summaries", isOn: $entitySyncOptions.dailySummaries)

                Text("Exports each enabled entity type into its own subfolder inside your Exports Storage Folder.")
                    .font(.caption2)
                    .foregroundColor(.secondary)
            }

            Divider()

            // Deleted Conversations Policy (P2)
            VStack(alignment: .leading, spacing: 6) {
                Text("When deleted in Bee")
                    .font(.subheadline)
                    .fontWeight(.semibold)

                Picker("Deleted Conversations:", selection: $deletedItemsPolicy) {
                    ForEach(DeletedItemsPolicy.allCases, id: \.self) { policy in
                        Text(policy.displayName).tag(policy)
                    }
                }
                .pickerStyle(.menu)

                Text(deletedItemsPolicy.helperText)
                    .font(.caption2)
                    .foregroundColor(.secondary)
            }

            Divider()

            // Menu Bar Icon Style & Easter Egg
            VStack(alignment: .leading, spacing: 8) {
                Text("Menu Bar Icon Style")
                    .font(.subheadline)
                    .fontWeight(.semibold)

                HStack(spacing: 12) {
                    Button(action: {
                        let now = Date()
                        iconPreviewClicks.append(now)
                        iconPreviewClicks = iconPreviewClicks.filter { now.timeIntervalSince($0) <= 3.0 }
                        if iconPreviewClicks.count >= 5 {
                            iconPreviewClicks.removeAll()
                            rainbowUnlockedBanner.toggle()
                            if let delegate = NSApp.delegate as? AppDelegate {
                                delegate.toggleRainbowMode()
                            }
                        }
                    }) {
                        Image(nsImage: BeeIcon.createBeeMenuBarIcon(
                            style: menuBarIconStyle,
                            state: .connected,
                            shape: menuBarIconShape,
                            appearance: NSApp.effectiveAppearance
                        ))
                        .frame(width: 28, height: 28)
                        .background(Color(NSColor.controlBackgroundColor))
                        .cornerRadius(6)
                        .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.secondary.opacity(0.25)))
                    }
                    .buttonStyle(.plain)
                    .help("Option-click the menu bar icon anytime to cycle styles.")

                    VStack(alignment: .leading, spacing: 8) {
                        Picker("Icon Shape:", selection: $menuBarIconShape) {
                            ForEach(BeeMenuBarIconShape.allCases, id: \.self) { shape in
                                Text(shape.displayName).tag(shape)
                            }
                        }
                        .pickerStyle(.menu)

                        Picker("Icon Style:", selection: $menuBarIconStyle) {
                            ForEach(BeeMenuBarIconStyle.allCases, id: \.self) { style in
                                Text(style.displayName).tag(style)
                            }
                        }
                        .pickerStyle(.menu)
                        .onChange(of: menuBarIconStyle) { _ in
                            rainbowUnlockedBanner = false
                            if let delegate = NSApp.delegate as? AppDelegate {
                                delegate.stopRainbowMode()
                            }
                        }
                    }
                }

                if rainbowUnlockedBanner {
                    Text("🐝 Rainbow Hive unlocked! (⌥-click menu bar icon to exit)")
                        .font(.caption2)
                        .foregroundColor(Color.amber)
                } else if menuBarIconStyle == .statusDynamic {
                    Text("Green: Connected · Blue: Syncing · Purple: Apple FM · Orange: Warning · Red: Offline")
                        .font(.caption2)
                        .foregroundColor(.secondary)
                } else {
                    Text("Tip: Hold Option (⌥) and click the menu bar 🐝 icon to cycle styles.")
                        .font(.caption2)
                        .foregroundColor(.secondary)
                }
            }
        }
    }

    // MARK: - Tab 3: Apple FM Content

    private var appleFMTabContent: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Apple Intelligence / AFM Availability")
                    .font(.subheadline)
                    .fontWeight(.semibold)

                HStack(spacing: 10) {
                    Circle()
                        .fill(afmStatus.isReady ? Color.green : Color.orange)
                        .frame(width: 9, height: 9)
                    Text(afmStatus.displayTitle)
                        .font(.callout)
                        .fontWeight(.medium)
                    Spacer()
                    if let checked = lastCheckedAt {
                        Text("Checked \(DateFormatter.localizedString(from: checked, dateStyle: .none, timeStyle: .medium))")
                            .font(.caption2)
                            .foregroundColor(.secondary)
                    }
                    Button("Refresh") {
                        refreshAFMAvailability()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)

                    Button(action: runAFMQuickTest) {
                        if isTestingAFM {
                            ProgressView().controlSize(.small)
                        } else {
                            Text("Test Model")
                        }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(isTestingAFM || !afmStatus.isReady)
                }
                .padding(10)
                .background(Color(NSColor.controlBackgroundColor).opacity(0.6))
                .cornerRadius(8)

                if let testRes = afmTestResult {
                    Text(testRes)
                        .font(.caption)
                        .foregroundColor(afmTestSucceeded ? .green : .red)
                }

                Text(afmStatus.guidanceText)
                    .font(.caption2)
                    .foregroundColor(.secondary)
            }

            Divider()

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Pre-Prompt / System Instructions")
                        .font(.subheadline)
                        .fontWeight(.semibold)
                    Spacer()
                    Button("Reset to Default") {
                        summaryPrompt = BeeConfig.defaultSummaryPrompt
                    }
                    .buttonStyle(.borderless)
                    .font(.caption)
                    .foregroundColor(Color.amber)
                }

                TextEditor(text: $summaryPrompt)
                    .font(.system(.caption, design: .monospaced))
                    .frame(minHeight: 180)
                    .padding(6)
                    .background(Color(NSColor.textBackgroundColor))
                    .cornerRadius(6)
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.secondary.opacity(0.25)))

                Text("Used by Apple Foundation Models for the final Executive Dossier synthesis pass.")
                    .font(.caption2)
                    .foregroundColor(.secondary)
            }

            Divider()

            // Automated Background Summarization
            VStack(alignment: .leading, spacing: 8) {
                Text("Automated Background Summarization")
                    .font(.subheadline)
                    .fontWeight(.semibold)

                Toggle("Automatically summarize all conversations (newest to oldest)", isOn: $autoSummarizeWithAFM)

                Toggle("Pause automatically on battery or Low Power Mode", isOn: $pauseAutoSummarizeOnBattery)

                let total = store.conversations.count
                let done = store.conversations.filter { store.afmBriefConversationIDs.contains($0.id) }.count
                Text("\(done) of \(total) conversations have Apple FM briefs")
                    .font(.caption)
                    .foregroundColor(.secondary)

                if let reason = store.batchPauseReason, !store.isAutoSummarizingBatch {
                    Text(reason)
                        .font(.caption2)
                        .foregroundColor(.orange)
                }

                if store.isAutoSummarizingBatch {
                    VStack(alignment: .leading, spacing: 6) {
                        ProgressView(
                            value: Double(store.batchSummaryCompletedCount),
                            total: Double(max(1, store.batchSummaryTotalCount))
                        )
                        .progressViewStyle(.linear)
                        .tint(Color.purple)

                        HStack {
                            Text("Summarizing (\(store.batchSummaryCompletedCount)/\(store.batchSummaryTotalCount)): \(store.batchSummaryCurrentTitle)")
                                .font(.caption2)
                                .foregroundColor(.secondary)
                                .lineLimit(1)
                            Spacer()
                            Button("Stop") {
                                store.stopAutoAFMBatch()
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                    }
                } else if done < total {
                    Button("Summarize All Missing Now (Newest → Oldest)") {
                        store.startAutoAFMBatch(ignorePowerGuard: true)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(!afmStatus.isReady)
                }
            }
        }
        .onAppear {
            refreshAFMAvailability()
        }
    }

    // MARK: - Live Status Card & Activity Tab

    private var liveStatusCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Circle()
                    .fill((store.isGeneratingSummary || store.isAutoSummarizingBatch) ? Color.purple : (store.isSyncing ? Color.blue : (store.isConnected ? Color.green : Color.red)))
                    .frame(width: 9, height: 9)
                Text(store.isGeneratingSummary ? "Generating On-Device Summary..." : (store.isAutoSummarizingBatch ? "Auto-Summarizing (\(store.batchSummaryCompletedCount)/\(store.batchSummaryTotalCount))..." : (store.isSyncing ? "Syncing..." : (store.isConnected ? (store.connectionDetails == "Connected: Bee Account" ? "Connected" : store.connectionDetails) : "Offline / Needs Setup"))))
                    .font(.subheadline)
                    .fontWeight(.semibold)
                Spacer()
                Button("Verify Now") {
                    Task { _ = await store.checkConnection() }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Button("Setup Wizard...") {
                    store.showingSettings = false
                    onClose?()
                    if let delegate = NSApp.delegate as? AppDelegate {
                        delegate.openSetupWizard()
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }

            HStack(spacing: 12) {
                Text("Last sync: \(store.lastSyncTimeText)")
                if let err = store.lastSyncError {
                    Text("• Error: \(err)")
                        .foregroundColor(.red)
                        .lineLimit(1)
                } else if let warnings = store.lastSyncReport?.warnings, !warnings.isEmpty {
                    Text("• \(warnings.count) warning(s)")
                        .foregroundColor(.orange)
                }
            }
            .font(.caption)
            .foregroundColor(.secondary)
        }
        .padding(12)
        .background(Color(NSColor.controlBackgroundColor).opacity(0.65))
        .cornerRadius(8)
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.secondary.opacity(0.2)))
    }

    private var activityTabContent: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Local Export Counts")
                        .font(.subheadline)
                        .fontWeight(.semibold)
                    Text("\(store.exportStats.conversations) conversations · \(store.exportStats.journals) journals · \(store.exportStats.todos) todos · \(store.exportStats.facts) facts · \(store.exportStats.dailies) daily")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
                Spacer()
                if diagnosticsCopiedBanner {
                    Text("Copied!")
                        .font(.caption)
                        .foregroundColor(.green)
                }
                Button("Copy Diagnostics") {
                    let text = store.buildRedactedDiagnosticsText()
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(text, forType: .string)
                    diagnosticsCopiedBanner = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
                        diagnosticsCopiedBanner = false
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }

            Divider()

            Text("Recent Activity")
                .font(.subheadline)
                .fontWeight(.semibold)

            if store.activityLog.isEmpty {
                Text("No sync activity recorded in this session yet.")
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .padding(.vertical, 8)
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(store.activityLog.prefix(15)) { ev in
                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: iconForLevel(ev.level))
                                .foregroundColor(colorForLevel(ev.level))
                                .font(.caption)
                                .padding(.top, 2)
                            VStack(alignment: .leading, spacing: 2) {
                                HStack {
                                    Text(ev.title)
                                        .font(.caption)
                                        .fontWeight(.medium)
                                    Spacer()
                                    Text(DateFormatter.localizedString(from: ev.timestamp, dateStyle: .none, timeStyle: .medium))
                                        .font(.caption2)
                                        .foregroundColor(.secondary)
                                }
                                if !ev.detail.isEmpty {
                                    Text(ev.detail)
                                        .font(.caption2)
                                        .foregroundColor(.secondary)
                                }
                            }
                        }
                        .padding(8)
                        .background(Color(NSColor.controlBackgroundColor).opacity(0.5))
                        .cornerRadius(6)
                    }
                }
            }
        }
    }

    private func iconForLevel(_ level: ActivityLevel) -> String {
        switch level {
        case .success: return "checkmark.circle.fill"
        case .warning: return "exclamationmark.triangle.fill"
        case .error: return "xmark.octagon.fill"
        case .info: return "info.circle.fill"
        }
    }

    private func colorForLevel(_ level: ActivityLevel) -> Color {
        switch level {
        case .success: return .green
        case .warning: return .orange
        case .error: return .red
        case .info: return .blue
        }
    }

    // MARK: - Footer Bar

    private var footerBar: some View {
        HStack {
            Button("Quit The Bee Bar") {
                NSApplication.shared.terminate(nil)
            }
            .buttonStyle(.bordered)
            .controlSize(.regular)

            Spacer()

            Button("Cancel") {
                store.showingSettings = false
                onClose?()
            }
            .buttonStyle(.borderless)

            Button("Save Settings") {
                saveAndClose()
            }
            .buttonStyle(.borderedProminent)
            .tint(Color.amber)
            .controlSize(.regular)
        }
    }

    // MARK: - Actions & Helpers

    private func populateInitialValues() {
        self.endpoint = store.config.endpoint
        self.token = store.config.token
        self.storageDir = store.config.storageDir
        self.syncInterval = store.config.syncIntervalMinutes
        self.maxItemsToShow = store.config.maxItemsToShow
        self.menuBarDisplayMode = store.config.menuBarDisplayMode
        self.entitySyncOptions = store.config.entitySyncOptions
        self.deletedItemsPolicy = store.config.deletedItemsPolicy
        self.menuBarIconStyle = store.config.menuBarIconStyle
        self.menuBarIconShape = store.config.menuBarIconShape
        self.summaryPrompt = store.config.summaryPrompt
        self.autoSummarizeWithAFM = store.config.autoSummarizeWithAFM
        self.pauseAutoSummarizeOnBattery = store.config.pauseAutoSummarizeOnBattery
        refreshAFMAvailability()
    }

    private func refreshAFMAvailability() {
        self.afmStatus = AFMService.shared.checkAvailability()
        self.lastCheckedAt = Date()
    }

    private func runAFMQuickTest() {
        isTestingAFM = true
        afmTestResult = nil
        afmTestSucceeded = false
        Task {
            do {
                let elapsed = try await AFMService.shared.runQuickSelfTest()
                await MainActor.run {
                    isTestingAFM = false
                    afmTestSucceeded = true
                    afmTestResult = String(format: "On-device model responded in %.1fs", elapsed)
                }
            } catch {
                await MainActor.run {
                    isTestingAFM = false
                    afmTestSucceeded = false
                    afmTestResult = error.localizedDescription
                }
            }
        }
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = true
        panel.prompt = "Choose Export Folder"
        if panel.runModal() == .OK, let url = panel.url {
            self.storageDir = url.path
        }
    }

    private func testConnection() {
        isTesting = true
        testResultText = nil
        testResultSucceeded = false

        let testCfg = BeeConfig(
            endpoint: endpoint.trimmingCharacters(in: .whitespacesAndNewlines),
            token: token.trimmingCharacters(in: .whitespacesAndNewlines),
            storageDir: storageDir,
            syncIntervalMinutes: syncInterval,
            maxItemsToShow: maxItemsToShow
        )
        let engine = BeeSyncEngine(config: testCfg)

        Task {
            let res = await engine.testConnection()
            await MainActor.run {
                self.isTesting = false
                self.testResultSucceeded = res.success
                self.testResultText = res.success ? "Success: \(res.message)" : "Failed: \(res.message)"
            }
        }
    }

    private func saveAndClose() {
        var updated = store.config
        updated.endpoint = endpoint.trimmingCharacters(in: .whitespacesAndNewlines)
        updated.token = token.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedDir = storageDir.trimmingCharacters(in: .whitespacesAndNewlines)
        updated.storageDir = trimmedDir.isEmpty
            ? BeeConfig.defaultStorageDirectory
            : (trimmedDir as NSString).expandingTildeInPath
        updated.syncIntervalMinutes = syncInterval
        updated.maxItemsToShow = maxItemsToShow
        updated.menuBarDisplayMode = menuBarDisplayMode
        updated.entitySyncOptions = entitySyncOptions
        updated.deletedItemsPolicy = deletedItemsPolicy
        updated.menuBarIconStyle = menuBarIconStyle
        updated.menuBarIconShape = menuBarIconShape
        updated.autoSummarizeWithAFM = autoSummarizeWithAFM
        updated.pauseAutoSummarizeOnBattery = pauseAutoSummarizeOnBattery
        updated.summaryPrompt = summaryPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        store.updateConfig(updated)
        if autoSummarizeWithAFM {
            store.startAutoAFMBatch()
        } else {
            store.stopAutoAFMBatch()
        }
        store.showingSettings = false
        onClose?()
    }
}

// MARK: - Brand Accent Color

extension Color {
    static let amber = Color(red: 245 / 255, green: 158 / 255, blue: 11 / 255)
}
