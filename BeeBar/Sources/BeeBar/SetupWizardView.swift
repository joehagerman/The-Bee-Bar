//
//  SetupWizardView.swift
//  BeeBar
//
//  Guided 5-step onboarding & reconfiguration wizard helping users connect The Bee Bar
//  to Bee's Public Cloud API (no terminal required) or Local Proxy, choose export &
//  deletion settings, optionally add Google Gemini, and run their first sync.
//

import SwiftUI
import AppKit

private enum WizardStep: Int, CaseIterable {
    case welcome = 0
    case connectionMode = 1
    case authenticate = 2
    case storageAndSync = 3
    case geminiAndFinish = 4

    var title: String {
        switch self {
        case .welcome: return "Welcome"
        case .connectionMode: return "Mode"
        case .authenticate: return "Connect"
        case .storageAndSync: return "Exports"
        case .geminiAndFinish: return "Finish"
        }
    }
}

private enum ConnectionChoice: String {
    case cloudAPI
    case localProxy
}

struct SetupWizardView: View {
    @ObservedObject var store: BeeStore
    var onComplete: () -> Void

    private let isAlreadyConfigured: Bool
    private let initialEndpoint: String
    private let initialChoice: ConnectionChoice
    private let initialToken: String

    @State private var step: WizardStep = .welcome
    @State private var choice: ConnectionChoice
    @State private var userSelectedModeManually: Bool = false

    // Connection fields
    @State private var token: String
    @State private var isShowingToken: Bool = false
    @State private var isTesting: Bool = false
    @State private var isConnectedVerified: Bool
    @State private var verificationMessage: String?
    @State private var proxyAutoDetected: Bool = false
    @State private var copiedCommand: String? = nil

    // Storage & Sync fields
    @State private var storageDir: String
    @State private var syncInterval: Int
    @State private var entitySyncOptions: BeeEntitySyncOptions
    @State private var deletedItemsPolicy: DeletedItemsPolicy

    // Gemini & Final Sync
    @State private var geminiApiKey: String
    @State private var isShowingGeminiKey: Bool = false
    @State private var isFinishingSync: Bool = false
    @State private var isSavingOnly: Bool = false
    @State private var syncCompletedSuccess: Bool = false
    @State private var syncFailedMessage: String? = nil

    @MainActor
    init(store: BeeStore, onComplete: @escaping () -> Void) {
        self.store = store
        self.onComplete = onComplete

        let cfg = store.config
        let trimmedEndpoint = cfg.endpoint.trimmingCharacters(in: .whitespacesAndNewlines)
        let configured = cfg.hasCompletedOnboarding || !cfg.token.isEmpty || BeeConfig.isLocalProxyEndpoint(trimmedEndpoint)
        let detectedChoice: ConnectionChoice = BeeConfig.isLocalProxyEndpoint(trimmedEndpoint) ? .localProxy : .cloudAPI

        self.isAlreadyConfigured = configured
        self.initialEndpoint = trimmedEndpoint
        self.initialChoice = detectedChoice
        self.initialToken = cfg.token

        _choice = State(initialValue: detectedChoice)
        _token = State(initialValue: cfg.token)
        _isConnectedVerified = State(initialValue: store.isConnected)
        _verificationMessage = State(initialValue: store.isConnected ? store.connectionDetails : nil)
        _storageDir = State(initialValue: cfg.storageDir)
        _syncInterval = State(initialValue: cfg.syncIntervalMinutes)
        _entitySyncOptions = State(initialValue: cfg.entitySyncOptions)
        _deletedItemsPolicy = State(initialValue: cfg.deletedItemsPolicy)
        _geminiApiKey = State(initialValue: cfg.geminiApiKey)
    }

    private var resolvedEndpoint: String {
        if choice == .cloudAPI {
            if !initialEndpoint.isEmpty && !BeeConfig.isLocalProxyEndpoint(initialEndpoint) {
                return initialEndpoint
            }
            return BeeConfig.publicCloudEndpoint
        } else {
            if !initialEndpoint.isEmpty && BeeConfig.isLocalProxyEndpoint(initialEndpoint) {
                return initialEndpoint
            }
            return BeeConfig.defaultEndpoint
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            stepHeader
                .padding(.horizontal, 24)
                .padding(.top, 18)
                .padding(.bottom, 14)

            Divider()

            ScrollView(.vertical, showsIndicators: true) {
                VStack(alignment: .leading, spacing: 16) {
                    switch step {
                    case .welcome:
                        welcomeStep
                    case .connectionMode:
                        connectionModeStep
                    case .authenticate:
                        authenticateStep
                    case .storageAndSync:
                        storageAndSyncStep
                    case .geminiAndFinish:
                        geminiAndFinishStep
                    }
                }
                .padding(24)
            }

            Divider()

            navigationFooter
                .padding(.horizontal, 24)
                .padding(.vertical, 14)
        }
        .frame(width: 580, height: 540)
        .onAppear(perform: probeLocalProxyInBackground)
    }

    // MARK: - Step Progress Header

    private var stepHeader: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Image(systemName: "sparkles.rectangle.stack.fill")
                    .font(.title2)
                    .foregroundColor(Color.amber)
                VStack(alignment: .leading, spacing: 2) {
                    Text("The Bee Bar Setup Wizard")
                        .font(.headline)
                    Text("Step \(step.rawValue + 1) of \(WizardStep.allCases.count): \(step.title)")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
                Spacer()
                if isConnectedVerified {
                    Label("Verified", systemImage: "checkmark.seal.fill")
                        .font(.caption)
                        .foregroundColor(.green)
                }
            }

            HStack(spacing: 8) {
                ForEach(WizardStep.allCases, id: \.rawValue) { s in
                    VStack(spacing: 4) {
                        Capsule()
                            .fill(s.rawValue <= step.rawValue ? Color.amber : Color.secondary.opacity(0.25))
                            .frame(height: 5)
                        Text(s.title)
                            .font(.caption2)
                            .foregroundColor(s == step ? .primary : .secondary)
                    }
                }
            }
        }
    }

    // MARK: - Step 1: Welcome

    private var welcomeStep: some View {
        VStack(alignment: .leading, spacing: 16) {
            if isAlreadyConfigured {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundColor(.green)
                    Text("Existing Configuration Loaded — your current settings are pre-filled.")
                        .font(.caption)
                        .fontWeight(.medium)
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.green.opacity(0.1))
                .cornerRadius(8)
            }

            Text("Keep a Clean Local Archive of Your Bee Data")
                .font(.title2)
                .fontWeight(.bold)

            Text("The Bee Bar runs quietly in your macOS menu bar and syncs your Bee conversations, verbatim transcripts, journals (voice notes), todos, facts, and daily briefs into local Markdown and JSON files.")
                .font(.body)
                .foregroundColor(.secondary)

            VStack(alignment: .leading, spacing: 10) {
                Label("How Syncing Works (Phone → Cloud → Mac)", systemImage: "arrow.triangle.2.circlepath.circle.fill")
                    .font(.subheadline)
                    .fontWeight(.semibold)
                    .foregroundColor(Color.amber)

                HStack(spacing: 10) {
                    flowBadge(icon: "waveform", title: "Bee Wearable", detail: "Streams via Bluetooth to phone")
                    Image(systemName: "arrow.right").foregroundColor(.secondary)
                    flowBadge(icon: "cloud.fill", title: "Bee Cloud", detail: "Transcribes & stores records")
                    Image(systemName: "arrow.right").foregroundColor(.secondary)
                    flowBadge(icon: "laptopcomputer", title: "Your Mac", detail: "Polls Cloud into Markdown")
                }

                Text("The Bee Bar polls Bee's cloud servers on your chosen schedule (never directly to your phone). All exported files remain privately on your Mac.")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
            .padding(14)
            .background(Color(NSColor.controlBackgroundColor).opacity(0.7))
            .cornerRadius(10)
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.secondary.opacity(0.2)))

            VStack(alignment: .leading, spacing: 6) {
                Label("Hover any menu item to preview its full summary without clicking.", systemImage: "cursorarrow.motionlines")
                Label("Click any conversation to copy its summary, or use the submenu for transcripts & Gemini briefs.", systemImage: "doc.on.clipboard")
                Label("Hold ⌘ and drag the Bee icon in your menu bar to reposition it.", systemImage: "command")
            }
            .font(.caption)
            .foregroundColor(.secondary)
        }
    }

    private func flowBadge(icon: String, title: String, detail: String) -> some View {
        VStack(spacing: 4) {
            Image(systemName: icon)
                .font(.title3)
                .foregroundColor(Color.amber)
            Text(title)
                .font(.caption)
                .fontWeight(.semibold)
            Text(detail)
                .font(.caption2)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(8)
        .background(Color(NSColor.textBackgroundColor).opacity(0.6))
        .cornerRadius(8)
    }

    // MARK: - Step 2: Connection Mode

    private var connectionModeStep: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Choose How to Connect to Bee")
                .font(.title3)
                .fontWeight(.bold)

            Text("You do not need Terminal or npm if you use the Bee iOS app. Pick the method that fits your setup:")
                .font(.callout)
                .foregroundColor(.secondary)

            modeCard(
                mode: .cloudAPI,
                title: "Public Cloud API (Recommended — No Terminal)",
                badge: (isAlreadyConfigured && initialChoice == .cloudAPI) ? "Current Setup" : "Easiest for iOS",
                description: "Connects directly to Bee's cloud API using a Bearer Token copied from Developer Mode inside the Bee iOS app. Zero command-line tools required."
            )

            modeCard(
                mode: .localProxy,
                title: "Local Proxy Server (127.0.0.1:8787)",
                badge: (isAlreadyConfigured && initialChoice == .localProxy) ? "Current Setup" : (proxyAutoDetected ? "Proxy Detected!" : "CLI / Android"),
                description: "Routes requests through `bee proxy` running locally via `@beeai/cli`. Best if you use Android, already use the Bee CLI, or want automatic Keychain token refresh."
            )

            if proxyAutoDetected {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.circle.fill").foregroundColor(.green)
                    Text("A running local Bee proxy was detected on port 8787!")
                        .font(.caption)
                        .foregroundColor(.green)
                }
                .padding(.top, 2)
            }
        }
    }

    private func modeCard(mode: ConnectionChoice, title: String, badge: String, description: String) -> some View {
        let isSelected = (choice == mode)
        return Button(action: {
            userSelectedModeManually = true
            choice = mode
            if mode == initialChoice && store.isConnected && (mode == .localProxy || token == initialToken) {
                isConnectedVerified = true
                verificationMessage = store.connectionDetails
            } else {
                isConnectedVerified = false
                verificationMessage = nil
            }
        }) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundColor(isSelected ? Color.amber : .secondary)
                    .padding(.top, 2)

                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(title)
                            .font(.subheadline)
                            .fontWeight(.semibold)
                            .foregroundColor(.primary)
                        Spacer()
                        Text(badge)
                            .font(.caption2)
                            .fontWeight(.medium)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 2)
                            .background(isSelected ? Color.amber.opacity(0.2) : Color.secondary.opacity(0.15))
                            .foregroundColor(isSelected ? Color.amber : .secondary)
                            .cornerRadius(6)
                    }
                    Text(description)
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(isSelected ? Color.amber.opacity(0.08) : Color(NSColor.controlBackgroundColor).opacity(0.6))
            .cornerRadius(10)
            .overlay(
                RoundedRectangle(cornerRadius: 10)
                    .stroke(isSelected ? Color.amber : Color.secondary.opacity(0.25), lineWidth: isSelected ? 1.5 : 1)
            )
        }
        .buttonStyle(.plain)
    }

    // MARK: - Step 3: Authenticate & Verify

    private var authenticateStep: some View {
        VStack(alignment: .leading, spacing: 14) {
            if choice == .cloudAPI {
                Text("Connect via Public Cloud API")
                    .font(.title3)
                    .fontWeight(.bold)

                VStack(alignment: .leading, spacing: 6) {
                    Text("1. Open the Bee app on your iPhone and go to **Settings**.")
                    Text("2. Tap the **App Version** row 5 times to unlock **Developer Mode**.")
                    Text("3. Open Developer Mode, copy your **Bearer Token**, and paste it below.")
                    Text("Tip: Already signed into `bee` CLI? You can also copy your Mac Keychain token with the command in Preferences.")
                        .font(.caption2)
                        .foregroundColor(.secondary)
                        .padding(.top, 2)
                }
                .font(.caption)
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color(NSColor.controlBackgroundColor).opacity(0.6))
                .cornerRadius(8)

                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Bee Bearer Token")
                            .font(.caption)
                            .fontWeight(.semibold)
                        if !initialToken.isEmpty && token == initialToken {
                            Text("(Existing token loaded)")
                                .font(.caption2)
                                .foregroundColor(.secondary)
                        }
                        Spacer()
                        Button("Paste from Clipboard") {
                            if let clip = NSPasteboard.general.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines), !clip.isEmpty {
                                token = clip
                            }
                        }
                        .buttonStyle(.borderless)
                        .font(.caption)

                        Button(isShowingToken ? "Hide" : "Show") {
                            isShowingToken.toggle()
                        }
                        .buttonStyle(.borderless)
                        .font(.caption)
                        .foregroundColor(Color.amber)
                    }

                    if isShowingToken {
                        TextField("Paste your Bearer token...", text: $token)
                            .textFieldStyle(.roundedBorder)
                            .onChange(of: token) { newValue in
                                if newValue == initialToken && choice == initialChoice && store.isConnected {
                                    isConnectedVerified = true
                                    verificationMessage = store.connectionDetails
                                } else {
                                    isConnectedVerified = false
                                    verificationMessage = nil
                                }
                            }
                    } else {
                        SecureField("Paste your Bearer token...", text: $token)
                            .textFieldStyle(.roundedBorder)
                            .onChange(of: token) { newValue in
                                if newValue == initialToken && choice == initialChoice && store.isConnected {
                                    isConnectedVerified = true
                                    verificationMessage = store.connectionDetails
                                } else {
                                    isConnectedVerified = false
                                    verificationMessage = nil
                                }
                            }
                    }
                }
            } else {
                Text("Connect via Local Proxy (Port 8787)")
                    .font(.title3)
                    .fontWeight(.bold)

                Text("Run these three commands in Terminal, keeping the third command open:")
                    .font(.caption)
                    .foregroundColor(.secondary)

                VStack(alignment: .leading, spacing: 8) {
                    commandRow(stepLabel: "1. Install CLI", cmd: "npm install -g @beeai/cli")
                    commandRow(stepLabel: "2. Pair with QR", cmd: "bee login --qr")
                    commandRow(stepLabel: "3. Start Proxy", cmd: "bee proxy")
                }
                .padding(12)
                .background(Color(NSColor.controlBackgroundColor).opacity(0.6))
                .cornerRadius(8)

                if let copied = copiedCommand {
                    Text("Copied `\(copied)` to clipboard.")
                        .font(.caption2)
                        .foregroundColor(.green)
                }
            }

            Divider()

            HStack(spacing: 12) {
                Button(action: runVerification) {
                    if isTesting {
                        HStack(spacing: 6) {
                            ProgressView().controlSize(.small)
                            Text("Verifying...")
                        }
                    } else {
                        Label("Test & Verify Connection", systemImage: "bolt.horizontal.circle.fill")
                    }
                }
                .buttonStyle(.borderedProminent)
                .tint(Color.amber)
                .disabled(isTesting || (choice == .cloudAPI && token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty))

                if let msg = verificationMessage {
                    HStack(spacing: 6) {
                        Image(systemName: isConnectedVerified ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        Text(msg)
                            .lineLimit(2)
                    }
                    .font(.caption)
                    .foregroundColor(isConnectedVerified ? .green : .red)
                }
            }
        }
    }

    private func commandRow(stepLabel: String, cmd: String) -> some View {
        HStack {
            Text(stepLabel)
                .font(.caption)
                .fontWeight(.medium)
                .frame(width: 90, alignment: .leading)
            Text(cmd)
                .font(.system(.caption, design: .monospaced))
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Color(NSColor.textBackgroundColor))
                .cornerRadius(4)
            Spacer()
            Button("Copy") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(cmd, forType: .string)
                copiedCommand = cmd
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
    }

    // MARK: - Step 4: Storage, Entities & Deletion Policy

    private var storageAndSyncStep: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Choose Where & What to Export")
                .font(.title3)
                .fontWeight(.bold)

            VStack(alignment: .leading, spacing: 6) {
                Text("Exports Folder (Tip: Point to Obsidian Vault, iCloud, or Google Drive)")
                    .font(.caption)
                    .fontWeight(.semibold)
                HStack {
                    TextField("~/Documents/Bee Exports", text: $storageDir)
                        .textFieldStyle(.roundedBorder)
                    Button("Choose...") {
                        let panel = NSOpenPanel()
                        panel.canChooseFiles = false
                        panel.canChooseDirectories = true
                        panel.canCreateDirectories = true
                        let expanded = (storageDir as NSString).expandingTildeInPath
                        if FileManager.default.fileExists(atPath: expanded) {
                            panel.directoryURL = URL(fileURLWithPath: expanded)
                        }
                        if panel.runModal() == .OK, let url = panel.url {
                            storageDir = url.path
                        }
                    }
                    .buttonStyle(.bordered)
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("Data Types to Sync")
                    .font(.caption)
                    .fontWeight(.semibold)

                HStack(spacing: 20) {
                    VStack(alignment: .leading, spacing: 4) {
                        Toggle("Conversations (Always On)", isOn: .constant(true)).disabled(true)
                        Toggle("Journals (Voice Notes)", isOn: $entitySyncOptions.journals)
                        Toggle("Todos", isOn: $entitySyncOptions.todos)
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Toggle("Facts (Memory Bank)", isOn: $entitySyncOptions.facts)
                        Toggle("Daily Summaries", isOn: $entitySyncOptions.dailySummaries)
                    }
                }
                .font(.callout)
            }

            HStack(spacing: 16) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Check Bee Cloud Every")
                        .font(.caption)
                        .fontWeight(.semibold)
                    Picker("", selection: $syncInterval) {
                        Text("Every 1 minute").tag(1)
                        Text("Every 5 minutes (Recommended)").tag(5)
                        Text("Every 15 minutes").tag(15)
                        Text("Daily (24 hours)").tag(1440)
                        Text("Weekly").tag(10080)
                        Text("Manual Only").tag(0)
                        if ![1, 5, 15, 1440, 10080, 0].contains(syncInterval) {
                            Text("Custom (\(syncInterval) min)").tag(syncInterval)
                        }
                    }
                    .labelsHidden()
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text("When Deleted in Bee App")
                        .font(.caption)
                        .fontWeight(.semibold)
                    Picker("", selection: $deletedItemsPolicy) {
                        ForEach(DeletedItemsPolicy.allCases, id: \.self) { p in
                            Text(p.displayName).tag(p)
                        }
                    }
                    .labelsHidden()
                }
            }

            Text(deletedItemsPolicy.helperText)
                .font(.caption2)
                .foregroundColor(.secondary)
        }
    }

    // MARK: - Step 5: Optional Gemini & Finish

    private var geminiAndFinishStep: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Optional: Add Google Gemini Summaries")
                .font(.title3)
                .fontWeight(.bold)

            Text("Want executive intelligence dossiers generated on demand from any transcript? Paste a free or paid Google AI Studio API key below—or leave it blank and configure it anytime in Preferences.")
                .font(.caption)
                .foregroundColor(.secondary)

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Google Gemini API Key (Optional)")
                        .font(.caption)
                        .fontWeight(.semibold)
                    if !geminiApiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Text("(Configured)")
                            .font(.caption2)
                            .foregroundColor(.green)
                    }
                    Spacer()
                    Button("Paste") {
                        if let clip = NSPasteboard.general.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines), !clip.isEmpty {
                            geminiApiKey = clip
                        }
                    }
                    .buttonStyle(.borderless)
                    .font(.caption)

                    Button(isShowingGeminiKey ? "Hide" : "Show") {
                        isShowingGeminiKey.toggle()
                    }
                    .buttonStyle(.borderless)
                    .font(.caption)
                    .foregroundColor(Color.amber)
                }
                if isShowingGeminiKey {
                    TextField("Leave blank to skip (AIzaSy...)", text: $geminiApiKey)
                        .textFieldStyle(.roundedBorder)
                } else {
                    SecureField("Leave blank to skip (AIzaSy...)", text: $geminiApiKey)
                        .textFieldStyle(.roundedBorder)
                }
            }

            Divider()

            VStack(alignment: .leading, spacing: 6) {
                Text("Ready to Sync Summary")
                    .font(.subheadline)
                    .fontWeight(.semibold)
                Text("• Mode: \(choice == .cloudAPI ? "Public Cloud API" : "Local Proxy (\(resolvedEndpoint))")")
                Text("• Folder: \(storageDir)")
                Text("• Schedule: \(formatSchedule(syncInterval))")
                Text("• Deletions: \(deletedItemsPolicy.displayName)")
            }
            .font(.caption)
            .foregroundColor(.secondary)
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(NSColor.controlBackgroundColor).opacity(0.6))
            .cornerRadius(8)

            if isFinishingSync {
                VStack(alignment: .leading, spacing: 6) {
                    ProgressView(value: store.syncProgress)
                        .progressViewStyle(.linear)
                        .tint(Color.amber)
                    Text(store.syncMessage.isEmpty ? "Running your first sync..." : store.syncMessage)
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            } else if syncCompletedSuccess {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundColor(.green)
                    Text("Connected and synced \(store.exportStats.conversations) conversations, \(store.exportStats.journals) journals, \(store.exportStats.todos) todos!")
                        .font(.caption)
                        .foregroundColor(.green)
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.green.opacity(0.1))
                .cornerRadius(8)
            } else if let err = syncFailedMessage {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 6) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundColor(.red)
                        Text(err)
                            .font(.caption)
                            .foregroundColor(.red)
                    }
                    HStack(spacing: 10) {
                        Button("Retry Sync") { finishAndSync() }
                            .buttonStyle(.borderedProminent)
                            .tint(Color.amber)
                            .controlSize(.small)
                        Button("Back to Connect") {
                            syncFailedMessage = nil
                            step = .authenticate
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        Button("Close Anyway") { onComplete() }
                            .buttonStyle(.borderless)
                            .controlSize(.small)
                    }
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.red.opacity(0.08))
                .cornerRadius(8)
            }
        }
    }

    // MARK: - Navigation Footer

    private var navigationFooter: some View {
        HStack {
            if step != .welcome {
                Button("Back") {
                    syncCompletedSuccess = false
                    syncFailedMessage = nil
                    if let prev = WizardStep(rawValue: step.rawValue - 1) {
                        step = prev
                    }
                }
                .buttonStyle(.bordered)
                .disabled(isFinishingSync || isSavingOnly)
            } else {
                Button(isAlreadyConfigured ? "Cancel" : "Skip Setup") {
                    if isAlreadyConfigured {
                        onComplete()
                    } else {
                        markOnboardingSkippedAndClose()
                    }
                }
                .buttonStyle(.borderless)
                .foregroundColor(.secondary)
            }

            Spacer()

            if step != .geminiAndFinish {
                Button("Next") {
                    if let next = WizardStep(rawValue: step.rawValue + 1) {
                        step = next
                    }
                }
                .buttonStyle(.borderedProminent)
                .tint(Color.amber)
            } else if syncCompletedSuccess {
                Button("Done") {
                    onComplete()
                }
                .buttonStyle(.borderedProminent)
                .tint(.green)
            } else {
                HStack(spacing: 10) {
                    if isAlreadyConfigured {
                        Button(isSavingOnly ? "Saving..." : "Save Only") {
                            saveOnlyAndClose()
                        }
                        .buttonStyle(.bordered)
                        .disabled(isFinishingSync || isSavingOnly)
                    }

                    Button(isFinishingSync ? "Syncing..." : "Save & Sync Now") {
                        finishAndSync()
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Color.amber)
                    .disabled(isFinishingSync || isSavingOnly)
                }
            }
        }
    }

    // MARK: - Helpers

    private func formatSchedule(_ minutes: Int) -> String {
        switch minutes {
        case 0: return "Manual Only"
        case 1: return "Every 1 minute"
        case 5: return "Every 5 minutes (Recommended)"
        case 15: return "Every 15 minutes"
        case 1440: return "Daily (24 hours)"
        case 10080: return "Weekly"
        default: return "Every \(minutes) minutes"
        }
    }

    private func probeLocalProxyInBackground() {
        Task {
            var proxyCfg = store.config
            proxyCfg.endpoint = BeeConfig.defaultEndpoint
            proxyCfg.token = ""
            let res = await BeeSyncEngine(config: proxyCfg).testConnection()
            await MainActor.run {
                proxyAutoDetected = res.success
                if res.success && !isAlreadyConfigured && !userSelectedModeManually && token.isEmpty {
                    choice = .localProxy
                }
            }
        }
    }

    private func runVerification() {
        isTesting = true
        verificationMessage = nil

        var testCfg = store.config
        testCfg.endpoint = resolvedEndpoint
        testCfg.token = (choice == .cloudAPI) ? token.trimmingCharacters(in: .whitespacesAndNewlines) : ""

        Task {
            let res = await BeeSyncEngine(config: testCfg).testConnection()
            await MainActor.run {
                isTesting = false
                isConnectedVerified = res.success
                verificationMessage = res.success
                    ? res.message
                    : store.friendlyErrorGuidance(for: res.message, endpoint: testCfg.endpoint)
            }
        }
    }

    private func buildUpdatedConfig() -> BeeConfig {
        var updated = store.config
        updated.endpoint = resolvedEndpoint
        if choice == .cloudAPI {
            updated.token = token.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let trimmedDir = storageDir.trimmingCharacters(in: .whitespacesAndNewlines)
        updated.storageDir = trimmedDir.isEmpty
            ? BeeConfig.defaultStorageDirectory
            : (trimmedDir as NSString).expandingTildeInPath
        updated.syncIntervalMinutes = syncInterval
        updated.entitySyncOptions = entitySyncOptions
        updated.deletedItemsPolicy = deletedItemsPolicy
        updated.geminiApiKey = geminiApiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        updated.hasCompletedOnboarding = true
        return updated
    }

    private func markOnboardingSkippedAndClose() {
        var updated = store.config
        updated.hasCompletedOnboarding = true
        store.updateConfig(updated)
        onComplete()
    }

    private func saveOnlyAndClose() {
        isSavingOnly = true
        let updated = buildUpdatedConfig()
        Task {
            await store.applyConfig(updated, verifyConnection: true)
            await MainActor.run {
                isSavingOnly = false
                onComplete()
            }
        }
    }

    private func finishAndSync() {
        isFinishingSync = true
        syncFailedMessage = nil
        syncCompletedSuccess = false

        let updated = buildUpdatedConfig()
        Task {
            await store.applyConfig(updated, verifyConnection: true)
            let ok = await store.performSync(fullArchive: false)
            await MainActor.run {
                isFinishingSync = false
                if ok {
                    syncCompletedSuccess = true
                } else {
                    let err = store.lastSyncError ?? "Sync failed."
                    syncFailedMessage = store.friendlyErrorGuidance(for: err, endpoint: updated.endpoint)
                }
            }
        }
    }
}
