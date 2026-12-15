# FinderBreck — Product Spec

A fast, native macOS 14+ file browser built for Danny Breckenridge's design and front-end development workflow. Replaces Finder and Path Finder with cleaner UX, zero legacy bloat, and developer/design-native superpowers.

## Design Principles
- **Better than Path Finder, not a binary clone:** Keep every daily-driver Finder and Path Finder capability that matters, drop legacy bloat (CD burning, RAM disks, Drop Stack clutter), and elevate the visual craft and UX.
- **Native macOS speed & safety:** SwiftUI + AppKit (`NSTableView`, `QLPreviewView`, `SwiftTerm`), off-main-actor filesystem I/O, guarded transfer queue with durable journal and guarded Undo/Redo, stable Apple Development signing.
- **Built for design + front-end work:** Deep Local WP theme trees, Next.js/Vercel/Swift repos, brand/web image assets, SVGs, fonts, Git, and terminal workflows.

## Feature Architecture

### 1. Core File Management & Visual Polish
- **Views:** Fast switching (`⌘1` Icons, `⌘2` List, `⌘3` Columns + toolbar segmented control).
  - Crisp Miller Columns with folder headers, folders-first sorting, keyboard navigation, resizable widths, and inline tag dots.
  - Native AppKit List view with sortable headers, kind grouping, type-select, multi-item drag/drop, and inline tag dots.
  - Responsive Icon Grid with clean selection & Quick Look thumbnails.
- **Layout:** Dual panes (horizontal & vertically stacked), independent tabs per pane, named Tab Sets, persistent Bookmark Bar, clickable Breadcrumb Path Bar with sibling folder dropdowns, 4-edge dockable modules, and customizable Accent / Folder Tint theme (including magenta/pink preset).
- **File Operations:** Copy/Move to Other Pane, Duplicate, Inline Rename (`Return`), New Folder / New File from Template, Symlinks & Finder Aliases, **Move to Trash (`⌘⌫`)**, **Delete Immediately (`⌥⌘⌫`)** with explicit confirmation, Trash Browser, Tag Colors, Batch Rename (with web-safe `kebab-case` / slugify presets), FolderSync & Merge, Compress/Extract (ZIP, TAR, TAR.GZ, TAR.BZ2), Folder Size + drilldown, Duplicates, 6 Checksums, Ordinary POSIX Permissions, Open With, Text/Hex editors, Process Viewer.
- **Copy Path in Any Format:** POSIX, Shell-escaped, Tilde (`~/`), `file://` URL, Relative to Project/Git Root, Filename, Stem, Markdown link, HTML `<img>` / CSS `url(...)`.

### 2. First-Class Collapsible Favorites Sidebar
- **Manual Collapsible Groups:** Create virtual section headers (not tied to any directory) that expand/collapse cleanly while preserving 100% manual drag-and-drop ordering of groups and items inside them. (e.g., a `Clients` group containing the actual `Clients` folder plus individual client folders.)
- **Rich Deep-Link Favorites:** Pin any deep folder (e.g., `~/Sites/gracewater/app/public/wp-content/themes/salient-child`) with a custom label (`Gracewater · Theme`), custom icon (auto-inherits folder icon, or choose PNG/SVG/ICNS, SF Symbol, emoji, or corner badge), and optional tint color — zero manual symlinks required.
- **One-Click Path Finder Import:** Reads Danny's existing Path Finder sidebar favorites (including `~/Documents/Path Finder Shortcuts/` custom names & folder icons) and builds grouped, ready-to-use Favorites immediately.
- **Recent Folders & Devices:** Live recent-folder history plus mounted volumes & network shares (e.g., `Macintosh HD`, `m5workhorse`) with Eject button.
- **Drag-to-Favorite:** Drop files onto any sidebar favorite to copy/move directly there.

### 3. Path Finder–Grade Find Files (Better UX)
- **Single unified Find experience** (`⌘F` quick filter or `⇧⌘F` Find Files — no duplicate confusing search buttons).
- **Scope pills:** Current Folder, Home, Computer (Spotlight-accelerated `mdfind` when available + deep scan toggle), Servers (`/Volumes`), Others… (custom folder picker).
- **Dynamic `+` / `-` criteria builder:** Name (contains/begins/ends/is/regex), Extension, Content, Kind (Any/Folder/Image/Audio/Video/PDF/Code/Text/Archive/Font/App), Tag, Color Label (clickable dots), Size (B/KB/MB/GB), Last Modified / Created / Last Opened dates.
- **Saved Searches** + sortable results table with icons, Quick Look, Reveal in Pane, Open in New Tab, Copy Path, and Trash.

### 4. Smart Embedded Terminal Shelf & Command Palette (`⌘K`)
- **Directory-aware Terminal Shelf (`⌥⌘J`):** Auto-starts zsh in the currently viewed folder, with safe follow-folder option (when idle at prompt) + one-click "cd Here" / "New Shell Here" and quick launchers (Terminal, Cursor/VS Code, Antigravity, Claude Code).
- **Command Palette (`⌘K`):** Fuzzy jump to any Favorite, Recent Folder, Open Tab, or run any FinderBreck command without leaving the keyboard.

### 5. Design & Front-End Developer Superpowers
- **Rich Media & Code Inspector:** Image/SVG checkerboard preview, dimensions, aspect ratio, color profile, **dominant color palette swatches (click to copy `#HEX`)**, SVG inline/data-URI quick copy, Font specimen preview (`.woff2`/`.otf`/`.ttf`), and syntax-highlighted code preview (`.php`, `.css`, `.js`, `.ts`, `.tsx`, `.json`, `.md`, `.swift`, `.html`).
- **Web Image Optimizer:** Batch convert to **WebP, AVIF, PNG, JPEG, TIFF** with web width presets (`2400w`, `1600w`, `1200w`, `@1x` half-scale) and quality control.
- **Project & WordPress Context Bar:** Live Git branch + dirty count pill (click for Diff/Stage/Unstage) and Local WP quick-jump pill (`themes`, `salient-child`, `plugins`, `uploads`, `logs`).
- **2-File Compare:** Side-by-side text diff for 2 selected text/code files, and interactive before/after visual slider for 2 selected images.
