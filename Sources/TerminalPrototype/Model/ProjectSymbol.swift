/// A symbol of the system that fits the name of a project without an icon.
nonisolated enum ProjectSymbol {
    /// The last word of a name says most: a "ticket shop" is a shop. The folder only counts if the name says nothing.
    static func find(name: String, folder: String) -> String? {
        let folder = folder.split(separator: "/").last.map(String.init) ?? ""
        return [name, folder].lazy.compactMap { text in
            words(of: text).reversed().lazy.compactMap(symbol).first
        }.first
    }

    private static func words(of text: String) -> [String] {
        text.lowercased().split { !$0.isLetter }.map(String.init)
    }

    private static func symbol(for word: String) -> String? {
        if let symbol = symbols[word] { return symbol }
        if word.hasSuffix("ies"), let symbol = symbols[word.dropLast(3) + "y"] { return symbol }
        return word.hasSuffix("s") ? symbols[String(word.dropLast())] : nil
    }

    static let symbols: [String: String] = {
        let groups = [
            "house": "home",
            "arrow.down.to.line": "download",
            "doc": "document file pdf",
            "menubar.dock.rectangle": "desktop",
            "photo": "photo picture image gallery wallpaper",
            "film": "film movie video",
            "music.note": "audio music podcast sound",
            "terminal": "cli dotfiles shell terminal",
            "globe": "browser homepage landing site web website",
            "newspaper": "blog magazine news",
            "book": "book docs documentation guide handbook manual wiki",
            "pencil.line": "journal note writing",
            "graduationcap": "course school study thesis university",
            "magnifyingglass": "analysis research search",
            "cylinder.split.1x2": "data database db lake sql warehouse",
            "chart.bar": "analytics chart dashboard metric report statistic",
            "plus.forwardslash.minus": "calculator cost math pricing",
            "creditcard": "accounting bank billing budget finance invoice payment tax",
            "cart": "checkout commerce ecommerce shop store",
            "envelope": "email mail newsletter",
            "bubble.left": "bot chat message messenger support",
            "calendar": "calendar event schedule",
            "ticket": "ticket",
            "map": "location map travel trip",
            "server.rack": "backend cluster deployment devops infra infrastructure server",
            "cloud": "cloud",
            "powerplug":"api connector integration mcp webhook",
            "puzzlepiece.extension": "addon extension plugin",
            "network": "edge gateway network proxy router",
            "arrow.triangle.2.circlepath": "backup migration sync",
            "arrow.triangle.branch": "automation etl flow pipeline workflow",
            "brain": "agent ai assistant llm ml prompt skill",
            "lock": "access auth login password secret security vault",
            "person.2": "contact crm customer people team user",
            "building.2": "company office",
            "gamecontroller": "game",
            "flask": "demo emulator experiment lab playground poc prototype sandbox simulator test",
            "paintbrush": "brand design font icon theme ui",
            "list.bullet.clipboard":"audit check lint todo validator",
            "wrench.and.screwdriver": "helper script tool toolkit util utility",
            "shippingbox": "library module package sdk",
            "iphone": "android ios mobile",
            "square.on.square": "boilerplate template",
            "briefcase": "career job work",
            "archivebox": "archive",
            "fork.knife": "cooking food kitchen recipe restaurant",
            "heart": "fitness health",
        ]
        return Dictionary(uniqueKeysWithValues: groups.flatMap { symbol, words in
            words.split(separator: " ").map { (String($0), symbol) }
        })
    }()
}
