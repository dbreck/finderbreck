# FinderBreck current status

Updated 2026-12-28. FinderBreck is a native macOS 14+ file browser (SwiftUI + AppKit + Quick Look + libarchive + SwiftTerm) built for Danny Breckenridge's design and front-end development workflow.

## Release, Signing & Infrastructure
- **Public repo:** `https://github.com/dbreck/finderbreck` (`main` branch, clean history).
- **Latest release:** **`v0.1.14`** (`build 15`) on GitHub Releases (`https://github.com/dbreck/finderbreck/releases/tag/v0.1.14`) — universal (`arm64` + `x86_64`), Developer ID signed (`Developer ID Application: Daniel Breckenridge (7DMXWUCLVN)`), Apple-notarized, and stapled (`source=Notarized Developer ID`). Features the new Space-Black & Hot-Pink **FB Monogram** macOS app icon (`Resources/AppIcon.icns`).
- **Notarization setup:** Keychain profile `finderbreck` (Team `7DMXWUCLVN`). One-command release script: `./scripts/package-release.sh`. Keep the Mac unlocked while it runs: macOS hides the notarization login behind the lock screen. Account and backup details stay out of this public file.
- **Marketing site:** Live at `https://finderbreck.app` and `https://www.finderbreck.app` (`web/`: plain HTML, CSS and JS, deployed with `vercel --prod` from `web/`). Redesigned 12/27: a hero with one real window capture that zooms to each part of the app, the eleven Copy Path formats as a click-to-copy list, the menu shortcuts, and a download section. `/download` and `/download/zip` redirect to latest GitHub release DMG and ZIP. The download section's version, date, size and SHA-256 load from the latest GitHub release when the page opens; the values written in `web/index.html` are the fallback. Every shortcut and format on the page was checked against the source (`AppMenus.swift`, `PathFormatter.swift`): recheck the page when either changes. Buttons, the part chips and the shortcut keycaps use the app's own raised cap, pressed well and lit pink cap (values from `SkeuomorphicChrome.swift`, kept as `--cap-*`, `--well-*`, `--accent-*`, `--raised` and `--lit` tokens at the top of `web/styles.css`): if the app's chrome changes, change those tokens. Three pink lights sit behind the hero window, the Inspector crop and the app icon (`--light*` tokens); the hero light leans toward the selected part. Text over the lights was measured at AA, so recheck contrast if a light gets stronger or moves. The share image is `web/assets/og-2.jpg`: `/assets/*` is cached for a year, so a new one needs a new file name and the `og:image` tag pointed at it, and it must be rendered from a page served by the local preview server (from a `file://` page the site font is blocked and this Mac's regular-width Archivo is used in its place).
- **Automated tests:** **196 tests** (`swift test`; `InteractionCostProbe` and `WindowShots` skip unless their environment variables are set), covering core file operations, Copy Path formats (including Terminal), guarded deletes, batch rename, Find Files, image conversion, Favorites groups and icon/emoji editor catalog, List View grouped section pluralization, inline folder expansion, extended columns/sorting, dual-pane safe-area layout and toolbar menu state, Quick Look selectable text/Markdown previews and inline editor transforms/undo, update checker, viewport fill geometry, Column View + Inspector hit-testing, and everyday use driven through the real window (linked folders, favorites column rooting, rename, undo, open, zoom, Show in Finder).

## Implemented Capabilities
- **Navigation, Layout & Tactile Craft:**
  - Dark/Light/System appearance, customizable Accent & Folder Tint theme (Magenta default; preserves custom brand folder icons), physical flared folder tabs, breadcrumb bar with sibling dropdowns & `⇧⌘G` path editing, persistent Bookmark Bar, dual panes (horizontal & vertical stack), and named Tab Sets.
  - Double-click empty toolbar/titlebar toggles full usable viewport fill and restores prior frame (`WindowFillGeometry`).
  - Native AppKit views for List View (`FileTable`), Icon View (`FileGrid`) and Column View (`ColumnTableView` with type-ahead, arrow nav, drag-and-drop, and slow second-click stem-only inline rename), drawing files the same way through `FileView` and `FileArt`.
  - **View Options (`⌘J`, the AA button, Settings -> View):** interface zoom (`⌘+`/`⌘−`/`⌘0`), font, text and icon size, spacing, list columns, and views remembered per folder (`ViewOptions`, `ViewOptionsPanel`).
  - Deterministic draggable splitters (`PaneSplitter`) for Sidebar and 4-edge dockable modules (Inspector, Embedded Terminal, Collection Shelf) with `@AppStorage` persisted sizes.
- **Favorites & Search:**
  - Collapsible virtual Favorites groups with custom icons/colors, deep-link alias labels, drag-and-drop ordering, smart Local WP theme pinning, and one-click read-only **Import from Path Finder**.
  - Criteria **Find Files (`⌘F`)** with Spotlight (`mdfind`) and Deep Scan engines, saved searches, and sortable results.
- **File Operations, Quick Look & System Integration:**
  - 11 Copy Path formats (POSIX, Terminal backslash-escaped, Shell-Escaped, Tilde, `file://`, Relative to Project/Git Root, Filename, Stem, Markdown, HTML, CSS `url()`).
  - Native `⌘C`/`⌘X`/`⌘V`/`⌥⌘V`/`⌘Z`, cascading **Open With**, Move to Trash (`⌘⌫`), guarded **Delete Immediately** (`⌥⌘⌫`), Trash Manager, guarded FIFO transfer queue with Undo/Redo, Folder Sync/Compare, Batch Rename (`kebab-case`), Archive compress/extract, Folder Size, Duplicates, Checksums, Tags, Permissions, and Text/Hex editors.
  - Resizable floating **Quick Look** panel (`QuickLookPanel.swift`, `QuickLookTextPreview.swift`, `QuickLookMarkdownEditor.swift`) with native selectable text/code/Markdown previews, **Formatted / Raw** toggle, inline `⌘F` Find, clean plain-text copy (`⌘C` / **Copy** button), and inline **Edit → Save** (`⌘S`) with a live-styled Markdown formatting toolbar.
  - **Default File Browser** support (`NSFileViewer`, folder/volume document types, `misc/mvis` and `misc/slct` handlers, loop-safe `Reveal in Finder`): one switch in **Settings -> General** and the FinderBreck menu.
  - Automatic launch update check + **Check for Updates…** + verified self-updater (`UpdateChecker.swift`).
- **Design & Front-End Superpowers:**
  - Flicker-free **Media & Code Inspector** (`InspectorSuperpowers.swift`): pure SwiftUI previews (`CGImageSource`, `QLThumbnailGenerator`, tinted folder icons), pixel dimensions/aspect/DPI/color space, clickable `#HEX` palette swatches, SVG `<svg>` & Data URI copy, font specimen preview, and inline code preview.
  - Batch Web Image Optimizer (WebP, AVIF, HEIC, PNG, JPEG, TIFF), embedded `zsh` shelf (`⌥⌘J`) with safe idle-prompt folder following, `⌘K` Command Palette, status bar Git & WordPress quick-jump pills, and 2-file text/image diff.

- **Servers (v0.1.14):** Go > Connect to Server (`⇧⌘K`, `ConnectServerSheet`, `ServerConnection`, `ServerAddress`) mounts SMB, AFP and NFS through NetFS. macOS asks for the password and keeps it in the Keychain; the app never stores one. Saved, recent and Bonjour servers, `smb://` in `⇧⌘G` and `⌘K`, and a favorite on a disconnected server reconnects it (`ServerList.offline`).
- **Finder basics (v0.1.14, `FinderBasics.swift`):** Share menu, Get Info (`⌘I`), Open in New Window, Eject (`⌘E`), Empty Trash (`⇧⌘⌫`), Deselect All (`⌥⌘A`), Set as Desktop Picture, more Go places, and a Help menu.

## Linux version (`linux/`)
- **0.1.0, published 2026-12-28 as the prerelease `linux-v0.1.0`:** a separate GTK 4 app in Python for Oracle Linux 10 with GNOME, packaged as one RPM for Intel and ARM. Danny's dad is the beta tester. It shares no code with the Mac app. Read `linux/README.md` before changing it, above all the note on GitHub releases: a Linux release must never become "latest".
- **On the site:** finderbreck.app has a Linux section (`#linux`), and `https://finderbreck.app/linux.rpm` redirects to the current RPM. Both are pinned to a version by hand; the steps are in `linux/README.md` under Releases.
- Tested in a real GNOME session on Oracle Linux 10.3 (ARM) with Samba, and the installed RPM on emulated Intel. Not yet run on a physical Linux computer.

## Architectural Gotchas (Preserve for Future Work)
- **Files on servers go through `ServerFiles`:** servers have no Trash (Move to Trash offers to delete instead, and text saves replace the file in one step without a backup), and many refuse extended attributes, which `NativeCopy` skips for remote destinations only. A move onto a server copies, compares every size, then removes the original. Replacing files on a server is still refused, because there is nowhere to keep the old ones, and so is undoing a copy to one.
- **Never look inside a folder while drawing:** macOS holds the first look into Desktop, Documents, Downloads or a network folder until its permission question is answered. Sidebar and tab icons did this on the main thread, so a first launch showed no window until the question was answered. Use `AppTheme.iconWithoutWaiting`.
- **Release-testing a copy:** give it its own bundle ID and executable name, and launch with `open -n --env CFFIXED_USER_HOME=<temp folder>` after deleting that ID's preferences, so it doesn't raise permission prompts. An unanswered prompt also blocks `umount` of a server the app is reading.
- **Test server work against real Samba:** Oracle Linux 10 in OrbStack with a guest share `public` and a login share `My Files`, then `FINDERBRECK_SMB_HOST`, `FINDERBRECK_SMB_LOGIN` and `FINDERBRECK_SERVER_FOLDER`. A Mac server hides the problems a Linux one shows. If a copy fails, try plain `cp` first: guest permissions fail the same way.
- **Never overwrite a running `FinderBreck.app` executable:** quit cleanly (`osascript -e 'tell application id "com.clearph.finderbreck" to quit'`) or use `./scripts/build-app.sh --stage`. Never reset macOS TCC permissions.
- **Never embed `QLPreviewView` inside `InspectorView`:** keep `QLPreviewView` exclusively in the floating `QuickLookPanel`; embedded `QLPreviewView` spawns XPC `CALayerHost` views that interfere with sibling window hit-testing.
- **Avoid dynamic conditional children inside outer SwiftUI `HSplitView`:** use `PaneSplitter` + `HStack`/`VStack` and isolate `InspectorModuleHost` so selection changes do not rebuild `BrowserWindow.body`.
- **Keep Column View on native AppKit `NSTableView` (`ColumnTableView`):** SwiftUI `List` inside `ScrollView(.horizontal)` loses clicks and fights `TapGesture` recognizers on macOS.
- **List folders through `DirectoryListing`:** `FileManager.contentsOfDirectory(at:)` fails on a URL that is itself a symlink, which is why linked Favorites and linked folders in Column View showed an error.
- **Keep `handlesExternalEvents(preferring:allowing:)` on the window content:** without it, every "Show in Finder" and every folder opened by another app leaves an extra window behind.
- **Stamp releases with the current SDK:** `swift build --arch arm64 --arch x86_64` stamps SDK 14.0, and macOS then runs the app in compatibility mode with the old look and a blank second window for folders sent by other apps (v0.1.6 and earlier). `package-release.sh` builds one architecture at a time and stops if the stamp is wrong. Check the packaged app, not only the local build.
- **Set `labeledContentStyle` on rows only:** checkboxes are drawn with it too, and their labels end up under the box.
- **Never rename or remove toolbar item IDs, and never attach a dynamic `.id(...)` inside a customizable `ToolbarItem`:** renaming/removing discards saved toolbar layouts, and changing `.id(...)` inside `.toolbar(id:)` forces `AppKitToolbarStrategy.applyItemCustomizations` to re-run, which traps (`SIGTRAP`) on macOS when the user's saved toolbar contains extra `.defaultCustomization(.hidden)` items.
- **Keep per-item work out of view updates:** selecting a file in a 4,198-item folder once took 1.4 s of main-thread time. Measure with `FINDERBRECK_PERF_DIR=<folder> swift test -c release -Xswiftc -enable-testing --filter InteractionCostProbe`.

## Open Items / Next Steps
- **Linux 0.1.0 is with its beta tester (sent by 2026-12-29).** Next: act on the feedback. If something fails, ask for the output of `finderbreck` run from a terminal.
- v0.1.14 features not yet tried in the running app: signing in to a server with a password (tests cover it), the delete alert for servers without a Trash, AirDrop, Eject and Empty Trash.
- Mac gaps still open: SFTP, Put Back from Trash, file locking, and replacing files on a server.
- Try file dragging, double-click and Icon View drag selection with a real mouse; they have no automated test.
- The default file browser switch has been tested from the receiving end only; nobody has turned it on yet.
- Dialogs (Find Files, Trash, Transfer Queue and the rest) don't follow the interface zoom yet.
- The Inspector reads a selected file without checking whether it is online-only, which can download a cloud file.
- A transfer queued while a quick job touches the same files isn't held back.
- Move `FinderBreck.app` into `/Applications` and optionally enable Default File Browser in **Settings -> General** when ready.
- Share `https://finderbreck.app` with coworkers once daily-driver testing is complete.
- The repo has no LICENSE file, so the site says "Free" and links the source without naming a license. Add one if the code is meant to be open source.
- The site's captures in `web/assets/shots/` are from v0.1.13. The zoom regions in `web/app.js` (`PARTS`) are fractions of those captures, so new captures need the regions rechecked.
- Ideas for Danny to pick from: real names and icons for web file types; copy an image as `<img>`, Next.js `<Image>`, CSS or data URI; SVG to React component; an Inspector for several files and for the open folder.
