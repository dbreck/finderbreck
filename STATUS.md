# FinderBreck current status

Updated 2026-12-15. FinderBreck has transitioned from strict Path Finder binary-parity chasing to a dedicated, modern macOS 14+ file browser built for Danny Breckenridge's design and front-end development workflow (see `docs/SPEC.md`).

## Build & verification
- **Signed release app:** `build/FinderBreck.app` signed with `Apple Development: Daniel Breckenridge (UGZ8K97ZCF)` (preserves macOS Full Disk Access across rebuilds; never reset TCC).
- **Automated tests:** **116 tests pass** (97 core + 19 app tests), including new tests for all 10 Copy Path formats, guarded permanent delete, web-safe `kebab-case` batch rename, multi-criteria Find Files, WebP/AVIF/HEIC image conversion, collapsible manual Favorites groups, and smart Local WP theme pinning.
- **Git:** Local checkpoint commits on `codex/native-browser` (nothing pushed or published yet).
- **Domain:** `finderbreck.app` registered in Cloudflare (`dbreck@gmail.com` via Google login).

## Implemented capabilities
- **Core navigation & visual craft:**
  - Dark/Light/System appearance + customizable Accent & Folder Tint theme (Magenta default; tints ordinary folders while preserving custom client/brand folder icons) + Compact/Comfortable density in Settings (`⌘,`).
  - Instant view switching (`⌘1` Icons, `⌘2` List, `⌘3` Columns) with Miller Columns headers, inline Finder tag color dots, crisp 1pt column dividers, dual panes (horizontal & vertical stack), independent tabs, named Tab Sets, persistent Bookmark Bar, and clickable Breadcrumb Path Bar with live sibling-folder chevron dropdowns + inline `⇧⌘G` path editing.
  - Multi-window independent restoration with window frame autosave and lazy Workspace initialization (0.0% idle CPU).
  - Optional 4-edge dockable modules (Inspector, Embedded Terminal, Collection Shelf hidden by default).
- **First-class collapsible Favorites sidebar:**
  - Manual virtual collapsible Groups (not tied to any directory) with drag-and-drop ordering of groups and items inside groups, persisted collapse state, and color dots.
  - Rich deep-link favorites with custom labels (`Gracewater · Theme`), auto-inherited custom folder icons (or custom PNG/SVG/ICNS image, SF Symbol, Emoji), corner badges (`paintbrush.fill`, `hammer.fill`, etc.), and smart Local WP theme detection.
  - **One-click Import from Path Finder** (read-only SQLite import of Path Finder favorites into collapsible groups preserving symlink labels and folder icons).
  - Live Recent Folders and mounted Devices / SMB Volumes (with Eject button).
- **Path Finder–grade Find Files (`⇧⌘F`):**
  - Scope pills (Current Folder, Home, Computer, Servers, Other…) with both **Fast Spotlight (`mdfind`)** and **Deep Scan** engines.
  - Dynamic `+` / `-` criteria builder (Name, Extension, Content, Kind, Tag, Color Label dots, Size with B/KB/MB/GB, Last Modified / Created / Last Opened dates) + Saved Searches + sortable results table with Quick Look & Reveal.
- **Copy Path in any format & File operations:**
  - 10 Copy Path formats: POSIX, Shell-Escaped, Tilde (`~/`), `file://` URL, Relative to Project/Git Root, Filename, Stem, Markdown Link, HTML Snippet, CSS `url()`.
  - Move to Trash (`⌘⌫`), **Delete Immediately** (`⌥⌘⌫`, identity-guarded with critical confirmation), and dedicated **Trash Manager** (`TrashSheet` with Empty Trash & restore).
  - Guarded FIFO transfer queue with pause/resume/cancel, durable journal, Undo/Redo, FolderSync/Merge, Batch Rename (with `kebab-case` web slugify), ZIP/TAR/TAR.GZ/TAR.BZ2 archives, Folder Size + drilldown, Duplicates, 6 Checksums, Tag colors, Ordinary POSIX permissions, Open With, Text/Hex editors, Process Viewer, New File from Template.
- **Embedded Terminal Shelf & Command Palette (`⌘K`):**
  - SwiftTerm zsh shelf (`⌥⌘J`) auto-starts in the active folder, supports safe idle-prompt `follow folder` (`tcgetpgrp` check so it never types into a foreground command), explicit `cd Here`, external editor/terminal launchers, and clean PTY teardown on Quit (`applicationWillTerminate`).
  - Fuzzy `⌘K` Command Palette across Favorites, Recent Folders, Subfolders, and Actions.
- **Design & front-end superpowers:**
  - Rich Media & Code Inspector: checkerboard transparency preview, pixel dimensions, aspect ratio, DPI, color profile, **dominant color palette swatches (click to copy `#HEX`)**, SVG `<svg>` & Data URI copy, Font specimen preview (`.ttf`/`.otf`), and inline code preview.
  - Web Image Optimizer: batch convert to **WebP, AVIF, HEIC, PNG, JPEG, TIFF** with web width presets (`2400w`, `1600w`, `1200w`, `800w`) and quality control.
  - Status bar live **Git branch + dirty count pill** (click for Diff/Stage/Unstage), **WordPress quick-jump pill** (`salient-child`, `themes`, `plugins`, `uploads`, `logs`), and live disk space.
  - 2-file Compare (`FileDiffSheet`): unified text diff for 2 text/code files and interactive visual before/after slider for 2 images.
