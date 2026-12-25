import AppKit

/// The picture that a project has of itself: its favicon, app icon or logo.
nonisolated struct ProjectIcon: Sendable {
    /// What a picture needs behind it. A filled one brings its own shape, a drawing on nothing would get lost
    /// on a sidebar as dark or as light as itself.
    enum Backing {
        case none, light, dark
    }

    let image: CGImage
    let backing: Backing

    /// Looks in the folder first, then in the repository around it.
    @concurrent
    static func find(for folder: String) async -> ProjectIcon? {
        for place in places(for: folder) {
            for file in files(in: place) {
                if Task.isCancelled { return nil }
                if let icon = ProjectIcon(file) { return icon }
            }
        }
        return nil
    }

    /// Not the home folder, one above it or its Downloads: what lies in there says nothing about a project.
    static func places(
        for folder: String, home: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> [URL] {
        let start = URL(filePath: folder, directoryHint: .isDirectory).standardizedFileURL
        let home = home.standardizedFileURL
        let isMixed = start.deletingLastPathComponent().path == home.path && mixed.contains(start.lastPathComponent)
        guard !folder.isEmpty, !isMixed, !holds(home, start) else { return [] }
        guard let root = repository(around: start, home: home), root != start else { return [start] }
        return [start, root]
    }

    private static func repository(
        around folder: URL, home: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> URL? {
        var root = folder
        while !isRepository(root) {
            root = root.deletingLastPathComponent()
            if holds(home, root) { return nil }
        }
        return root
    }

    private static func holds(_ home: URL, _ folder: URL) -> Bool {
        (home.path + "/").hasPrefix(folder.path == "/" ? "/" : folder.path + "/")
    }

    // MARK: - Search

    /// The folders of macOS in the home folder that collect files of all kinds.
    private static let mixed: Set<String> = [
        "Applications", "Desktop", "Documents", "Downloads", "Library", "Movies", "Music", "Pictures", "Public",
    ]
    private static let mostFolders = 1500
    private static let skipped: Set<String> = [
        "node_modules", "vendor", "third_party", "pods", "build", "dist", "out", "target", "deriveddata", "venv",
        "__pycache__", "coverage", "test", "tests", "__tests__", "fixtures", "example", "examples",
    ]

    /// Every picture that may be the icon, the best one first. A better name can lie one folder deeper.
    static func files(in folder: URL) -> [URL] {
        // JetBrains projects can name their icon.
        let named = ["svg", "png"].map { folder.appending(path: ".idea/icon.\($0)") }
            .filter { FileManager.default.fileExists(atPath: $0.path) }
        if !named.isEmpty { return named }

        var found: [(file: URL, rank: Int, size: Int)] = []
        var level = [folder]
        var visited = 0
        // What lies deep in a folder that is no repository rarely stands for the whole of it.
        let deepest = repository(around: folder) == nil ? 2 : 5
        let words = folder.lastPathComponent.lowercased().split { !$0.isLetter }.filter { $0.count > 2 }.map(String.init)
        for depth in 0 ... deepest {
            var next: [URL] = []
            for directory in level where visited < mostFolders {
                visited += 1
                let entries = (try? FileManager.default.contentsOfDirectory(
                    at: directory, includingPropertiesForKeys: [.isDirectoryKey], options: .skipsHiddenFiles
                )) ?? []
                for entry in entries {
                    if (try? entry.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true {
                        let isPackage = ["app", "bundle", "xcodeproj"].contains(entry.pathExtension.lowercased())
                        if !isPackage, !skipped.contains(entry.lastPathComponent.lowercased()) { next.append(entry) }
                    } else if let match = match(entry) ?? looseMatch(entry, words: words) {
                        found.append((entry, match.rank + 2 * depth, match.size))
                    } else if entry.lastPathComponent == "index.html", let icon = linkedIcon(in: entry, of: folder) {
                        found.append((icon, (icon.pathExtension.lowercased() == "svg" ? 1 : 3) + 2 * depth, 256))
                    }
                }
            }
            if let best = found.map(\.rank).min(), best <= 2 * (depth + 1) { break }
            // A repository inside is a project of its own, unless the folder only holds a few, such as "app" and "site".
            let repositories = next.filter(isRepository)
            let isOneProject = depth == 0 && !isRepository(folder) && repositories.count <= 3
            level = (isOneProject ? next : next.filter { !repositories.contains($0) }).sorted { $0.path < $1.path }
        }
        return found
            .sorted { ($0.rank, -$0.size, $0.file.path.count, $0.file.path) < ($1.rank, -$1.size, $1.file.path.count, $1.file.path) }
            .map(\.file)
    }

    /// How well a name fits, 0 is best, and the size that it states. Variants such as "logo-white" do not count.
    private static func match(_ file: URL) -> (rank: Int, size: Int)? {
        let name = file.deletingPathExtension().lastPathComponent.lowercased()
        let type = file.pathExtension.lowercased()
        if file.deletingLastPathComponent().pathExtension.lowercased() == "appiconset" {
            return type == "png" ? (0, Int(name.matches(of: /\d+/).last?.output ?? "") ?? 0) : nil
        }
        guard let parts = name.wholeMatch(
            of: /(favicon|(?:app[-_]?)?icon|apple[-_]touch[-_]icon|logo)[-_]?(\d+)?(?:x\d+)?(?:@\dx)?/
        ) else { return nil }
        let size = parts.2.flatMap { Int($0) }
        if let size, size < smallest { return nil }
        let isLogo = parts.1 == "logo", isFavicon = parts.1 == "favicon"
        let rank: Int? = switch type {
        case "svg": isLogo ? 5 : isFavicon ? 0 : 1
        case "icns": isLogo ? 5 : 1
        case "png", "webp": isLogo ? 6 : isFavicon ? 3 : 2
        case "ico": 3
        default: nil
        }
        return rank.map { ($0, size ?? 256) }
    }

    /// Names with more in them, such as "slack-app-icon-1024", or "acme-logo-blue" in the folder "acme-shop".
    private static func looseMatch(_ file: URL, words: [String]) -> (rank: Int, size: Int)? {
        guard ["svg", "png", "webp", "icns"].contains(file.pathExtension.lowercased()) else { return nil }
        let name = file.deletingPathExtension().lastPathComponent.lowercased()
        guard let parts = name.wholeMatch(of: /(?:(.+?)[-_])?(app[-_]?icon|icon|logo|mark)(?:[-_]([a-z]+))?(?:[-_](\d+))?/),
              parts.2.hasPrefix("app") || parts.1.map({ words.contains(String($0)) }) == true
        else { return nil }
        let size = parts.4.flatMap { Int($0) }
        if let size, size < smallest { return nil }
        return (parts.2 == "logo" ? 7 : 5, size ?? 256)
    }

    /// The picture that a web page names as its icon. A path from "/" can start at the page, at the project or in "public".
    private static func linkedIcon(in page: URL, of folder: URL) -> URL? {
        guard let size = try? page.resourceValues(forKeys: [.fileSizeKey]).fileSize, size < 500_000,
              let text = try? String(contentsOf: page, encoding: .utf8),
              let link = text.firstMatch(of: /(?i)<link\s[^>]*rel=["'](?:shortcut )?icon["'][^>]*>/)?.output,
              let path = link.firstMatch(of: /(?i)href=["']([^"'?#]+)/)?.1,
              // The icon of the Vite template says nothing about the project.
              !path.contains(":"), !path.hasPrefix("//"), !path.hasSuffix("vite.svg")
        else { return nil }
        let site = page.deletingLastPathComponent()
        let roots = path.hasPrefix("/") ? [site, site.appending(path: "public"), folder, folder.appending(path: "public")] : [site]
        return roots.map { $0.appending(path: String(path)).standardizedFileURL }
            .first { $0.path.hasPrefix(folder.path + "/") && FileManager.default.fileExists(atPath: $0.path) }
    }

    private static func isRepository(_ folder: URL) -> Bool {
        FileManager.default.fileExists(atPath: folder.appending(path: ".git").path)
    }

    // MARK: - Picture

    /// Smaller pictures look blurred in the sidebar.
    private static let smallest = 32
    private static let largestFile = 4_000_000
    private static let side = 192

    /// Nil for a file that cannot be read, is too small, or is wide like a name written out.
    init?(_ file: URL) {
        guard let size = try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize, size < Self.largestFile,
              let picture = NSImage(contentsOf: file), picture.size.width > 0, picture.size.height > 0,
              file.pathExtension.lowercased() == "svg"
              || picture.representations.contains(where: { $0.pixelsWide >= Self.smallest }),
              let drawn = Self.draw(picture), let shape = Shape(of: drawn),
              max(shape.frame.width, shape.frame.height) <= 1.6 * min(shape.frame.width, shape.frame.height),
              let image = drawn.makeImage()?.cropping(to: shape.frame)
        else { return nil }
        self.image = image
        backing = shape.filled > 0.75 ? .none : shape.brightness < 0.6 ? .light : .dark
    }

    private static func draw(_ picture: NSImage) -> CGContext? {
        guard let context = CGContext(
            data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        let scale = CGFloat(side) / max(picture.size.width, picture.size.height)
        let size = CGSize(width: picture.size.width * scale, height: picture.size.height * scale)
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        NSGraphicsContext.current?.imageInterpolation = .high
        picture.draw(in: CGRect(
            x: (CGFloat(side) - size.width) / 2, y: (CGFloat(side) - size.height) / 2,
            width: size.width, height: size.height
        ))
        return context
    }

    /// What is drawn in a picture, without the empty edge around it.
    private struct Shape {
        var frame = CGRect.null
        /// The share of the frame that is drawn on.
        var filled = 0.0
        /// From 0 for black to 1 for white.
        var brightness = 0.0

        init?(of context: CGContext) {
            guard let data = context.data else { return nil }
            let (width, height, row) = (context.width, context.height, context.bytesPerRow)
            let pixels = UnsafeRawBufferPointer(start: data, count: row * height)
            var (left, right, top, bottom) = (width, -1, height, -1)
            var count = 0, light = 0.0
            for y in 0 ..< height {
                for x in 0 ..< width {
                    let index = y * row + x * 4
                    let alpha = Double(pixels[index + 3])
                    guard alpha >= 128 else { continue }
                    (left, right, top, bottom) = (min(left, x), max(right, x), min(top, y), max(bottom, y))
                    count += 1
                    light += (0.2126 * Double(pixels[index]) + 0.7152 * Double(pixels[index + 1])
                        + 0.0722 * Double(pixels[index + 2])) / alpha
                }
            }
            guard count > 0 else { return nil }
            frame = CGRect(x: left, y: top, width: right - left + 1, height: bottom - top + 1)
            filled = Double(count) / Double(frame.width * frame.height)
            brightness = light / Double(count)
        }
    }
}
