//
//  SummaryProgressModal.swift
//  BeeBar
//
//  Interactive floating HUD terminal console that displays real-time descriptive logging
//  of payloads and network communication while summarizing a conversation with Apple Foundation Models.
//  Provides both a live Terminal Log view and a formatted Summary Preview tab,
//  copies the full response to the system clipboard upon completion, and manages a 5-second
//  auto-dismiss countdown bar with pause and re-copy capabilities.
//

import AppKit

/// Interactive floating modal controller for Apple FM AI summarization with terminal streaming.
@MainActor
public final class SummaryProgressModal: NSObject {
    public static let shared = SummaryProgressModal()

    // MARK: - Layout & Timing Constants

    private let panelWidth: CGFloat = 560
    private let panelHeight: CGFloat = 450
    private let timerTickInterval: Double = 0.05

    // MARK: - UI Elements

    private var panel: NSPanel!
    private var visualEffect: NSVisualEffectView!
    private var titleLabel: NSTextField!
    private var subtitleLabel: NSTextField!
    private var modeSegmentedControl: NSSegmentedControl!

    private var terminalScrollView: NSScrollView!
    private var terminalTextView: NSTextView!

    private var previewScrollView: NSScrollView!
    private var previewTextView: NSTextView!

    private var statusLabel: NSTextField!
    private var progressBar: NSProgressIndicator!
    private var openFileButton: NSButton!
    private var revealInFinderButton: NSButton!
    private var copyAgainButton: NSButton!
    private var lastSavedFilePath: String = ""
    private var actionButton: NSButton!

    // MARK: - State

    private var currentTask: Task<Void, Never>?
    private var activeSessionID = UUID()
    private var lastGeneratedSummary: String = ""

    // MARK: - Initialization

    override private init() {
        super.init()
        setupUI()
    }

    private func setupUI() {
        panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: panelWidth, height: panelHeight),
            styleMask: [.titled, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.level = .floating
        panel.title = "Apple FM Summary Console"
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.isMovableByWindowBackground = true

        visualEffect = NSVisualEffectView(frame: NSRect(x: 0, y: 0, width: panelWidth, height: panelHeight))
        visualEffect.material = .popover
        visualEffect.blendingMode = .behindWindow
        visualEffect.state = .active
        visualEffect.wantsLayer = true
        visualEffect.layer?.cornerRadius = 14
        visualEffect.layer?.masksToBounds = true
        visualEffect.layer?.borderColor = NSColor.separatorColor.withAlphaComponent(0.25).cgColor
        visualEffect.layer?.borderWidth = 1.0

        // 1. Header Title
        titleLabel = NSTextField(labelWithString: "Apple FM Summary Console")
        titleLabel.font = NSFont.systemFont(ofSize: 15, weight: .bold)
        titleLabel.textColor = .labelColor
        titleLabel.frame = NSRect(x: 20, y: panelHeight - 38, width: 280, height: 22)
        visualEffect.addSubview(titleLabel)

        // 2. Subtitle
        subtitleLabel = NSTextField(labelWithString: "")
        subtitleLabel.font = NSFont.systemFont(ofSize: 11, weight: .regular)
        subtitleLabel.textColor = .secondaryLabelColor
        subtitleLabel.frame = NSRect(x: 20, y: panelHeight - 56, width: 280, height: 16)
        visualEffect.addSubview(subtitleLabel)

        // 3. Tab Selector (Terminal Log vs Summary Preview)
        modeSegmentedControl = NSSegmentedControl(labels: ["Terminal Log", "Summary Preview"], trackingMode: .selectOne, target: self, action: #selector(handleTabSwitch))
        modeSegmentedControl.selectedSegment = 0
        modeSegmentedControl.controlSize = .small
        modeSegmentedControl.frame = NSRect(x: panelWidth - 220, y: panelHeight - 44, width: 200, height: 24)
        visualEffect.addSubview(modeSegmentedControl)

        // 4. Terminal Log View
        let contentFrame = NSRect(x: 20, y: 78, width: panelWidth - 40, height: 295)
        terminalScrollView = NSScrollView(frame: contentFrame)
        terminalScrollView.borderType = .bezelBorder
        terminalScrollView.drawsBackground = true
        terminalScrollView.backgroundColor = NSColor(red: 0.08, green: 0.09, blue: 0.12, alpha: 1.0)
        terminalScrollView.hasVerticalScroller = true
        terminalScrollView.autohidesScrollers = true

        terminalTextView = NSTextView(frame: terminalScrollView.contentView.bounds)
        terminalTextView.isEditable = false
        terminalTextView.isSelectable = true
        terminalTextView.drawsBackground = false
        terminalTextView.textColor = NSColor(red: 0.88, green: 0.91, blue: 0.95, alpha: 1.0)
        terminalTextView.font = NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)
        terminalTextView.textContainerInset = NSSize(width: 10, height: 10)
        terminalScrollView.documentView = terminalTextView
        visualEffect.addSubview(terminalScrollView)

        // 5. Response Markdown Preview
        previewScrollView = NSScrollView(frame: contentFrame)
        previewScrollView.borderType = .bezelBorder
        previewScrollView.drawsBackground = true
        previewScrollView.backgroundColor = NSColor.textBackgroundColor.withAlphaComponent(0.6)
        previewScrollView.hasVerticalScroller = true
        previewScrollView.autohidesScrollers = true
        previewScrollView.isHidden = true

        previewTextView = NSTextView(frame: previewScrollView.contentView.bounds)
        previewTextView.isEditable = false
        previewTextView.isSelectable = true
        previewTextView.drawsBackground = false
        previewTextView.textColor = .labelColor
        previewTextView.font = NSFont.systemFont(ofSize: 11, weight: .regular)
        previewTextView.textContainerInset = NSSize(width: 10, height: 10)
        previewScrollView.documentView = previewTextView
        visualEffect.addSubview(previewScrollView)

        // 6. Bottom Status Label
        statusLabel = NSTextField(labelWithString: "Initializing...")
        statusLabel.font = NSFont.systemFont(ofSize: 11, weight: .medium)
        statusLabel.textColor = .secondaryLabelColor
        statusLabel.frame = NSRect(x: 20, y: 46, width: panelWidth - 40, height: 18)
        visualEffect.addSubview(statusLabel)

        // 7. Determinate 0–5s Auto-Dismiss Progress Bar
        progressBar = NSProgressIndicator(frame: NSRect(x: 20, y: 38, width: panelWidth - 40, height: 6))
        progressBar.isIndeterminate = false
        progressBar.style = .bar
        progressBar.minValue = 0.0
        progressBar.maxValue = 1.0
        progressBar.doubleValue = 0.0
        progressBar.controlSize = .mini
        progressBar.isHidden = true
        visualEffect.addSubview(progressBar)

        // 8. Bottom Action Buttons
        openFileButton = NSButton(title: "Open File", target: self, action: #selector(handleOpenFile))
        openFileButton.bezelStyle = .rounded
        openFileButton.controlSize = .small
        openFileButton.frame = NSRect(x: 20, y: 10, width: 88, height: 24)
        openFileButton.isHidden = true
        visualEffect.addSubview(openFileButton)

        revealInFinderButton = NSButton(title: "Reveal in Finder", target: self, action: #selector(handleRevealInFinder))
        revealInFinderButton.bezelStyle = .rounded
        revealInFinderButton.controlSize = .small
        revealInFinderButton.frame = NSRect(x: 114, y: 10, width: 120, height: 24)
        revealInFinderButton.isHidden = true
        visualEffect.addSubview(revealInFinderButton)

        copyAgainButton = NSButton(title: "Copy Again", target: self, action: #selector(handleCopyAgain))
        copyAgainButton.bezelStyle = .rounded
        copyAgainButton.controlSize = .small
        copyAgainButton.frame = NSRect(x: 240, y: 10, width: 92, height: 24)
        copyAgainButton.isHidden = true
        visualEffect.addSubview(copyAgainButton)

        actionButton = NSButton(title: "Cancel", target: self, action: #selector(handleActionButtonClick))
        actionButton.bezelStyle = .rounded
        actionButton.controlSize = .small
        actionButton.frame = NSRect(x: panelWidth - 100, y: 10, width: 80, height: 24)
        actionButton.keyEquivalent = "\u{1b}" // Escape
        visualEffect.addSubview(actionButton)

        panel.contentView = visualEffect
    }

    // MARK: - Summarization Workflow

    /// Presents the modal, logs detailed telemetry in real time, calls `AFMService`,
    /// copies the full result to the clipboard, and begins the auto-dismiss countdown.
    public func startSummarization(
        conv: BeeConversationItem,
        sourceText: String,
        storageDir: String,
        prePrompt: String? = nil
    ) {
        currentTask?.cancel()
        lastGeneratedSummary = ""
        let sessionID = UUID()
        self.activeSessionID = sessionID
        BeeStore.shared.isGeneratingSummary = true

        titleLabel.stringValue = "Apple FM Summary Console"
        subtitleLabel.stringValue = "\(conv.title) • On-Device Apple Foundation Models"

        modeSegmentedControl.selectedSegment = 0
        terminalScrollView.isHidden = false
        previewScrollView.isHidden = true
        terminalTextView.string = ""
        previewTextView.string = "Generating on-device summary with Apple Foundation Models...\nCondensed notes will appear here live as each chunk finishes."

        statusLabel.stringValue = "Running on-device Apple Foundation Models..."
        statusLabel.textColor = .secondaryLabelColor

        progressBar.isHidden = false
        progressBar.minValue = 0.0
        progressBar.maxValue = 1.0
        progressBar.doubleValue = 0.0

        openFileButton.isHidden = true
        revealInFinderButton.isHidden = true
        copyAgainButton.isHidden = true
        lastSavedFilePath = ""
        actionButton.title = "Cancel"
        actionButton.keyEquivalent = "\u{1b}" // Escape

        panel.center()
        panel.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)

        // Initial Terminal Log Entries
        appendTerminalLog("[INIT] Session started for: \"\(conv.title)\"")
        appendTerminalLog("[TARGET] Conversation ID: \(conv.id) | Recorded: \(conv.relativeDateString)")
        appendTerminalLog("[ENGINE] Apple Foundation Models (On-Device)")

        let effectivePrompt = (prePrompt?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
            ? prePrompt!
            : BeeConfig.defaultSummaryPrompt

        currentTask = Task { [weak self] in
            defer {
                Task { @MainActor in
                    if self?.activeSessionID == sessionID {
                        BeeStore.shared.isGeneratingSummary = false
                    }
                }
            }
            do {
                let responseText = try await AFMService.shared.summarize(
                    transcript: sourceText,
                    title: conv.title,
                    prePrompt: effectivePrompt,
                    onLog: { [weak self] message in
                        Task { @MainActor [weak self] in
                            self?.appendTerminalLog(message)
                        }
                    },
                    onPreviewUpdate: { [weak self] preview in
                        Task { @MainActor [weak self] in
                            self?.previewTextView.string = preview
                        }
                    },
                    onProgress: { [weak self] value, statusText in
                        Task { @MainActor [weak self] in
                            self?.progressBar.doubleValue = value
                            self?.statusLabel.stringValue = statusText
                        }
                    }
                )

                if Task.isCancelled { return }

                await MainActor.run { [weak self] in
                    guard let self = self else { return }

                    self.lastGeneratedSummary = responseText

                    // 1. Copy entire response payload to clipboard
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(responseText, forType: .string)

                    var savedSuccessfully = false
                    let outPath = conv.afmBriefPath(storageDir: storageDir)
                    let convDir = (outPath as NSString).deletingLastPathComponent
                    do {
                        try FileManager.default.createDirectory(atPath: convDir, withIntermediateDirectories: true)
                        try responseText.write(toFile: outPath, atomically: true, encoding: .utf8)
                        if let fileDate = conv.createdDate {
                            try? FileManager.default.setAttributes([
                                .creationDate: fileDate,
                                .modificationDate: fileDate
                            ], ofItemAtPath: outPath)
                        }
                        self.lastSavedFilePath = outPath
                        savedSuccessfully = true
                        BeeStore.shared.markAFMBriefSaved(conversationID: conv.id)
                        self.appendTerminalLog("[STORAGE] Saved Markdown dossier to: \(outPath)")
                        Task.detached(priority: .utility) {
                            if let kw = try? await AFMService.shared.extractKeywords(from: responseText), !kw.isEmpty {
                                await MainActor.run {
                                    BeeStore.shared.setAFMKeywords(kw, for: conv.id)
                                }
                            }
                        }
                    } catch {
                        self.appendTerminalLog("[ERROR] Failed to save brief to \(outPath): \(error.localizedDescription)")
                        self.statusLabel.stringValue = "Saved to clipboard, but file write failed: \(error.localizedDescription)"
                    }

                    self.appendTerminalLog("[CLIPBOARD] Copied full response (\(responseText.count) chars) to macOS clipboard.")
                    self.appendTerminalLog("[COMPLETE] Summary ready.")

                    // 3. Update preview view and switch to Summary Preview tab
                    self.previewTextView.string = responseText
                    self.modeSegmentedControl.selectedSegment = 1
                    self.terminalScrollView.isHidden = true
                    self.previewScrollView.isHidden = false

                    // 4. Update status labels and action controls
                    if savedSuccessfully {
                        self.statusLabel.stringValue = "Summary saved & copied to clipboard! (\(responseText.count) characters)"
                        self.statusLabel.textColor = NSColor(red: 0.1, green: 0.75, blue: 0.35, alpha: 1.0)
                    }

                    self.openFileButton.isHidden = self.lastSavedFilePath.isEmpty
                    self.revealInFinderButton.isHidden = self.lastSavedFilePath.isEmpty
                    self.copyAgainButton.isHidden = false
                    self.actionButton.title = "Done"
                    self.actionButton.keyEquivalent = "\r" // Return
                    self.progressBar.doubleValue = 1.0
                }
            } catch {
                if Task.isCancelled { return }

                await MainActor.run { [weak self] in
                    guard let self = self else { return }
                    self.appendTerminalLog("[ERROR] Generation failed: \(error.localizedDescription)")

                    self.statusLabel.stringValue = "Error: \(error.localizedDescription)"
                    self.statusLabel.textColor = .systemRed
                    self.actionButton.title = "Close"
                }
            }
        }
    }

    // MARK: - Logging Helper

    private func appendTerminalLog(_ text: String) {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        let timestamp = formatter.string(from: Date())
        let line = "[\(timestamp)] > \(text)\n"

        if let storage = terminalTextView.textStorage {
            let attrString = NSAttributedString(
                string: line,
                attributes: [
                    .font: NSFont.monospacedSystemFont(ofSize: 11, weight: .regular),
                    .foregroundColor: text.contains("[ERROR]")
                        ? NSColor.systemRed
                        : (text.contains("[SUCCESS]") || text.contains("[COMPLETE]") || text.contains("[CLIPBOARD]")
                            ? NSColor(red: 0.2, green: 0.85, blue: 0.45, alpha: 1.0)
                            : (text.contains("[HTTP]") || text.contains("[NET]")
                                ? NSColor(red: 0.95, green: 0.65, blue: 0.2, alpha: 1.0)
                                : NSColor(red: 0.85, green: 0.88, blue: 0.93, alpha: 1.0)))
                ]
            )
            storage.append(attrString)
            terminalTextView.scrollToEndOfDocument(nil)
        }
    }

    // MARK: - Control Actions

    @objc private func handleTabSwitch() {
        if modeSegmentedControl.selectedSegment == 0 {
            terminalScrollView.isHidden = false
            previewScrollView.isHidden = true
        } else {
            terminalScrollView.isHidden = true
            previewScrollView.isHidden = false
        }
    }

    @objc private func handleOpenFile() {
        guard !lastSavedFilePath.isEmpty else { return }
        BeeStore.shared.openFile(atPath: lastSavedFilePath)
    }

    @objc private func handleRevealInFinder() {
        guard !lastSavedFilePath.isEmpty else { return }
        BeeStore.shared.revealInFinder(atPath: lastSavedFilePath)
    }

    @objc private func handleCopyAgain() {
        guard !lastGeneratedSummary.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(lastGeneratedSummary, forType: .string)
        statusLabel.stringValue = "Copied again to clipboard!"
    }

    @objc private func handleActionButtonClick() {
        if currentTask != nil {
            currentTask?.cancel()
            currentTask = nil
            BeeStore.shared.isGeneratingSummary = false
        }
        panel.orderOut(nil)
    }
}
