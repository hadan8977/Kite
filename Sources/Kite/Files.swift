import AppKit
import PDFKit
import UniformTypeIdentifiers

// Text goes in and out as text. A screen is for what only a screen can show. Nothing here deletes or overwrites for good.
// The first look into a folder may wait for the user to answer macOS, so none of this runs on the main thread.
actor Files {
    static let desk = Files()
    // Files read to the end, how they were written, and when. Only these may be rewritten, and only while they stay the same.
    private var whole = [String: (code: String.Encoding, date: Date?)]()
    private let files = FileManager.default
    private func date(_ url: URL) -> Date? { try? files.attributesOfItem(atPath: url.path)[.modificationDate] as? Date }
    // Stays inside the user's own folders, and out of the hidden ones.
    private func place(_ path: String, exact: Bool = false) -> URL? {
        // Shell habits: quotes and backslashes around a name are not part of it.
        var path = path.filter { !"\\\"".contains($0) }
        // Finder shows the home folders under other names than they have on disk.
        for (shown, real) in ["桌面": "Desktop", "文稿": "Documents", "下载": "Downloads", "图片": "Pictures"] where path == "~/" + shown || path.hasPrefix("~/\(shown)/") {
            path = "~/" + real + path.dropFirst(shown.count + 2)
        }
        var url = URL(fileURLWithPath: (path as NSString).expandingTildeInPath), home = NSHomeDirectory()
        // A name copied off the screen may have lost a space.
        if !exact, !files.fileExists(atPath: url.path) {
            let folder = url.deletingLastPathComponent()
            let bare = { (name: String) in name.precomposedStringWithCanonicalMapping.lowercased().filter { !$0.isWhitespace } }
            if let name = try? files.contentsOfDirectory(atPath: folder.path).first(where: { bare($0) == bare(url.lastPathComponent) }) { url = folder.appending(path: name) }
        }
        // The folders are followed to where they are. The item itself is what was named.
        url = url.deletingLastPathComponent().resolvingSymlinksInPath().appending(path: url.lastPathComponent); home = URL(fileURLWithPath: home).resolvingSymlinksInPath().path
        return (url.path == home || url.path.hasPrefix(home + "/")) && !url.pathComponents.contains { $0.hasPrefix(".") || $0 == "Library" } ? url : nil
    }

    func read(_ path: String) -> String {
        guard let named = place(path), let url = place(named.resolvingSymlinksInPath().path) else { return Self.outside }
        whole[url.path] = nil
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .fileSizeKey, .contentModificationDateKey]
        guard let info = try? url.resourceValues(forKeys: keys) else { return "No such file" }
        if info.isDirectory == true, url.pathExtension != "rtfd" {
            guard let items = try? files.contentsOfDirectory(at: url, includingPropertiesForKeys: Array(keys), options: .skipsHiddenFiles) else { return "This folder cannot be opened" }
            let names = items.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }.prefix(200).map { item in
                let facts = try? item.resourceValues(forKeys: keys)
                let date = facts?.contentModificationDate?.formatted(.dateTime.year().month().day().hour().minute()) ?? ""
                return item.lastPathComponent + (facts?.isDirectory == true ? "/" : "  \(facts?.fileSize ?? 0) bytes  \(date)")
            }
            return names.isEmpty ? "Empty folder" : names.joined(separator: "\n") + (items.count > 200 ? "\n\(items.count - 200) more" : "")
        }
        guard (info.fileSize ?? 0) < 20_000_000 else { return "Too large, open it instead" }
        let chinese = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)))
        let (text, plain): (String?, String.Encoding?) = switch url.pathExtension.lowercased() {
        case "pdf": (PDFDocument(url: url)?.string, nil)
        case "rtf", "rtfd", "doc", "docx", "odt": (try? NSAttributedString(url: url, options: [:], documentAttributes: nil).string, nil)
        default:
            if let data = try? Data(contentsOf: url), !data.prefix(4000).contains(0) {
                if let text = String(data: data, encoding: .utf8) { (text, .utf8) }
                else { (String(data: data, encoding: chinese), chinese) }
            } else { (nil, nil) }
        }
        if info.fileSize == 0 { whole[url.path] = (.utf8, info.contentModificationDate); return "Empty file" }
        guard let text, !text.isEmpty else { return "No text in it, open it instead" }
        if text.count <= 60000, let plain { whole[url.path] = (plain, info.contentModificationDate) }
        let name = url.lastPathComponent == (path as NSString).lastPathComponent ? "" : "(the file is really called \(url.lastPathComponent))\n"
        return name + (text.count > 60000 ? text.prefix(60000) + "\n(the first 60000 of \(text.count) characters)" : text)
    }

    // A picture goes to the model as it is, a screen's width at most.
    func picture(_ path: String) -> Data? {
        guard let named = place(path), let url = place(named.resolvingSymlinksInPath().path), let type = UTType(filenameExtension: url.pathExtension) else { return nil }
        // A scan has pages and no words.
        if type == .pdf, let page = PDFDocument(url: url), page.string?.contains(where: { !$0.isWhitespace }) != true, let first = page.page(at: 0) {
            return first.thumbnail(of: CGSize(width: 1280, height: 1280), for: .mediaBox).tiffRepresentation.flatMap(NSBitmapImageRep.init)?.representation(using: .jpeg, properties: [.compressionFactor: 0.75])
        }
        guard type.conforms(to: .image),
              let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                                                          kCGImageSourceThumbnailMaxPixelSize: 1280] as CFDictionary) else { return nil }
        return NSBitmapImageRep(cgImage: image).representation(using: .jpeg, properties: [.compressionFactor: 0.75])
    }

    // Writes a text file. One that exists must have been read whole, and its old version goes to the Trash.
    func save(_ text: String) -> String? {
        // A path with spaces ends at its extension.
        let kinds: Set = ["txt", "md", "csv", "tsv", "html", "css", "js", "json", "xml", "yaml", "svg", "py"]
        let cut = text.matches(of: #/\.(\w+)(?=\s|$)/#).first { kinds.contains(String($0.1)) }?.range.upperBound ?? text.firstIndex(where: \.isWhitespace) ?? text.endIndex
        let path = String(text[..<cut]), body = String(text[cut...].dropFirst())
        guard let url = place(kinds.contains((path as NSString).pathExtension) ? path : path + ".txt", exact: true) else { return Self.outside }
        do {
            if files.fileExists(atPath: url.path) {
                guard let known = whole[url.path], known.date == date(url), url.resolvingSymlinksInPath() == url else { return "Not saved: this file exists. > read all of it first. If it is too long for that, save under a new name" }
                let data = body.data(using: known.code) ?? Data(body.utf8)
                var old: NSURL?
                try files.trashItem(at: url, resultingItemURL: &old)
                do { try data.write(to: url, options: .withoutOverwriting) } catch { if let old { try files.moveItem(at: old as URL, to: url) }; throw error }
            } else { try Data(body.utf8).write(to: url, options: .withoutOverwriting) }
            whole[url.path] = (whole[url.path]?.code ?? .utf8, date(url))
        } catch { return "Not saved. Does the folder exist?" }
        return nil
    }

    // What this request has moved. A model that has to recall ten names gets one wrong; this list does not.
    private var moves = [(from: URL, to: URL, made: URL?)](), fresh = false
    // The next move belongs to a new request. Until then the last one can still be taken back.
    func renew() { fresh = true }
    private func back() -> String? {
        guard !moves.isEmpty else { return "Nothing of yours to put back" }
        var stuck = [String]()
        for (from, to, made) in moves.reversed() {
            do { try files.moveItem(at: to, to: from); whole[from.path] = whole.removeValue(forKey: to.path) } catch { stuck.append(to.path) }
            if let made, (try? files.contentsOfDirectory(atPath: made.path))?.isEmpty == true { try? files.removeItem(at: made) }
        }
        moves = []
        return stuck.isEmpty ? nil : "Not put back: " + stuck.joined(separator: ", ")
    }
    private func log(_ from: URL, _ to: URL, _ made: URL? = nil) {
        if fresh { moves = []; fresh = false }
        moves.append((from, to, made))
    }
    // A name may hold spaces, but only a path starts with a slash.
    private func split(_ text: String) -> [String] { text.split(separator: #/\s+(?:->|→)?\s*(?=["']?~?\/)/#).map(String.init) }
    // The files a line names, as they are on disk. None when one of them is missing.
    func named(_ text: String) -> [URL] {
        let paths = split(text).filter { $0.contains("/") }, found = paths.compactMap { place($0) }.filter { files.fileExists(atPath: $0.path) }
        return found.count == paths.count ? found.map { URL(filePath: $0.path, directoryHint: .checkFileSystem) } : []
    }
    func trash(_ text: String) -> String? {
        let all = named(text)
        guard !all.isEmpty else { return "Not all of these are there, nothing was deleted" }
        for url in all {
            var to: NSURL?
            do { try files.trashItem(at: url, resultingItemURL: &to) } catch { return "Not deleted: " + url.lastPathComponent }
            if let to { log(url, to as URL) }
        }
        return nil
    }
    // Moves or renames one item, making the folders on the way. It never lands on another.
    func move(_ text: String) -> String? {
        if text == "back" { return back() }
        let ends = split(text)
        guard ends.count == 2, let from = place(ends[0]), var to = place(ends[1], exact: true) else { return ends.count == 2 ? Self.outside : "Write it as: old path new path" }
        var folder: ObjCBool = false
        guard files.fileExists(atPath: from.path) else { return "No such file" }
        if ends[1].hasSuffix("/") || files.fileExists(atPath: to.path, isDirectory: &folder) && folder.boolValue && to != from {
            // Looked at again: the folder may be a link to somewhere else.
            guard let inside = place(to.appending(path: from.lastPathComponent).path, exact: true) else { return Self.outside }
            to = inside
        }
        guard !files.fileExists(atPath: to.path) || to.path.lowercased() == from.path.lowercased() else { return "That name is taken there, nothing was moved" }
        do {
            let folder = to.deletingLastPathComponent(), made = files.fileExists(atPath: folder.path) ? nil : folder
            try files.createDirectory(at: folder, withIntermediateDirectories: true)
            try files.moveItem(at: from, to: to)
            log(from, to, made)
            whole[to.path] = whole.removeValue(forKey: from.path)
        } catch { return "Not moved" }
        return nil
    }
    private static let outside = "Only inside the user's own folders, with the full path"
}
