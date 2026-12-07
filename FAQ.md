# Frequently Asked Questions (FAQ)

## 1. Why does macOS show a Gatekeeper or "App is damaged" warning?
The Bee Bar is distributed directly via GitHub rather than the Mac App Store. Starting with **v1.2.0** (and continuing in **v1.3.1**), both `The-Bee-Bar-macOS.dmg` and `The-Bee-Bar-macOS.zip` are **signed with an Apple Developer ID, Apple-notarized, and stapled** so Gatekeeper accepts them cleanly.
- **Recommended:** Download `The-Bee-Bar-macOS.dmg` from the [Releases](https://github.com/joehagerman/The-Bee-Bar/releases/latest) page, open it, and drag **BeeBar.app** into `/Applications`.
- **Avoid Safari `.zip` auto-extraction issues:** If you download the `.zip` in Safari, Safari may partially extract or alter bundle metadata. Prefer the `.dmg` release.
- **First launch:** If macOS still prompts, Control-click (or right-click) **BeeBar.app** in `/Applications`, choose **Open**, and click **Open** in the confirmation dialog.

## 2. Do I need to use Terminal, Node.js, or `npm` to set up The Bee Bar?
**No.** On first launch, the 5-step **Setup Wizard** opens automatically (and can be re-run anytime from the menu bar or Preferences) to walk you through **Public Cloud API Mode (No Terminal Required)**:
1. Open the Bee iOS app → **Settings**.
2. Tap **App Version** 5 times to unlock **Developer Mode**.
3. Copy your **Bearer Token**, paste it into the Setup Wizard (or Preferences), and click **Verify Connection**.

*Note for Android users:* Developer Mode token copy is currently iOS-only. Android users should use **Local Proxy Mode** (`npm install -g @beeai/cli`, `bee login --qr`, `bee proxy`).

## 3. Does The Bee Bar connect directly to my Bee wearable or phone?
No. Your Bee wearable sends audio over Bluetooth to your phone, and your phone uploads transcripts to Bee's cloud (`api.developer.bee.amazon.dev`). The Bee Bar polls Bee's cloud servers on your configured schedule (either directly via Public Cloud API or through `bee proxy`), never directly to your phone.

## 4. What is the difference between Voice Notes, Journals, and Conversations?
- **Voice Notes & Journals** share the `/v1/journals` endpoint and are exported to `journals/`.
- **Conversations** come from `/v1/conversations` and are exported to `conversations/` and `transcripts/`.
- Asking Buzz verbally without triggering the journal workflow often logs a regular `/v1/conversations` item rather than a journal entry.

## 5. What happens when I delete a conversation in the Bee mobile app?
You can configure this in **Preferences → Sync & Menu → When deleted in Bee**:
- **Keep in Bee Exports (Default):** Backup-safe default; local files and menu items are never removed.
- **Archive & Hide from Menu:** Removes deleted items from the menu bar and moves their files to `~/Documents/Bee Exports/_archived/`.
- **Move to macOS Trash:** Removes deleted items from the menu bar and moves their files to the macOS Trash (recoverable).

*Important:* `Archive & Hide from Menu` and `Move to macOS Trash` only run during **Update All (Full Archive Sync)**—not the quick 5-minute recent-records poll—to protect older archived conversations from accidental deletion during partial syncs.

## 6. How can I customize the menu bar icon?
In **Preferences → Sync & Menu → Menu Bar Icon Style** (or **Connection & Sync Settings → Menu Bar Icon** in the menu bar), you can choose between:
- **2 Icon Shapes:** **Emoji Bee (🐝)** or **Classic Bee Icon**.
- **4 Color Modes:** **White (Monochrome)**, **Emoji Colored (🐝)**, **All Yellow**, and **Dynamic (Changes with Status)** (Green: Connected, Blue: Syncing, Purple: Apple FM Summarizing, Orange: Warning, Red: Offline).
- **Shortcuts & Easter Egg:** Hold `⌥` (Option) and click the menu bar icon to cycle color styles without opening the menu. Hold `⌥⇧` (Option+Shift) and click—or rapidly `⌥`-click 5 times—to toggle the secret **Rainbow Hive** easter egg!

## 7. How does on-device Apple Foundation Models (AFM) summarization work?
Starting in **v1.3.1**, The Bee Bar generates Executive Dossiers **100% on-device** using **Apple Foundation Models**—no cloud AI API keys or external uploads required. Long transcripts are automatically stripped of raw timecodes (with `>=30s` breaks marked as `[X-sec of silence]`), condensed using a speaker-aware multi-pass Map-Reduce pipeline with live rolling preview, and saved to `conversations/<id>_afm_brief.md` (with **Open File** / **Reveal in Finder** actions and a purple `sparkles` indicator in the menu bar).

You can also enable **Automated Background Summarization (newest to oldest)** in **Preferences → Apple FM**, which includes an automatic **Battery & Low Power Mode** pause guard.

*Requirements:* Syncing and exports work on macOS 13.0+, while on-device Apple Foundation Models summarization requires an Apple Silicon Mac running **macOS 26.0+** with **Apple Intelligence** enabled in System Settings.
