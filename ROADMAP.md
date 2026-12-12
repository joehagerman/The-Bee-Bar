# The Bee Bar — Product Roadmap

## Shipped Milestones

### `v1.2.0` (Shipped)
- Guided 5-step Setup Wizard, Public Cloud API no-Terminal setup, full entity sync (`conversations`, `transcripts`, `journals`, `todos`, `facts`, `daily`), configurable Deleted Items Policy, customizable menu bar icons, and Apple notarization.

### `v1.3.1` (Shipped — On-Device Apple Foundation Models)
- 100% on-device Apple Foundation Models (`AFMService`) replacing cloud AI/API keys; speaker-aware Map-Reduce with timecode stripping & `[X-sec of silence]` (`>= 30s`) markers; live rolling Summary Preview & persistent console (**Open File**, **Reveal in Finder**, **Copy Again**); purple `sparkles` menu indicators + hover brief preview; automated newest-to-oldest background batch runner with **Battery & Low Power Mode pause guard** and manual-priority preemption.

### `v1.3.2` (Shipped — Menu Bar Display Modes & On-Device Keywords)
- **Menu Bar Display Modes:** Choose between **Bee Transcript / Default**, **AFM Summary** (first line of `_afm_brief.md`), **Date & Time Only** (privacy mode), or **AFM Keywords** (concise on-device keywords cached in `metadata.json` with automatic backfill).

---

## Phase 1 — `v1.3.3`: Quick Polish & Trust Wins
**Goal:** Eliminate every known UI rough edge from `v1.3.2` before adding new subsystems.

- **Clean Menu Row Formatting (`AppDelegate.swift`):** Strip leading Markdown heading and list syntax (`#`, `##`, `**`, `- `) in `extractFirstLine(_:)` so Bee's raw Markdown never leaks into dropdown items.
- **Non-Overlapping Hover Preview (`SummaryPreviewPanel.swift` / `SettingsView.swift`):** Detect when the menu sits near the right edge of the screen and shift `SummaryPreviewPanel` left past the submenu width (~260 px), plus add a Preferences toggle to disable or delay hover previews.
- **Onboarding & `FAQ.md` Clarity:** Add a copyable 3-step Terminal helper for Android/Pixel CLI setup (`bee login --qr` → `bee proxy` → Keychain token) and clarify that The Bee Bar works natively with both Pioneer and Frontier accounts without requiring Bee's Pro-gated Desktop app.

---

## Phase 2 — `v1.4.0`: Local MCP, Archive Completeness & Transcript Tools
**Goal:** Make the local archive complete, bulletproof against Bee sync hiccups, and directly queryable by any AI client.

- **Built-in Local MCP Server (`BeeMCP`):**
  - Expose local `conversations`, `transcripts`, `journals`, `todos`, `facts`, `daily`, and on-device AFM briefs/keywords over a local Model Context Protocol server (`stdio` and/or local HTTP/SSE).
  - Add a one-click **Copy MCP Config** button in Preferences for Claude Desktop, Cursor, Grok, ChatGPT, and local LLMs.
- **7th Entity Sync (`Grow`) & Storage Presets:**
  - Audit [docs.bee.computer](https://docs.bee.computer/) for the `Grow` endpoint (live in Bee 0.9.0) and add `grow/` syncing to `BeeSyncEngine.swift`.
  - Add one-click storage presets in the Setup Wizard for **Google Drive**, **iCloud Drive**, **Obsidian Vault**, and **Custom Folder** so users stop relying on fragile workarounds.
- **Reliability & Privacy Guardrails:**
  - **Sync-Gap & Disappearing-Conversation Alerts:** Warn in the Status Log (and optional macOS notification) if the API suddenly returns fewer conversations than the local archive or if no new conversations sync over a configurable window.
  - **Privacy & Network Inspector:** Add a read-only panel in Preferences listing the exact domains contacted (`api.developer.bee.amazon.dev` or `127.0.0.1:8787`, 0 bytes sent to cloud AI, 0 telemetry).
- **Local Transcript Quality-of-Life:**
  - **Bulk Speaker Re-Tagging:** Submenu action to rename `Speaker 2`—or "everyone except me"—across a conversation's local `.md`, `.txt`, and `.json` files in one click.
  - **Custom Glossary & Optional AFM Cleanup:** User-editable find/replace list for recurring misheard names/acronyms, plus an optional on-device cleanup pass saved as `<id>_transcript_cleaned.md` (preserving the raw verbatim file).
  - **"Take a Note" Auto-Extraction:** Scan newly synced transcripts for trigger phrases (`"take a note"`, `"note to self"`) and append extracted snippets to `notes/quick_notes.md`.

---

## Phase 3 — `v1.5.0`: Context Augmentation & Conversation Shaping
**Goal:** Turn raw spoken recordings into high-accuracy, cross-referenced intelligence.

- **Augment Conversations with Context (`.pdf`, `.pptx`, Transcripts, YouTube):**
  - Add an **Augment with Context…** drag-and-drop sheet on any conversation.
  - Extract text 100% locally in Swift: `PDFKit` for `.pdf`, native ZIP + `XMLParser` for `.pptx` slides and speaker notes, direct reads for `.md`/`.txt`/`.vtt`/`.srt` (Zoom/Teams/partner Bee), and caption extraction for YouTube URLs.
  - Run a two-pass on-device AFM Map-Reduce pipeline: first condense the attachment into a slide/section outline + proper-noun glossary, then synthesize it with the Bee transcript so AFM fixes misheard jargon and maps spoken commentary to specific slides or pages.
- **Multi-Conversation Merge & Topic Splitting:**
  - **Merge:** Combine 2+ consecutive conversations chronologically into one unified transcript and AFM Executive Dossier.
  - **Auto-Split:** Use the existing `>= 30s` silence-gap detection in `AFMService.swift` to segment long, multi-topic recordings into separate chapters or local Markdown files.
- **Categorized Memory Facts Anchors:**
  - Use on-device AFM to group `facts/facts.md` into practical searchable categories (*Home & Auto*, *Health & Vets*, *Work & Projects*, *People*, *Finance & Receipts*) with quick menu-bar lookup.

---

## Phase 4 — `v2.0.0`: Bee Box (Full Native macOS App + Bee Bar Companion)
**Goal:** Graduate from a menu-bar-only utility to a full macOS knowledge workspace without losing the speed of The Bee Bar.

- **Dual-Mode Architecture:** Refactor shared logic (`BeeModels`, `BeeSyncEngine`, `AFMService`, `ConfigManager`, `BeeMCP`) into an internal `BeeCore` Swift package shared by both the always-on **Bee Bar** menu bar item and the **Bee Box** desktop window.
- **3-Column Native SwiftUI Workspace (`NavigationSplitView`):**
  - **Sidebar:** Conversations, Journals, Todos, Categorized Facts, Daily Summaries, Grow Items, AFM Keywords, and Smart Filters.
  - **Timeline:** Instant local full-text search across every transcript, AFM brief, and attached slide deck.
  - **Detail Inspector:** Tabbed view for AFM Dossier, Bee Summary, Verbatim Transcript, and Attached Context, with destructive actions (Archive / Trash / Delete) isolated on the far right behind confirmation prompts.
- **Drag-and-Drop Context Studio & Visual Managers:** Drop PDFs/PPTX/YouTube links straight onto conversations, manage speakers and your Custom Glossary visually, and monitor live local MCP client queries in an MCP Dashboard.
- **Archive-Level Partner Mode (Optional):** Link a second shared `Bee Exports` folder (e.g., over iCloud Drive) to match overlapping timestamps and synthesize combined briefs and shared action items on-device.

---

## Engineering & Ecosystem Guardrails
- **Local-First Single Source of Truth:** Every feature reads and writes plain `.md`, `.txt`, and `.json` files plus `metadata.json`—never lock user data in a proprietary database.
- **Upgrade-Safe Migrations:** Keep all new `BeeConfig` and `BeeConversationItem` fields optional with graceful defaults so upgrades from `v1.3.x` never reset settings or wipe cached keywords.
- **Collaborative Community Posture:** Position The Bee Bar / Bee Box as a complementary local macOS companion to Bee.computer, and keep a friendly channel open with Bee's support team (`u/Gloomy-Caregiver-374`) for API updates like `Grow` and official documentation on [docs.bee.computer](https://docs.bee.computer/).

---

## Have an Idea for a Future Phase?
Open an issue or start a discussion on [GitHub Issues](https://github.com/joehagerman/The-Bee-Bar/issues).
