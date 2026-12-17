import AppKit
import Foundation

/// Curated, categorized catalog of SF Symbols (with both outline/line and filled variants)
/// and Emojis for Favorites groups and pinned folders.
enum SidebarIconCatalog {

    // MARK: - SF Symbols

    enum SymbolStyle: String, CaseIterable, Identifiable {
        case outline = "Line"
        case filled = "Filled"
        var id: String { rawValue }
    }

    enum SymbolCategory: String, CaseIterable, Identifiable {
        case all = "All"
        case folders = "Folders & Files"
        case work = "Work & Clients"
        case code = "Code & Dev"
        case design = "Design & Media"
        case personal = "Home & Life"
        case shapes = "Shapes & Marks"

        var id: String { rawValue }
    }

    struct SymbolItem: Identifiable, Hashable {
        /// Base (outline/line) SF Symbol name.
        let baseName: String
        /// Optional explicit filled variant name; when nil, `.fill` is tried automatically if it exists.
        let filledName: String?
        let category: SymbolCategory
        let keywords: [String]

        var id: String { baseName }

        /// Resolves the actual macOS SF Symbol name for the chosen style, falling back safely to `baseName`.
        func resolvedName(for style: SymbolStyle) -> String {
            switch style {
            case .outline:
                return baseName
            case .filled:
                if let explicit = filledName, SidebarIconCatalog.symbolExists(explicit) {
                    return explicit
                }
                let candidate = baseName.hasSuffix(".fill") ? baseName : "\(baseName).fill"
                if SidebarIconCatalog.symbolExists(candidate) {
                    return candidate
                }
                return baseName
            }
        }

        func matches(_ query: String) -> Bool {
            let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return true }
            if baseName.localizedStandardContains(trimmed) { return true }
            return keywords.contains { $0.localizedStandardContains(trimmed) }
        }
    }

    /// Cached check so scrolling or filtering the grid never repeatedly hits AppKit image lookup.
    private static let lock = NSLock()
    private static var existenceCache: [String: Bool] = [:]

    static func symbolExists(_ name: String) -> Bool {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        lock.lock()
        if let cached = existenceCache[trimmed] {
            lock.unlock()
            return cached
        }
        lock.unlock()
        let exists = NSImage(systemSymbolName: trimmed, accessibilityDescription: nil) != nil
        lock.lock()
        existenceCache[trimmed] = exists
        lock.unlock()
        return exists
    }

    /// Infers whether a stored SF Symbol name is filled or outline so the picker opens on the matching style.
    static func inferredStyle(for symbolName: String) -> SymbolStyle {
        symbolName.hasSuffix(".fill") ? .filled : .outline
    }

    /// Strips `.fill` to match a catalog item's `baseName` when highlighting the active selection.
    static func baseSymbolName(for symbolName: String) -> String {
        if symbolName.hasSuffix(".fill") {
            let stripped = String(symbolName.dropLast(".fill".count))
            if symbolExists(stripped) { return stripped }
        }
        return symbolName
    }

    private static func sym(_ base: String, filled: String? = nil, _ category: SymbolCategory, _ keywords: String...) -> SymbolItem {
        SymbolItem(baseName: base, filledName: filled, category: category, keywords: keywords)
    }

    static let allSymbols: [SymbolItem] = [
        // Folders & Files
        sym("folder", .folders, "directory", "group", "files"),
        sym("folder.badge.plus", .folders, "new", "add", "directory"),
        sym("folder.badge.gearshape", .folders, "settings", "config", "project"),
        sym("folder.badge.person.crop", .folders, "shared", "client", "team"),
        sym("tray", .folders, "inbox", "box", "queue"),
        sym("tray.full", .folders, "inbox", "stack", "archive"),
        sym("tray.2", .folders, "boxes", "collections", "stack"),
        sym("archivebox", .folders, "archive", "backup", "zip", "storage"),
        sym("shippingbox", .folders, "package", "bundle", "deliverables", "release"),
        sym("doc", .folders, "file", "document", "page"),
        sym("doc.text", .folders, "notes", "readme", "markdown", "copy"),
        sym("doc.richtext", .folders, "article", "spec", "brief", "layout"),
        sym("doc.on.doc", .folders, "copy", "templates", "duplicates"),
        sym("doc.zipper", .folders, "zip", "compressed", "archive"),
        sym("list.bullet.rectangle", .folders, "list", "tasks", "checklist", "index"),
        sym("note.text", .folders, "memo", "notes", "scratch"),
        sym("book", .folders, "docs", "manual", "guide", "reading"),
        sym("books.vertical", .folders, "library", "resources", "reference", "vault"),
        sym("bookmark", .folders, "saved", "favorite", "pin"),
        sym("paperclip", .folders, "attachments", "assets", "files"),
        sym("link", .folders, "url", "shortcut", "alias", "symlink"),
        sym("square.stack.3d.up", .folders, "layers", "stack", "collections", "assets"),
        sym("externaldrive", .folders, "disk", "drive", "volume", "ssd"),
        sym("internaldrive", .folders, "mac", "disk", "local", "hd"),
        sym("server.rack", .folders, "server", "host", "infra", "cloud"),
        sym("icloud", .folders, "cloud", "sync", "drive"),
        sym("arrow.down.circle", .folders, "downloads", "incoming"),
        sym("clock.arrow.circlepath", .folders, "recent", "history", "backup"),

        // Work & Clients
        sym("briefcase", .work, "work", "agency", "business", "client", "projects"),
        sym("building.2", .work, "clients", "company", "office", "real estate", "property"),
        sym("building", .work, "office", "tower", "corporate"),
        sym("storefront", .work, "shop", "commerce", "retail", "store"),
        sym("person", .work, "user", "me", "personal", "profile"),
        sym("person.2", .work, "team", "clients", "people", "group"),
        sym("person.3", .work, "agency", "organization", "crew", "company"),
        sym("person.crop.circle", .work, "account", "contact", "avatar"),
        sym("person.crop.square", .work, "badge", "member", "portfolio"),
        sym("crown", .work, "vip", "priority", "featured", "top"),
        sym("star", .work, "favorite", "starred", "important", "hot"),
        sym("rosette", .work, "award", "brand", "premium", "featured"),
        sym("flag", .work, "milestone", "launch", "marked"),
        sym("pin", .work, "pinned", "sticky", "quick"),
        sym("mappin.and.ellipse", .work, "location", "map", "site", "property"),
        sym("map", .work, "mapbox", "plan", "masterplan", "area"),
        sym("globe", .work, "web", "website", "sites", "domain", "internet"),
        sym("globe.americas", .work, "world", "web", "public", "sites"),
        sym("network", .work, "web", "internet", "sites", "api"),
        sym("megaphone", .work, "marketing", "campaign", "launch", "promo"),
        sym("chart.bar", .work, "analytics", "metrics", "reports", "data"),
        sym("chart.line.uptrend.xyaxis", .work, "growth", "seo", "traffic", "finance"),
        sym("chart.pie", .work, "budget", "stats", "breakdown"),
        sym("dollarsign.circle", .work, "billing", "invoice", "money", "finance"),
        sym("creditcard", .work, "payments", "stripe", "expenses"),
        sym("bag", .work, "products", "ecommerce", "retail"),
        sym("tag", .work, "label", "category", "price", "brand"),
        sym("calendar", .work, "schedule", "deadlines", "events", "timeline"),
        sym("clock", .work, "time", "tracking", "hours", "recent"),
        sym("checkmark.seal", .work, "approved", "verified", "done", "live"),
        sym("target", .work, "goals", "focus", "kpi"),
        sym("scope", .work, "focus", "research", "audit"),

        // Code & Dev
        sym("terminal", .code, "shell", "cli", "zsh", "bash", "dev"),
        sym("chevron.left.forwardslash.chevron.right", .code, "code", "html", "dev", "frontend", "web"),
        sym("curlybraces", .code, "json", "css", "js", "swift", "code"),
        sym("hammer", .code, "build", "tools", "xcode", "compile"),
        sym("wrench", .code, "fix", "utility", "maintenance", "tools"),
        sym("wrench.and.screwdriver", .code, "dev", "tools", "settings", "config"),
        sym("gearshape", .code, "settings", "config", "system", "preferences"),
        sym("gearshape.2", .code, "automation", "workflow", "engine", "system"),
        sym("cpu", .code, "ai", "compute", "mac", "hardware", "scripts"),
        sym("memorychip", .code, "chip", "hardware", "system", "performance"),
        sym("desktopcomputer", .code, "mac", "workstation", "apps", "applications"),
        sym("laptopcomputer", .code, "macbook", "local", "dev", "apps"),
        sym("display", .code, "screen", "monitor", "web", "ui"),
        sym("iphone", .code, "mobile", "ios", "app", "responsive"),
        sym("ipad", .code, "tablet", "app", "touch"),
        sym("keyboard", .code, "shortcuts", "typing", "input"),
        sym("command", .code, "mac", "shortcuts", "apps", "applications"),
        sym("cube", .code, "3d", "component", "model", "package", "module"),
        sym("cylinder.split.1x2", .code, "database", "supabase", "sql", "storage"),
        sym("point.3.connected.trianglepath.dotted", .code, "graph", "nodes", "pipeline", "ai"),
        sym("arrow.triangle.branch", .code, "git", "branch", "repo", "github"),
        sym("ladybug", .code, "bug", "debug", "qa", "test"),
        sym("bolt", .code, "fast", "action", "power", "api", "energy"),
        sym("powerplug", .code, "plugin", "wordpress", "extension", "integration"),
        sym("cable.connector", .code, "api", "bridge", "mcp", "sync"),
        sym("wifi", .code, "network", "online", "remote"),
        sym("lock", .code, "private", "secrets", "security", "vault"),
        sym("key", .code, "credentials", "auth", "token", "ssh"),
        sym("shield", .code, "security", "guard", "backup", "safe"),
        sym("app.dashed", .code, "prototype", "sandbox", "experiments", "beta"),

        // Design & Media
        sym("paintbrush", .design, "theme", "wordpress", "css", "design", "style"),
        sym("paintbrush.pointed", .design, "art", "illustration", "brush", "creative"),
        sym("paintpalette", .design, "brand", "colors", "palette", "design"),
        sym("pencil", .design, "edit", "draft", "writing", "sketch"),
        sym("pencil.and.outline", .design, "draw", "design", "wireframe"),
        sym("highlighter", .design, "markup", "review", "notes"),
        sym("eyedropper", .design, "color", "swatch", "sample"),
        sym("wand.and.stars", .design, "magic", "ai", "generate", "effects"),
        sym("sparkles", .design, "ai", "new", "featured", "polish", "ideas"),
        sym("ruler", .design, "layout", "grid", "specs", "dimensions"),
        sym("square.on.circle", .design, "shapes", "vector", "figma", "graphics"),
        sym("circle.hexagongrid", .design, "icons", "patterns", "system"),
        sym("grid", .design, "layout", "gallery", "wall", "wireframe"),
        sym("viewfinder", .design, "focus", "capture", "screenshot", "camera"),
        sym("camera", .design, "photos", "photography", "shots", "media"),
        sym("photo", .design, "image", "picture", "assets", "graphics"),
        sym("photo.on.rectangle", .design, "gallery", "mockups", "images", "renders"),
        sym("film", .design, "video", "reel", "motion", "premiere", "remotion"),
        sym("video", .design, "movie", "recording", "footage", "media"),
        sym("play.rectangle", .design, "media", "youtube", "demo", "reel"),
        sym("music.note", .design, "audio", "sound", "music", "tracks"),
        sym("waveform", .design, "audio", "podcast", "voice", "sound"),
        sym("headphones", .design, "audio", "music", "listen"),
        sym("mic", .design, "voice", "recording", "podcast"),
        sym("textformat", .design, "fonts", "typography", "type"),
        sym("character", .design, "fonts", "glyphs", "type", "lettering"),
        sym("scissors", .design, "cut", "edit", "trim", "clip"),
        sym("crop", .design, "resize", "frame", "image"),

        // Home & Life
        sym("house", .personal, "home", "personal", "main", "root"),
        sym("lamp.desk", .personal, "studio", "desk", "workspace", "study"),
        sym("cup.and.saucer", .personal, "coffee", "break", "casual", "daily"),
        sym("fork.knife", .personal, "food", "recipes", "dining"),
        sym("leaf", .personal, "nature", "organic", "green", "garden"),
        sym("flame", .personal, "hot", "active", "urgent", "fire"),
        sym("drop", .personal, "water", "clean", "clear", "color"),
        sym("snowflake", .personal, "cold", "freeze", "archive", "winter"),
        sym("sun.max", .personal, "day", "bright", "summer", "light"),
        sym("moon", .personal, "night", "dark", "quiet", "sleep"),
        sym("cloud", .personal, "weather", "cloud", "sync", "sky"),
        sym("heart", .personal, "favorite", "love", "personal", "family"),
        sym("bolt.heart", .personal, "health", "fitness", "energy"),
        sym("gamecontroller", .personal, "games", "fun", "play", "side project"),
        sym("trophy", .personal, "wins", "awards", "goals", "sports"),
        sym("dumbbell", .personal, "fitness", "gym", "workout"),
        sym("figure.run", .personal, "run", "sports", "active"),
        sym("bicycle", .personal, "bike", "outdoors", "ride"),
        sym("car", .personal, "auto", "drive", "travel"),
        sym("airplane", .personal, "travel", "trips", "flights"),
        sym("sailboat", .personal, "boat", "coastal", "marina", "sailing"),
        sym("pawprint", .personal, "pets", "dog", "cat", "animals"),
        sym("gift", .personal, "presents", "wishlist", "bonus"),
        sym("lightbulb", .personal, "ideas", "brainstorm", "concepts", "side projects"),
        sym("brain", .personal, "second brain", "obsidian", "knowledge", "ai"),
        sym("eye", .personal, "inspiration", "watch", "preview", "look"),
        sym("paperplane", .personal, "send", "outbound", "deliver", "publish"),
        sym("envelope", .personal, "email", "mail", "newsletter", "inbox"),
        sym("bubble.left", .personal, "chat", "messages", "feedback", "comments"),
        sym("bell", .personal, "alerts", "reminders", "notifications"),

        // Shapes & Marks
        sym("circle", .shapes, "dot", "round", "bullet", "shape"),
        sym("smallcircle.filled.circle", .shapes, "target", "radio", "dot", "ring"),
        sym("square", .shapes, "box", "block", "shape"),
        sym("triangle", .shapes, "delta", "vercel", "shape", "arrow"),
        sym("diamond", .shapes, "gem", "shape", "accent", "rhombus"),
        sym("hexagon", .shapes, "hex", "polygon", "node", "shape"),
        sym("pentagon", .shapes, "polygon", "shape"),
        sym("seal", .shapes, "badge", "stamp", "starburst"),
        sym("app", .shapes, "squircle", "rounded", "icon", "app"),
        sym("capsule", .shapes, "pill", "tag", "shape"),
        sym("plus.circle", .shapes, "add", "new", "more"),
        sym("checkmark.circle", .shapes, "done", "complete", "ready", "ok"),
        sym("exclamationmark.triangle", .shapes, "warning", "alert", "urgent", "important"),
        sym("questionmark.circle", .shapes, "help", "unknown", "todo"),
        sym("info.circle", .shapes, "info", "details", "about"),
        sym("number", .shapes, "hash", "tag", "channel", "index"),
        sym("at", .shapes, "mention", "handle", "email", "social"),
        sym("infinity", .shapes, "loop", "forever", "sync"),
        sym("arrow.up.right.square", .shapes, "external", "export", "launch", "open"),
        sym("suit.spade", .shapes, "cards", "spade", "mark"),
        sym("suit.club", .shapes, "cards", "club", "mark"),
        sym("suit.diamond", .shapes, "cards", "diamond", "mark")
    ]

    /// Filtered symbols guaranteed to exist on the running macOS version.
    static func symbols(in category: SymbolCategory, matching query: String) -> [SymbolItem] {
        allSymbols.filter { item in
            (category == .all || item.category == category)
                && item.matches(query)
                && symbolExists(item.baseName)
        }
    }

    // MARK: - Emojis

    enum EmojiCategory: String, CaseIterable, Identifiable {
        case all = "All"
        case work = "Work & Dev"
        case design = "Design & Media"
        case objects = "Objects"
        case nature = "Nature & Places"
        case faces = "Faces & Life"
        case symbols = "Symbols"

        var id: String { rawValue }
    }

    struct EmojiItem: Identifiable, Hashable {
        let character: String
        let name: String
        let category: EmojiCategory
        let keywords: [String]

        var id: String { character }

        func matches(_ query: String) -> Bool {
            let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return true }
            if character == trimmed { return true }
            if name.localizedStandardContains(trimmed) { return true }
            return keywords.contains { $0.localizedStandardContains(trimmed) }
        }
    }

    private static func em(_ char: String, _ name: String, _ category: EmojiCategory, _ keywords: String...) -> EmojiItem {
        EmojiItem(character: char, name: name, category: category, keywords: keywords)
    }

    static let allEmojis: [EmojiItem] = [
        // Work & Dev
        em("📁", "Folder", .work, "directory", "files", "group"),
        em("📂", "Open Folder", .work, "directory", "files"),
        em("🗂️", "Card Index", .work, "organize", "tabs", "archive", "clients"),
        em("🗃️", "Card File Box", .work, "storage", "archive", "records"),
        em("🗄️", "File Cabinet", .work, "archive", "office", "files"),
        em("💼", "Briefcase", .work, "business", "agency", "clients", "work"),
        em("🏢", "Office Building", .work, "clients", "company", "real estate", "corporate"),
        em("🏗️", "Construction", .work, "wip", "build", "staging", "development"),
        em("🚀", "Rocket", .work, "launch", "ship", "deploy", "fast", "project"),
        em("💻", "Laptop", .work, "code", "dev", "mac", "apps", "applications"),
        em("🖥️", "Desktop Computer", .work, "mac", "workstation", "apps"),
        em("⌨️", "Keyboard", .work, "typing", "code", "shortcuts"),
        em("🛠️", "Hammer and Wrench", .work, "tools", "build", "dev", "config"),
        em("⚙️", "Gear", .work, "settings", "system", "automation", "config"),
        em("🧩", "Puzzle Piece", .work, "plugin", "component", "module", "extension"),
        em("🔌", "Electric Plug", .work, "plugin", "api", "integration", "mcp"),
        em("🧪", "Test Tube", .work, "experiments", "labs", "beta", "sandbox", "tests"),
        em("🔬", "Microscope", .work, "research", "audit", "inspect", "debug"),
        em("🐛", "Bug", .work, "debug", "issues", "qa"),
        em("📦", "Package", .work, "release", "bundle", "deliverables", "npm"),
        em("📬", "Mailbox", .work, "inbox", "email", "deliveries"),
        em("📋", "Clipboard", .work, "tasks", "checklist", "brief", "specs"),
        em("📝", "Memo", .work, "notes", "docs", "draft", "writing"),
        em("📚", "Books", .work, "library", "docs", "resources", "reference"),
        em("🧠", "Brain", .work, "second brain", "ai", "obsidian", "ideas"),
        em("🤖", "Robot", .work, "ai", "agent", "bot", "automation"),
        em("🌐", "Globe", .work, "web", "sites", "domains", "wordpress", "internet"),
        em("🗺️", "World Map", .work, "map", "mapbox", "masterplan", "sites"),
        em("📈", "Chart Increasing", .work, "analytics", "seo", "growth", "metrics"),
        em("💰", "Money Bag", .work, "finance", "billing", "invoices", "budget"),
        em("🏷️", "Label", .work, "tag", "pricing", "brand"),
        em("📌", "Pushpin", .work, "pinned", "favorite", "important"),
        em("🔖", "Bookmark", .work, "saved", "reference", "reading"),
        em("🔑", "Key", .work, "secrets", "auth", "credentials", "access"),
        em("🔒", "Locked", .work, "private", "security", "vault"),

        // Design & Media
        em("🎨", "Artist Palette", .design, "design", "brand", "theme", "colors", "creative"),
        em("🖌️", "Paintbrush", .design, "theme", "paint", "style", "art"),
        em("✏️", "Pencil", .design, "sketch", "draft", "edit", "write"),
        em("🖋️", "Fountain Pen", .design, "copy", "brand", "editorial", "sign"),
        em("📐", "Triangular Ruler", .design, "layout", "grid", "specs", "cad", "architecture"),
        em("🪄", "Magic Wand", .design, "ai", "effects", "polish", "generate"),
        em("✨", "Sparkles", .design, "magic", "ai", "new", "clean", "featured"),
        em("🖼️", "Framed Picture", .design, "images", "photos", "mockups", "assets", "gallery"),
        em("📷", "Camera", .design, "photography", "shots", "media"),
        em("🎬", "Clapper Board", .design, "video", "reel", "motion", "premiere", "remotion"),
        em("🎞️", "Film Frames", .design, "video", "footage", "animation", "frames"),
        em("🎥", "Movie Camera", .design, "video", "production", "film"),
        em("🎵", "Musical Note", .design, "audio", "music", "sound"),
        em("🎧", "Headphones", .design, "audio", "music", "podcast"),
        em("🎙️", "Studio Microphone", .design, "voice", "podcast", "audio"),
        em("🔤", "Input Latin Letters", .design, "fonts", "typography", "type"),
        em("💎", "Gem Stone", .design, "premium", "brand", "jewel", "design"),
        em("🌈", "Rainbow", .design, "colors", "gradient", "spectrum"),
        em("🪩", "Mirror Ball", .design, "disco", "fun", "shiny", "creative"),
        em("🎭", "Performing Arts", .design, "creative", "brand", "story"),
        em("✂️", "Scissors", .design, "cut", "edit", "clips"),

        // Objects
        em("🏠", "House", .objects, "home", "personal", "real estate", "property"),
        em("🏡", "House with Garden", .objects, "residential", "community", "home"),
        em("🛋️", "Couch and Lamp", .objects, "furniture", "decor", "interiors", "living"),
        em("🪑", "Chair", .objects, "furniture", "office", "desk", "seating"),
        em("💡", "Light Bulb", .objects, "ideas", "concepts", "brainstorm", "side projects"),
        em("🔦", "Flashlight", .objects, "search", "inspect", "find"),
        em("🧭", "Compass", .objects, "navigation", "explore", "direction", "finder"),
        em("⏱️", "Stopwatch", .objects, "speed", "performance", "timer", "time"),
        em("📅", "Calendar", .objects, "schedule", "dates", "events"),
        em("🔔", "Bell", .objects, "alerts", "reminders", "notifications"),
        em("📣", "Megaphone", .objects, "marketing", "campaign", "launch"),
        em("🎁", "Wrapped Gift", .objects, "presents", "wishlist", "resources"),
        em("🏆", "Trophy", .objects, "wins", "best", "awards", "featured"),
        em("🎯", "Bullseye", .objects, "focus", "goals", "target", "priority"),
        em("🎮", "Video Game", .objects, "games", "play", "fun", "side project"),
        em("🎸", "Guitar", .objects, "music", "personal", "hobby"),
        em("☕", "Hot Beverage", .objects, "coffee", "daily", "morning", "casual"),
        em("🍺", "Beer Mug", .objects, "drinks", "social", "friday"),
        em("🍕", "Pizza", .objects, "food", "fun"),
        em("🎒", "Backpack", .objects, "travel", "gear", "everyday", "resources"),
        em("🧲", "Magnet", .objects, "leads", "crm", "attract"),
        em("🧰", "Toolbox", .objects, "utilities", "scripts", "tools", "kit"),

        // Nature & Places
        em("🔥", "Fire", .nature, "hot", "active", "urgent", "trending", "priority"),
        em("⚡", "High Voltage", .nature, "fast", "power", "energy", "quick"),
        em("🌟", "Glowing Star", .nature, "favorite", "featured", "star", "top"),
        em("☀️", "Sun", .nature, "bright", "day", "summer", "warm"),
        em("🌙", "Crescent Moon", .nature, "night", "dark", "quiet"),
        em("☁️", "Cloud", .nature, "icloud", "drive", "dropbox", "sync"),
        em("🌊", "Water Wave", .nature, "ocean", "coastal", "marina", "beach", "florida"),
        em("🌴", "Palm Tree", .nature, "beach", "island", "tropical", "coastal"),
        em("🌿", "Herb", .nature, "nature", "green", "fresh", "organic"),
        em("🌲", "Evergreen Tree", .nature, "forest", "outdoors", "nature"),
        em("🌸", "Cherry Blossom", .nature, "pink", "spring", "flower"),
        em("🌵", "Cactus", .nature, "desert", "plant"),
        em("🏔️", "Snow-Capped Mountain", .nature, "peaks", "travel", "outdoors"),
        em("🏝️", "Desert Island", .nature, "vacation", "escape", "coastal"),
        em("⛵", "Sailboat", .nature, "marina", "boat", "coastal", "water"),
        em("✈️", "Airplane", .nature, "travel", "trips", "flights"),
        em("🚗", "Automobile", .nature, "car", "drive", "local"),
        em("🐾", "Paw Prints", .nature, "pets", "dog", "cat", "animals"),
        em("🦋", "Butterfly", .nature, "transform", "creative", "light"),
        em("🦅", "Eagle", .nature, "falcon", "bird", "sharp", "fast"),
        em("🐙", "Octopus", .nature, "github", "multitask", "sea"),
        em("🦊", "Fox", .nature, "clever", "orange", "animal"),

        // Faces & Life
        em("😎", "Smiling Face with Sunglasses", .faces, "cool", "personal", "vibe"),
        em("🤩", "Star-Struck", .faces, "excited", "favorite", "awesome"),
        em("🥳", "Partying Face", .faces, "launch", "celebrate", "fun"),
        em("🤓", "Nerd Face", .faces, "dev", "tech", "code", "learning"),
        em("🧐", "Face with Monocle", .faces, "review", "audit", "inspect", "research"),
        em("🤯", "Exploding Head", .faces, "ideas", "mindblown", "wild"),
        em("👾", "Alien Monster", .faces, "games", "retro", "arcade", "dev"),
        em("👻", "Ghost", .faces, "hidden", "archive", "spooky", "old"),
        em("💀", "Skull", .faces, "dead", "archive", "deprecated"),
        em("👋", "Waving Hand", .faces, "welcome", "intro", "onboarding"),
        em("👍", "Thumbs Up", .faces, "approved", "done", "good"),
        em("🙌", "Raising Hands", .faces, "wins", "celebrate", "done"),
        em("💪", "Flexed Biceps", .faces, "workhorse", "power", "fitness", "strong"),
        em("👀", "Eyes", .faces, "watch", "review", "inspiration", "look"),
        em("🫶", "Heart Hands", .faces, "love", "personal", "family", "favorite"),
        em("👨‍💻", "Technologist", .faces, "dev", "coding", "work", "personal"),

        // Symbols
        em("❤️", "Red Heart", .symbols, "love", "favorite", "personal", "red"),
        em("🩷", "Pink Heart", .symbols, "pink", "magenta", "love", "favorite"),
        em("🧡", "Orange Heart", .symbols, "orange", "love", "warm"),
        em("💛", "Yellow Heart", .symbols, "yellow", "gold", "love"),
        em("💚", "Green Heart", .symbols, "green", "emerald", "love"),
        em("🩵", "Light Blue Heart", .symbols, "cyan", "blue", "love"),
        em("💙", "Blue Heart", .symbols, "blue", "love"),
        em("💜", "Purple Heart", .symbols, "purple", "violet", "love"),
        em("🖤", "Black Heart", .symbols, "black", "dark", "minimal"),
        em("🤍", "White Heart", .symbols, "white", "clean", "light"),
        em("🔴", "Red Circle", .symbols, "dot", "red", "bullet", "priority"),
        em("🟠", "Orange Circle", .symbols, "dot", "orange", "bullet"),
        em("🟡", "Yellow Circle", .symbols, "dot", "yellow", "bullet"),
        em("🟢", "Green Circle", .symbols, "dot", "green", "live", "active"),
        em("🔵", "Blue Circle", .symbols, "dot", "blue", "bullet"),
        em("🟣", "Purple Circle", .symbols, "dot", "purple", "bullet"),
        em("⚫", "Black Circle", .symbols, "dot", "black", "dark"),
        em("⚪", "White Circle", .symbols, "dot", "white", "light"),
        em("⭐", "Star", .symbols, "favorite", "starred", "gold"),
        em("💫", "Dizzy", .symbols, "spark", "motion", "star"),
        em("✅", "Check Mark Button", .symbols, "done", "approved", "ready", "complete"),
        em("⚠️", "Warning", .symbols, "alert", "important", "attention"),
        em("🚩", "Triangular Flag", .symbols, "flag", "priority", "milestone"),
        em("🏁", "Chequered Flag", .symbols, "finish", "launch", "ship"),
        em("♻️", "Recycling Symbol", .symbols, "sync", "loop", "clean"),
        em("♾️", "Infinity", .symbols, "forever", "loop", "always"),
        em("#️⃣", "Keycap Hash", .symbols, "number", "tag", "channel"),
        em("➕", "Plus", .symbols, "add", "new")
    ]

    static func emojis(in category: EmojiCategory, matching query: String) -> [EmojiItem] {
        var seen = Set<String>()
        return allEmojis.filter { item in
            guard seen.insert(item.character).inserted else { return false }
            return (category == .all || item.category == category) && item.matches(query)
        }
    }

    /// Normalizes typed or pasted emoji input down to a single Swift grapheme cluster (handling ZWJ and skin tones).
    /// When the user types/pastes a new emoji into a field that already holds one, takes the newly entered character.
    static func extractSingleEmoji(from raw: String, previous: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        let chars = Array(trimmed)
        if chars.count == 1 { return String(chars[0]) }
        // If user pasted or typed after/before the previous emoji, pick the newly added character.
        if !previous.isEmpty {
            if trimmed.hasPrefix(previous) {
                let added = String(trimmed.dropFirst(previous.count)).trimmingCharacters(in: .whitespacesAndNewlines)
                if let first = added.first { return String(first) }
            }
            if trimmed.hasSuffix(previous) {
                let added = String(trimmed.dropLast(previous.count)).trimmingCharacters(in: .whitespacesAndNewlines)
                if let last = added.last { return String(last) }
            }
        }
        // Otherwise take the first grapheme cluster (prefers an emoji scalar if present).
        if let emojiChar = chars.first(where: { $0.unicodeScalars.contains { $0.properties.isEmojiPresentation || $0.properties.isEmoji } }) {
            return String(emojiChar)
        }
        return String(chars[0])
    }
}
