# Frequently Asked Questions (FAQ)

## 1. Why does macOS show a Gatekeeper or "App is damaged" warning?
The Bee Bar is distributed directly via GitHub rather than the Mac App Store. Releases from **v1.2.0 through v1.3.2** are digitally signed with an Apple Developer ID, **Apple-notarized, and stapled** so Gatekeeper accepts them cleanly.
- **Recommended:** Download `The-Bee-Bar-macOS.dmg` from the [Releases](https://github.com/joehagerman/The-Bee-Bar/releases/latest) page, open it, and drag **BeeBar.app** into `/Applications`.
- **Avoid Safari `.zip` auto-extraction issues:** If you download the `.zip` in Safari, Safari may partially extract or alter bundle metadata. Prefer the `.dmg` release.
- **Fallback if macOS still prompts:** Control-click (or right-click) **BeeBar.app** in `/Applications`, choose **Open**, and click **Open** in the confirmation dialog (or check **System Settings → Privacy & Security**, or run `xattr -cr "/Applications/BeeBar.app"`).

## 2. Do I need Terminal, `npm`, or the Bee CLI?
**No.** On first launch, the **5-step Setup Wizard** opens automatically (and can be re-run anytime from the menu bar or Preferences) and leads with **Public Cloud API Mode (No Terminal Required)**:
1. Open the Bee iOS app → **Settings**.
2. Tap **App Version** 5 times to unlock **Developer Mode**.
3. Copy your **Bearer Token**, paste it into the Setup Wizard (or Preferences), and click **Verify Connection**.

*Note for Android users:* Tapping **App Version** 5 times is currently iOS-only in Bee's mobile app, so Android users cannot copy a Developer Mode Bearer token from the phone app yet. Android users should use **Local Proxy Mode** (`npm install -g @beeai/cli`, `bee login --qr`, `bee proxy`).

## 3. Why am I only seeing Conversations (or missing Todos, Journals, Facts, Daily Summaries)?
**v1.3.2 syncs all 6 data types out of the box** (`conversations/`, `transcripts/`, `journals/`, `todos/`, `facts/`, and `daily/`).
- If one is missing, open **Preferences → Sync & Menu → Additional Bee Entities to Sync** and confirm its toggle is enabled.
- Run **Update Now** (`⌘R`) or **Update All**, and check **Open Exports** in the menu bar for live item counts.

## 4. What is the difference between Voice Notes, Journals, and Conversations?
- **Voice Notes & Journals** share `/v1/journals` and are exported to `journals/`.
- **Conversations** come from `/v1/conversations` and are exported to `conversations/` and `transcripts/`.
- Speaking to Buzz without triggering the journal workflow often logs a regular `/v1/conversations` item rather than a journal entry.

## 5. Does The Bee Bar connect directly to my Bee wearable or phone?
No. The Bee Bar polls **Bee's cloud servers** (`https://api.developer.bee.amazon.dev`), never your phone directly:
- Your Bee wearable streams audio over Bluetooth to your phone.
- Your phone uploads and transcribes it to Bee's cloud (raw audio is discarded after transcription).
- The Bee Bar polls Bee's cloud directly (**Public Cloud API Mode**) or through local `bee proxy` (`127.0.0.1:8787`).

## 6. What happens when I delete a conversation in the Bee app?
Configurable deletion is **available now** under **Preferences → Sync & Menu → When deleted in Bee** with 3 modes:
- **Keep in Bee Exports (Default):** Backup-safe additive mode; local files and menu items are never removed.
- **Archive & Hide from Menu:** Hides deleted items from the menu bar and moves their files (including `_afm_brief.md`) to `~/Documents/Bee Exports/_archived/`.
- **Move to macOS Trash:** Removes items from the menu bar and moves their files to the macOS Trash (recoverable).

*Important:* `Archive & Hide` and `Move to macOS Trash` only run during **Update All (Full Archive Sync)**—not the quick 5-minute poll—to protect older archived files during partial syncs.

## 7. How can I customize the menu bar icon?
In **Preferences → Sync & Menu → Menu Bar Icon Style** (or **Connection & Sync Settings → Menu Bar Icon** in the menu bar), you can choose between:
- **2 Icon Shapes:** **Emoji Bee (🐝)** or **Classic Bee Icon**.
- **4 Color Modes:** **White (Monochrome)**, **Emoji Colored (🐝)**, **All Yellow**, and **Dynamic (Changes with Status)** (Green: Connected, Blue: Syncing, Purple: Apple FM Summarizing, Orange: Warning, Red: Offline).
- **Shortcuts & Easter Egg:** Hold `⌥` (Option) and click the menu bar icon to cycle color styles without opening the menu. Hold `⌥⇧` (Option+Shift) and click—or rapidly `⌥`-click 5 times—to toggle the secret **Rainbow Hive** easter egg.

## 8. How does on-device Apple Foundation Models (AFM) summarization & automated batching work?
In **v1.3.2**, The Bee Bar generates Executive Dossiers **100% on-device** (0 bytes uploaded, zero API keys):
- Strips noisy timecodes, merges consecutive same-speaker turns, marks `>= 30s` gaps as `[X-sec of silence]`, and runs speaker-aware multi-pass Map-Reduce with live rolling preview and a persistent summary window (**Open File**, **Reveal in Finder**, **Copy Again**).
- Saves briefs to `conversations/<id>_afm_brief.md`, shows a purple `sparkles` icon in the menu bar, and displays the Apple FM brief on hover.
- Optional **Automated Background Summarization (newest to oldest)** in **Preferences → Apple FM** includes an automatic **Battery & Low Power Mode pause guard** and manual-priority preemption.

*Requirements:* **macOS 13.0+** for Bee syncing and local exports; **Apple Silicon + macOS 26.0+** with **Apple Intelligence** enabled for on-device AFM summarization.

## 9. How do the Menu Bar Display Modes and AFM Keywords work?
In **v1.3.2**, you can choose what each conversation row displays in the menu bar dropdown under **Preferences → Sync & Menu → Conversation Row Display** (or **Connection & Sync Settings → Menu Item Display**):
- **Bee Transcript / Default:** Standard Bee title or transcript snippet.
- **AFM Summary:** Short excerpt from the cached on-device `_afm_brief.md` brief (falls back to the default Bee title if no brief exists yet).
- **Date & Time Only:** Localized date and time only for privacy in shared or public spaces.
- **AFM Keywords:** Concise on-device keywords extracted via Apple Foundation Models and cached in `metadata.json` so the menu opens instantaneously. When you switch to **AFM Keywords** (or during background batching), The Bee Bar automatically backfills keywords from any existing `_afm_brief.md` briefs without re-summarizing full transcripts.
