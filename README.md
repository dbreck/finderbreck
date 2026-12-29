# FinderBreck

Fast, native macOS 14+ file browser built with SwiftUI, AppKit, Quick Look, libarchive, and SwiftTerm. Designed around Danny Breckenridge's design and front-end development workflow (see [docs/SPEC.md](docs/SPEC.md)).

## Build & Run

```sh
./scripts/build-app.sh
open build/FinderBreck.app
```

Local builds are signed with the installed Apple Development certificate (`Apple Development: Daniel Breckenridge (UGZ8K97ZCF)`) so macOS retains Full Disk Access across rebuilds. Override with `FINDERBRECK_SIGNING_IDENTITY` if needed. If FinderBreck is running, quit normally before rebuilding, or pass `--stage` to build `build/staged/FinderBreck.app`.

```sh
swift build
swift test
```

## Key Features

- **Modern Customizable UI:** Dark/Light/System appearance, customizable Accent & Folder Tint (default Magenta; tints ordinary folders while keeping custom client/brand logos intact), View Options (`⌘J`) with interface zoom (`⌘+`/`⌘−`), font, text and icon size, spacing and list columns, crisp Miller Columns with headers and 1pt dividers, List view with kind grouping and inline Finder tag dots, Icon grid, Dual Panes (horizontal & vertically stacked), independent Tabs, named Tab Sets, persistent Bookmark Bar, clickable Breadcrumb Path Bar with sibling-folder chevron dropdowns and `⇧⌘G` direct path entry, and multi-window restoration with window frame autosave.
- **First-Class Collapsible Favorites Sidebar:** Create virtual collapsible Groups (not tied to any directory) with full manual drag-and-drop ordering of groups and items, pin deep-linked folders with custom labels (`Client Site · Theme`), custom icons (auto folder icon, PNG/SVG/ICNS, SF Symbol, Emoji), corner badges (`paintbrush.fill`, `hammer.fill`, etc.), color dots, smart Local WP theme detection, **one-click Path Finder Sidebar Import**, Recent Folders, and mounted Devices / SMB Volumes with Eject.
- **Connect to Server (`⇧⌘K`):** SMB (Linux Samba, Windows, Mac, NAS), AFP and NFS addresses, bare server names, `\\server\share` paths, servers found on the network, saved and recent servers, and favorites that reconnect their own server. `smb://` addresses also work in `⇧⌘G` and `⌘K`.
- **The Finder basics:** Share and AirDrop, Get Info (`⌘I`), Open in New Window, Eject (`⌘E`), Empty Trash (`⇧⌘⌫`), Deselect All (`⌥⌘A`), Set as Desktop Picture, and Go shortcuts for Applications, Utilities, iCloud Drive and Computer.
- **Path Finder–Grade Find Files (`⌘F`):** Scope pills (Current Folder, Home, Computer, Servers, Other…), Fast Spotlight (`mdfind`) and Deep Scan engines, dynamic `+` / `-` criteria builder (Name, Extension, Content, Kind, Tag, Color Label dots, Size with B/KB/MB/GB, Modified/Created/Opened dates), Saved Searches, and sortable results table with Quick Look & Reveal.
- **Copy Path in Any Format (`⌥⌘C` / toolbar menu):** POSIX, Shell-Escaped (`⇧⌥⌘C`), Tilde (`~/`), `file://` URL, Relative to Project/Git Root, Filename, Stem, Markdown Link, HTML Snippet, CSS `url()`.
- **Full File Operations & Safety:** Guarded FIFO transfer queue with pause/resume/cancel, durable local journal (`~/Library/Application Support/FinderBreck/transfer-queue.json`), guarded Undo/Redo, Move to Trash (`⌘⌫`), **Delete Immediately** (`⌥⌘⌫` with identity check & confirmation), **Trash Manager** (browse, restore, empty Trash), FolderSync & Merge, Batch Rename (including `kebab-case` web slugify), ZIP/TAR/TAR.GZ/TAR.BZ2 archives, Tag colors, Ordinary POSIX permissions, Symlinks & Finder Aliases, Folder Size + drilldown, Duplicates, 6 Checksums, UTF-8 Text & Hex editors, Open With, Process Viewer, and New File from Template.
- **Embedded Terminal Shelf (`⌥⌘J`) & Command Palette (`⌘K`):** SwiftTerm zsh shelf auto-starts in the active folder, supports safe idle-prompt folder following (`tcgetpgrp` check), explicit `cd Here`, external editor/terminal launchers, and clean PTY cleanup on Quit. `⌘K` fuzzy-jumps across Favorites, Recent Folders, Subfolders, and Commands.
- **Default File Browser:** one switch in Settings → General (also in the FinderBreck menu) sends “Show in Finder” from other apps, `open .` and folder links to FinderBreck.
- **Design & Front-End Superpowers:** Rich Media & Code Inspector (checkerboard transparency, dimensions, aspect ratio, DPI, **dominant color palette swatches with click-to-copy `#HEX`**, SVG `<svg>` & Data URI copy, Font specimen preview, inline code preview), Web Image Optimizer (**WebP, AVIF, HEIC, PNG, JPEG, TIFF** with web width presets), live status-bar **Git branch + dirty count** and **Local WP quick-jump** pills, and 2-file Compare (unified text diff & interactive visual image slider).

## Linux

There is a separate version for Oracle Linux 10 with GNOME in [linux/](linux/README.md).

## Licenses & Third-Party Packages

- [SwiftTerm](https://github.com/migueldeicaza/SwiftTerm) 1.99.6 (MIT, license bundled in `Contents/Resources/SwiftTerm-LICENSE.txt`).
- System `libarchive` (macOS SDK) for guarded ZIP/TAR/TAR.GZ/TAR.BZ2 extraction.
