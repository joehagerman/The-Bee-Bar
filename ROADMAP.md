# The Bee Bar — Orbital Roadmap

This roadmap outlines what has shipped in **The Bee Bar** and where the native macOS companion for Bee.computer is headed next.

---

## Shipped Milestones

### `v1.2.0` (Shipped)
- **Guided 5-Step Setup Wizard:** Auto-opens on first launch with **Public Cloud API (No Terminal Required)** first, auto-detects running `bee proxy`, and pre-fills existing settings on re-run.
- **Full Entity Sync:** Exports `journals/` (Voice Notes), `todos/`, `facts/`, and `daily/` alongside `conversations/` and `transcripts/`.
- **Deleted Items Policy:** Configurable **Keep in Bee Exports (Default)**, **Archive & Hide from Menu** (`_archived/`), or **Move to macOS Trash** on **Update All**.
- **Customizable Menu Bar Icons & Notarization:** Emoji Bee (`🐝`) and Classic Bee shapes, 4 color modes, `⌥`-click cycling, Rainbow Hive easter egg, and Apple Developer ID signing + notarization.

### `v1.3.1` (Shipped — Orbit 1: On-Device Apple Foundation Models)

### `v1.3.2` (Shipped — Menu Bar Display Modes & On-Device Keywords)
- **Menu Bar Display Modes:** Choose between **Bee Transcript / Default**, **AFM Summary** (first line of `_afm_brief.md`), **Date & Time Only** (privacy mode), or **AFM Keywords** (concise on-device keywords cached in `metadata.json` with automatic backfill).
- **100% On-Device Apple Foundation Models (`AFMService`):** Replaces cloud AI keys with native Apple Intelligence inference (`FoundationModels`)—zero transcript bytes leave your Mac for summarization.
- **Speaker-Aware Multi-Pass Map-Reduce:** Strips noisy inline timecodes, merges consecutive same-speaker turns, marks `>= 30s` pauses as `[X-sec of silence]`, and uses optimized Map/Synthesis budgets.
- **Live Rolling Preview & Persistent Console:** Streams condensed chunk notes and the Final Executive Dossier live, staying open with **Open File**, **Reveal in Finder**, and **Copy Again** actions.
- **Saved Briefs in Menu Bar & Hover Preview:** Purple `sparkles` indicator, hover brief preview, and one-click Copy / Open / Regenerate actions.
- **Automated Background Batching & Power Guard:** Newest-to-oldest background summarization with manual-priority preemption and an automatic **Battery & Low Power Mode pause guard**.

---

## Orbit 2: `v1.4` — Local Search, Multi-Conversation Synthesis & macOS Integrations (Near-Earth)

- **Multi-Conversation Merge & Topic Splitting:** Select multiple related or accidentally split recordings (e.g., a webinar split across two parts) to generate one combined transcript and unified Apple FM brief, or split a single multi-topic recording into theme-based summary cards.
- **Native Apple Reminders Sync (macOS `EventKit`):** Optionally mirror Bee Todos directly into macOS Apple Reminders (syncing via iCloud to iPhone/iPad) as a reliable workaround when Bee's mobile Reminders sync stalls.
- **Fast Local Archive Search & Backup Inspector:** Search conversations, transcripts, journals, facts, and todos locally by keyword, date, or speaker—giving Bee Pioneer and Frontier users a fast local desktop archive even without a web UI.
- **Richer Export Formats:** Add optional YAML frontmatter for Obsidian/Logseq and styled, color-coded **HTML** exports for cleaner external sharing.

---

## Orbit 3: `v1.5` — AI Bridges, Signal Filtering & Automation (Mid-Orbit)

- **Built-In Local MCP Server (Model Context Protocol):** Expose the synced local Bee archive directly to MCP-compatible desktop AI clients (such as Claude Desktop, Cursor, and local agents) without manual CLI pipelines or complex cloud OAuth setups.
- **Noise Filtering, Speaker Aliases & Facts Curation:** Skip short/background-TV recordings during automated summarization, map recurring misidentified speaker names locally, and filter confirmed vs. noisy Facts.
- **macOS Shortcuts & Cloud-Drive Presets:** Expose Apple Shortcuts / URL triggers for sync and copy actions, plus clean presets for syncing exports into iCloud Drive, Google Drive, or Obsidian vaults.

---

## Orbit 4: `v1.6+` — Ecosystem & Deep Orbit

- **Bee "Grow" Insights Export:** Support exporting Bee "Grow" distillations if/when exposed by the Bee Developer API.
- **Pluggable Local Model Backends:** Optional support for local OpenAI-compatible / Ollama / `llama.cpp` endpoints alongside Apple Foundation Models (enabling on-device summarization for macOS 13–15 and Intel Macs).
- **Multi-Profile & Multi-Workspace Support:** Switch between multiple Bee accounts or export destinations without editing `config.json`.

---

## Have an Idea for a Future Orbit?

Have a feature request, workflow idea, or bug report? Open an issue or start a discussion on [GitHub Issues](https://github.com/joehagerman/The-Bee-Bar/issues).
