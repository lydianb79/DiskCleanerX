<p align="center">
  <img src="docs/icon.png" width="160" alt="DiskCleanerX icon">
</p>

<h1 align="center">DiskCleanerX</h1>

<p align="center">
  <b>Free up disk space on your Mac – safely.</b><br>
  A native SwiftUI app that removes only data your Mac can regenerate, and lets you review everything first.<br>
  <sub>Formerly called MacCleaner (releases up to 1.5.1).</sub>
</p>

<p align="center">
  <a href="../../releases/latest"><b>⬇︎ Download the latest release</b></a> ·
  macOS 14 Sonoma or later · Apple Silicon & Intel
</p>

<p align="center">
  <img src="docs/screenshots/overview.png" width="820" alt="DiskCleanerX overview after a scan">
</p>

## Why

macOS has no good built-in way to reclaim space taken by caches, logs, build products and forgotten downloads. Commercial cleaners exist, but many of them delete too eagerly. DiskCleanerX is built around one rule: **never remove something your Mac or your apps still need.**

## Features

| | |
|---|---|
| <img src="docs/screenshots/scanning.png" width="400" alt="Scanning"> | **Fast, read-only scan.** All categories are scanned in parallel while a gauge shows your disk and a live counter shows progress. Scanning never changes anything. If macOS asks for permission to read a folder, DiskCleanerX tells you and keeps scanning the rest. |
| <img src="docs/screenshots/category.png" width="400" alt="Category detail"> | **Review every item.** Each category explains what it is and why it is safe, and lists every item in a sortable table (name, details, size, last changed). Recently used items are never selected automatically. Anything in use or protected is shown with the reason, with a **Quit &lt;App&gt;** button where quitting an app would make it cleanable. |
| <img src="docs/screenshots/confirm.png" width="400" alt="Confirmation"> | **Nothing happens without confirmation.** You see exactly what will be removed. By default everything goes to the Trash, so it can be undone, and History can put items back. |
| <img src="docs/screenshots/systemdata.png" width="400" alt="System Data"> | **What is "System Data"?** A built-in screen that measures what macOS lumps into *System Data* – Docker's disk, purgeable space, app virtual machines, hidden folders, App Support, iCloud copies, Time Machine snapshots and more – explains each part and takes you to the matching cleanup. |
| <img src="docs/screenshots/menubar.png" width="220" alt="Menu bar"> | **Menu bar & Quick Clean.** Free space at a glance, a warning (and an optional notification) when space runs low, and **Quick Clean**: one click finds only the safe items a scan would select anyway – never your own files – and cleans them after one confirmation. |
| <img src="docs/screenshots/welcome.png" width="400" alt="Welcome"> | **A friendly start.** On first launch DiskCleanerX explains what it does and why it is safe, and offers the optional Full Disk Access step. |
| | **Uninstaller.** Pick an app to see it together with everything it created: caches, settings, saved state, logs, its data folder and big hidden folders such as LM Studio's AI models. Review the list, then move it all to the Trash in one step; you can put it back from History. Apps that are running can't be uninstalled, and Apple apps are never listed. |
| | **Space Lens.** Find out where your disk space went: browse any folder sorted by size, and double-click to go deeper. Space Lens only reads and never deletes. |
| | **Feels at home on macOS.** A native SwiftUI app in dark and light mode, with VoiceOver labels throughout, a sidebar that always fits the window, and the menu bar item for a quick look at free space. |

### What it can clean

| Category | Where (inside your home folder) | Selected automatically |
|---|---|---|
| App Caches | `~/Library/Caches/*` | yes, unless used in the last 24 h |
| App Web Caches | `Cache`, `Code Cache`, `GPUCache` … inside Application Support of web-based apps (Slack, Discord, VS Code, Claude …) | yes, unless the app is running |
| Log Files | `~/Library/Logs/*` | yes |
| App Leftovers | saved state, web storage, support files, sandbox and group containers and login items of **uninstalled** apps, including plain-named folders like `Application Support/LM Studio`. Leftover background items in `/Library` are shown so you can remove them in Finder | saved state and web storage only |
| Xcode Derived Data | `~/Library/Developer/Xcode/DerivedData/*` | yes, unless used recently |
| Simulator Caches | `~/Library/Developer/CoreSimulator/Caches/*` | yes, unless used recently |
| Device Support Files | `~/Library/Developer/Xcode/*OS DeviceSupport/*` | no |
| Developer Package Caches | npm, Gradle, Cargo, pip download caches | yes |
| Developer Tool Cleanups | `brew cleanup`, `xcrun simctl delete unavailable`, Simulator runtimes (`xcrun simctl runtime delete`, opt-in), Docker build cache & unused images (`docker builder prune --all`, `docker image prune --all`), `go clean -modcache` | Homebrew, Simulators & Docker build cache |
| Trash | `~/.Trash` (needs Full Disk Access) | no |
| Installer Files | `.dmg` / `.pkg` / `.xip` in Downloads | no |
| VM & OS Installer Images | Windows ISOs downloaded by Parallels, iPhone/iPad software updates | no |
| **Your files – review only:** Old Downloads, Large Files, Duplicate Files | Downloads, Desktop, Documents, Movies, Music, Pictures | **never** |
| **Hidden App & AI Data** (review only) | known big hidden folders: LM Studio and Ollama models, Hugging Face / PyTorch / Whisper caches, Android SDK & emulators, Maven, NuGet, Bun, CocoaPods, VS Code & Cursor extensions, pyenv, nvm, rustup, Conda. Each shows whether its app or tool is still installed | **never** |

You can also add **Exclusions** in Settings: files or folders DiskCleanerX must never touch.

**Docker:** its build cache and images live inside Docker Desktop's virtual disk, so they can only be measured and cleared while Docker is running. If it isn't, DiskCleanerX shows a banner with an **Open Docker Desktop** button. DiskCleanerX starts Docker, waits for its engine and scans that category again automatically. Containers and volumes (your databases) are never touched.

## Understanding "System Data"

DiskCleanerX's **System Data** screen (Tools → System Data) measures this for your Mac. The table below is the short version.

In **System Settings → General → Storage**, macOS puts everything it can't put into another category under **System Data**. That's why it is often surprisingly large. Typical contents, and what to do about them:

| What | Typical size | What to do |
|---|---|---|
| **Docker Desktop's virtual disk** (`~/Library/Containers/com.docker.docker`) | 10–60 GB | Clear the build cache and unused images with DiskCleanerX; Docker then shrinks the disk over time. On a test Mac this took Docker from 22 GB to 8.8 GB. |
| **Purgeable space** | 10–30 GB | **Nothing.** These are iCloud and Apple caches that macOS frees automatically when space is needed, and they already count as *available*. Clearing them early gains nothing. |
| **Built-in virtual machines of apps** (e.g. `~/Library/Application Support/Claude/vm_bundles`) | 5–15 GB | Keep them. The app needs them and would download them again. |
| **Installer images** (e.g. a Windows ISO in `~/Library/Parallels/Downloads`) | 5+ GB | Safe to delete once the VM is installed. |
| **App caches in Application Support** (`Cache`, `Code Cache` of web-based apps) | 1–3 GB per app | Safe to delete while the app is closed. |
| **Hidden folders** in your home folder (`.cache`, `.npm`, `.vscode`, …) | 1–10 GB | Caches can go; keep settings, extensions and history. Use **Space Lens** to see them. |
| Caches, logs, leftovers, Xcode data | varies | **Scan** in DiskCleanerX. |
| Swap and sleep image (`/private/var/vm`) | 1–4 GB | Managed by macOS; shrinks after a restart. |

The Storage panel recalculates slowly. After a cleanup the System Data figure may lag until the next restart; the free-space figure in Finder or DiskCleanerX updates right away.

## Safety design

* **Fixed allow-list, per category.** An item may only be removed if it lies *below* one of its own category's folders, and every such folder must be inside your home folder. A cache item can never reach into Documents, even though "Large Files" may look there. `/System`, `/Library`, `/usr`, `/Applications` and the like are always rejected.
* **Symlink-proof.** Parent folders are resolved with `realpath` before every removal, so a link such as `~/Library/Caches/x → ~/Documents` can never redirect a deletion. A symlink is removed as a link, never its target.
* **Protected items.** iCloud Drive and CloudKit, keychains, Wallet, Screen Time and iPhone backups are never touched. The same goes for Dropbox, OneDrive and other cloud storage, in-flight downloads, and Apple's own `com.apple.*` data, apart from a few known-safe caches.
* **Libraries and apps are sealed.** Nothing inside Photos, Music, TV, iMovie, Final Cut, Logic or Lightroom libraries, or inside app bundles, is ever listed or removed.
* **Nothing in use.** Files of running apps are skipped. So are Xcode data during a build, package caches while their tool runs, mounted disk images and unfinished downloads.
* **Checked twice.** Every item is validated while scanning **and again right before removal**.
* **Duplicates are compared by content (SHA-256).** The oldest copy is always kept and never listed. Software projects and build folders are never searched, because duplicates there are intentional.
* **Leftovers are conservative.** If any installed app comes from the same vendor, the folder counts as still in use. A plain-named folder (like `LM Studio`) only counts as a leftover if it has the typical structure of an app's data and no installed or running app has that name. Nothing counts as a leftover if Spotlight finds an app, plug-in or extension with that ID anywhere, including on external drives. A group container only counts when no installed app declares that group in its code signature. A login item only counts when the program it starts is gone, or it's a privileged helper whose app is gone. Containers and group containers always go to the Trash, and items outside your home folder are only shown, never touched.
* **Hidden folders only from a fixed list.** Only the listed folders can be removed, always as a whole and never their contents. They are never preselected, and they are skipped while their app or tool runs.
* **The uninstaller is strict.** Files are only included if they carry the app's exact identifier, or a name no other installed app uses. The app bundle must be in Applications; Apple apps and DiskCleanerX itself are refused. Nothing is removed while the app runs, and everything goes to the Trash.
* **Developer tools clean up after themselves.** DiskCleanerX runs the tool's own official command instead of deleting its files. Docker containers and volumes are never touched.
* **Reversible by default.** Items are moved to the Trash, and your personal files always are. Every action is logged to `~/Library/Logs/DiskCleanerX/`.
* **No root.** No administrator password and no privileged helper. DiskCleanerX runs with your normal user rights, so it cannot modify the system.
* **Deliberately not included:** removing "language files" from apps (this breaks code signatures), iOS backups, Mail data and Time Machine snapshots.

The safety rules are covered by 50 unit tests, including symlink attacks, `..` traversal, exclusions, cross-category access, duplicates whose kept copy disappeared, and apps that start between scan and clean.

## Install

1. Download `DiskCleanerX-<version>.dmg` from the [latest release](../../releases/latest). (Releases up to 1.5.1 are called `MacCleaner-<version>.dmg`.)
2. Open it and drag **DiskCleanerX** to **Applications**.
3. Open it. Releases from 1.5.0 on are signed with a Developer ID and notarized by Apple, so macOS opens them without warnings. (Older releases need **right-click → Open → Open** the first time.)
4. Optional: to include the Trash, grant DiskCleanerX **Full Disk Access** in System Settings → Privacy & Security.

**Coming from MacCleaner?** DiskCleanerX takes over its settings, exclusions and History on the first launch. Afterwards move MacCleaner to the Trash, and grant Full Disk Access again – macOS treats DiskCleanerX as a new app.

## Build from source

```bash
git clone <this repository>
cd DiskCleanerX
./build.sh                      # runs the tests, builds build/DiskCleanerX.app (universal)
Scripts/make_dmg.sh             # optional: build/DiskCleanerX-<version>.dmg
```

Requires Xcode 16 or later. You can also open **DiskCleanerX.xcodeproj** and run the **DiskCleanerX** scheme. Run the tests with `swift test`.

* **Signing:** run `Scripts/setup_signing.sh` once. It creates a local signing certificate, so macOS remembers folder permissions across rebuilds. `build.sh` uses a Developer ID or Apple Development certificate instead when you have one.
* **Notarization:** with a Developer ID, run `NOTARY_PROFILE=<profile> Scripts/make_dmg.sh` (see the script for setup).
* **Command line:** `DiskCleanerX.app/Contents/MacOS/DiskCleanerX --dry-run [--all]` prints a read-only report.

## Project layout

```
Sources/CleanerCore/     scanning, safety guard, removal, uninstaller, history, Space Lens – no UI, unit tested
Sources/DiskCleanerX/      SwiftUI app (shared by build.sh and DiskCleanerX.xcodeproj)
Tests/                   safety and feature tests
App/Assets.xcassets      app icon for the Xcode build
Scripts/                 make_icon.swift (renders the icon) · setup_signing.sh · make_dmg.sh
docs/                    README images
```
