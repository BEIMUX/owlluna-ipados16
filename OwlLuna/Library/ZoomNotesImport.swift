import Foundation
import Compression

/// Bringing a ZoomNotes export in. ZoomNotes shares a document as PDF, as its own ZND, or (one page
/// at a time) as SVG, and archives several documents as a zip of PDFs or ZNDs (manual, Sharing /
/// Archive); it has no HTML export, so the HTML reader here takes a web-page export package — an
/// .html file, alone or in a zip with its media — from wherever it came, OwlLuna's own HTML export
/// included. A ZND is ZoomNotes' private format with no public specification, so it is recovered by
/// container sniffing rather than parsed to a spec — see `OwlZNDImport`, which also carries the SVG
/// reader and the PDF link supplement. A zip holding a PDF and loose media merges the two: the media
/// is attached back onto the PDF's pages instead of being left behind.
enum ZoomNotesImportError: LocalizedError {
    /// A `.znd` whose container yielded nothing recoverable; the associated value names the container.
    case zndUnrecoverable(String)
    case unsupportedFile(String)
    case emptyPackage
    case unreadableZip
    case encryptedZip
    case zipTooLarge
    case unsupportedZipMethod(UInt16)

    var errorDescription: String? {
        switch self {
        case .zndUnrecoverable(let container):
            String(localized: "This ZoomNotes ZND file couldn't be recovered: its container (\(container)) is ZoomNotes' private format, with no public specification, and nothing readable — no links, pictures, video, recordings or text — could be lifted out of it. Please keep this exact file and share it with the developer as a sample, so the importer can be adapted to its real structure.")
        case .unsupportedFile(let name):
            String(localized: "“\(name)” isn't a file OwlLuna can import here. ZoomNotes exports that come in are ZND, PDF, SVG and zip archives.")
        case .emptyPackage:
            String(localized: "Nothing importable was found in this file — no PDF, HTML page, picture, video or recording.")
        case .unreadableZip:
            String(localized: "This zip file couldn't be read. It may be damaged; export it again and retry.")
        case .encryptedZip:
            String(localized: "This zip file is password protected. Unzip it first, then import what's inside.")
        case .zipTooLarge:
            String(localized: "This zip file is too large to import safely. Split it into smaller exports and retry.")
        case .unsupportedZipMethod:
            String(localized: "This zip file uses a compression OwlLuna can't read. Re-zip it with the Files app and retry.")
        }
    }
}

/// A minimal zip reader: stored and deflated entries, zip64 sizes, nothing written outside the folder
/// it is given. The app's own archives are Apple Archives, not zips, so nothing here is shared with them.
enum ZipArchive {
    private static let mostEntries = 5_000
    private static let mostBytes: UInt64 = 4_000_000_000
    private static let mostEntryBytes: UInt64 = 2_000_000_000

    struct Entry {
        var name: String
        var method: UInt16
        var compressed: UInt64
        var uncompressed: UInt64
        var localOffset: UInt64
        var encrypted: Bool
    }

    /// Unpacks `zip` into `directory` (made if needed) and returns the files, relative paths in entry order.
    /// Folders, `__MACOSX` and dot-files are left out; a name that would escape the folder is refused.
    static func extract(_ zip: URL, to directory: URL, office: Bool = false, progress: (@Sendable (Double) -> Void)? = nil) throws -> [String] {
        let handle = try FileHandle(forReadingFrom: zip)
        defer { try? handle.close() }
        let entries = try centralDirectory(handle)
        guard entries.count <= mostEntries else { throw ZoomNotesImportError.zipTooLarge }
        var total: UInt64 = 0
        for entry in entries {
            if office && (entry.uncompressed > 32_000_000 || entry.compressed > 64_000_000 ||
                          total + min(entry.uncompressed, 32_000_000) > 128_000_000) {
                throw ZoomNotesImportError.zipTooLarge
            }
            guard entry.uncompressed <= mostEntryBytes, entry.compressed <= mostBytes else { throw ZoomNotesImportError.zipTooLarge }
            total += entry.uncompressed
            guard total <= mostBytes else { throw ZoomNotesImportError.zipTooLarge }
            if entry.encrypted { throw ZoomNotesImportError.encryptedZip }
            guard entry.method == 0 || entry.method == 8 else { throw ZoomNotesImportError.unsupportedZipMethod(entry.method) }
        }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var files: [String] = []
        for (index, entry) in entries.enumerated() {
            try Task.checkCancellation()
            progress?(Double(index) / Double(max(entries.count, 1)))
            guard let relative = safePath(entry.name) else { continue }
            let destination = directory.appending(path: relative)
            try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
            if office && entry.uncompressed == 0 { continue }
            let data = try read(entry, from: handle)
            try data.write(to: destination, options: .atomic)
            files.append(relative)
        }
        progress?(1)
        return files
    }

    /// The path an entry may be written at, or nil for a folder, a hidden file, or a name that climbs out.
    static func safePath(_ name: String) -> String? {
        let cleaned = name.replacingOccurrences(of: "\\", with: "/")
        guard !cleaned.hasSuffix("/") else { return nil }
        var parts: [String] = []
        for part in cleaned.split(separator: "/", omittingEmptySubsequences: true) {
            if part == "." { continue }
            guard part != "..", !part.hasPrefix(".") else { return nil }
            parts.append(String(part))
        }
        guard !parts.isEmpty, parts.first != "__MACOSX" else { return nil }
        return parts.joined(separator: "/")
    }

    private static func read(_ entry: Entry, from handle: FileHandle) throws -> Data {
        // The local header repeats the name and may carry a different extra field than the central one.
        try handle.seek(toOffset: entry.localOffset)
        let header = try read(handle, 30)
        guard header.count == 30, u32(header, 0) == 0x0403_4b50 else { throw ZoomNotesImportError.unreadableZip }
        let nameLength = Int(u16(header, 26)), extraLength = Int(u16(header, 28))
        try handle.seek(toOffset: entry.localOffset + 30 + UInt64(nameLength + extraLength))
        let packed = try read(handle, Int(entry.compressed))
        guard packed.count == Int(entry.compressed) else { throw ZoomNotesImportError.unreadableZip }
        if entry.method == 0 {
            guard UInt64(packed.count) == entry.uncompressed else { throw ZoomNotesImportError.unreadableZip }
            return packed
        }
        guard entry.uncompressed > 0, !packed.isEmpty else { throw ZoomNotesImportError.unreadableZip }
        var out = Data(count: Int(entry.uncompressed))
        let written = out.withUnsafeMutableBytes { destination in
            packed.withUnsafeBytes { source in
                compression_decode_buffer(destination.bindMemory(to: UInt8.self).baseAddress!, Int(entry.uncompressed),
                                          source.bindMemory(to: UInt8.self).baseAddress!, packed.count,
                                          nil, COMPRESSION_ZLIB)
            }
        }
        guard written == Int(entry.uncompressed) else { throw ZoomNotesImportError.unreadableZip }
        return out
    }

    private static func centralDirectory(_ handle: FileHandle) throws -> [Entry] {
        let size = try handle.seekToEnd()
        guard size >= 22 else { throw ZoomNotesImportError.unreadableZip }
        let tailLength = min(size, 65_557)
        try handle.seek(toOffset: size - tailLength)
        let tail = try read(handle, Int(tailLength))
        // The end record is the last signature whose comment length lands exactly on the end of file.
        var end: Int?
        if tail.count >= 22 {
            for at in stride(from: tail.count - 22, through: 0, by: -1) where u32(tail, at) == 0x0605_4b50 {
                if at + 22 + Int(u16(tail, at + 20)) == tail.count { end = at; break }
            }
        }
        guard let end else { throw ZoomNotesImportError.unreadableZip }
        var count = UInt64(u16(tail, end + 10))
        var directorySize = UInt64(u32(tail, end + 12))
        var directoryOffset = UInt64(u32(tail, end + 16))
        if count == 0xffff || directorySize == 0xffff_ffff || directoryOffset == 0xffff_ffff {
            // Zip64: a locator sits just before the end record, pointing at the real one.
            let locator = end - 20
            guard locator >= 0, u32(tail, locator) == 0x0706_4b50 else { throw ZoomNotesImportError.unreadableZip }
            try handle.seek(toOffset: u64(tail, locator + 8))
            let record = try read(handle, 56)
            guard record.count == 56, u32(record, 0) == 0x0606_4b50 else { throw ZoomNotesImportError.unreadableZip }
            count = u64(record, 32)
            directorySize = u64(record, 40)
            directoryOffset = u64(record, 48)
        }
        guard count <= UInt64(mostEntries), directoryOffset + directorySize <= size else { throw ZoomNotesImportError.zipTooLarge }
        try handle.seek(toOffset: directoryOffset)
        let directory = try read(handle, Int(directorySize))
        guard directory.count == Int(directorySize) else { throw ZoomNotesImportError.unreadableZip }
        var entries: [Entry] = []
        var at = 0
        while at + 46 <= directory.count {
            guard u32(directory, at) == 0x0201_4b50 else { throw ZoomNotesImportError.unreadableZip }
            let flags = u16(directory, at + 8)
            let nameLength = Int(u16(directory, at + 28))
            let extraLength = Int(u16(directory, at + 30))
            let commentLength = Int(u16(directory, at + 32))
            guard at + 46 + nameLength + extraLength + commentLength <= directory.count else { throw ZoomNotesImportError.unreadableZip }
            let nameBytes = directory.subdata(in: (at + 46)..<(at + 46 + nameLength))
            // Bit 11 says the name is UTF-8; without it the spec says CP437, which for the names a
            // ZoomNotes archive carries is read as UTF-8 or Latin-1, whichever fits.
            let name = String(data: nameBytes, encoding: .utf8) ?? String(data: nameBytes, encoding: .isoLatin1) ?? ""
            var compressed = UInt64(u32(directory, at + 20))
            var uncompressed = UInt64(u32(directory, at + 24))
            var offset = UInt64(u32(directory, at + 42))
            if compressed == 0xffff_ffff || uncompressed == 0xffff_ffff || offset == 0xffff_ffff {
                let extra = directory.subdata(in: (at + 46 + nameLength)..<(at + 46 + nameLength + extraLength))
                var field = 0
                while field + 4 <= extra.count {
                    let tag = u16(extra, field), length = Int(u16(extra, field + 2))
                    if tag == 0x0001 {
                        var value = field + 4
                        if uncompressed == 0xffff_ffff, value + 8 <= extra.count { uncompressed = u64(extra, value); value += 8 }
                        if compressed == 0xffff_ffff, value + 8 <= extra.count { compressed = u64(extra, value); value += 8 }
                        if offset == 0xffff_ffff, value + 8 <= extra.count { offset = u64(extra, value) }
                    }
                    field += 4 + length
                }
            }
            entries.append(Entry(name: name, method: u16(directory, at + 10), compressed: compressed,
                                 uncompressed: uncompressed, localOffset: offset, encrypted: flags & 1 != 0))
            at += 46 + nameLength + extraLength + commentLength
        }
        guard UInt64(entries.count) == count else { throw ZoomNotesImportError.unreadableZip }
        return entries
    }

    private static func read(_ handle: FileHandle, _ count: Int) throws -> Data {
        var data = Data()
        while data.count < count, let chunk = try handle.read(upToCount: count - data.count), !chunk.isEmpty {
            data.append(chunk)
        }
        return data
    }

    private static func u16(_ data: Data, _ at: Int) -> UInt16 {
        UInt16(data[at]) | UInt16(data[at + 1]) << 8
    }

    private static func u32(_ data: Data, _ at: Int) -> UInt32 {
        UInt32(u16(data, at)) | UInt32(u16(data, at + 2)) << 16
    }

    private static func u64(_ data: Data, _ at: Int) -> UInt64 {
        UInt64(u32(data, at)) | UInt64(u32(data, at + 4)) << 32
    }
}

/// What an HTML export package holds, read without running any of it: pages of blocks in reading order.
/// A `<section class="page">` is a page of its own (OwlLuna's HTML export writes one per notebook page,
/// its picture with the links laid over it by percentage); anything else is one flow the builder paginates.
struct HTMLImport: Sendable {
    struct PercentRect: Equatable, Sendable {
        var x, y, width, height: Double
    }

    enum Block: Equatable, Sendable {
        case text(String, heading: Int?)
        case image(source: String, alt: String)
        case video(sources: [String], poster: String?, title: String)
        case audio(sources: [String], title: String)
        /// A link. `rect` is where it lies over the page picture, in percent, when the export says so.
        case link(href: String, label: String, rect: PercentRect?)
        /// OwlLuna's own export: a button that plays media embedded in a `<template>` under this id.
        case embedded(id: String, seconds: Double, label: String, rect: PercentRect?)
        /// A video in a frame (YouTube/Bilibili embed), or a direct media link carrying its start time.
        case embed(source: String, seconds: Double, label: String, rect: PercentRect?)
    }

    struct Sheet: Equatable, Sendable { var width: Double; var ratio: Double }
    struct Embedded: Sendable { var mime: String; var base64: String }

    struct Page: Sendable {
        var anchor: String?
        /// The sheet's width in pixels and width/height ratio, when the export states them.
        var sheet: Sheet?
        var blocks: [Block] = []
        /// Whether this page came from a `<section class="page">`, rather than the flow.
        var sectioned = false
        /// Whether the first picture is the page itself, with positioned links laid over it — true
        /// only for an HTML export's sectioned pages. A recovered `.znd` page is sectioned (it
        /// starts a notebook page of its own) but its pictures are items on the page, not the page.
        var overlay = false
    }

    var title: String?
    var pages: [Page] = []
    /// Embedded media by template id: its MIME type and base64, chunk tags already stripped.
    var embedded: [String: Embedded] = [:]
    /// Element ids, by the ordinal of the block they stand before, counted over every page in order.
    var anchors: [String: Int] = [:]
}

enum HTMLImportReader {
    private static let blockTags: Set<String> = ["p", "div", "li", "ul", "ol", "tr", "table", "blockquote", "pre", "section", "article", "figure", "figcaption", "h1", "h2", "h3", "h4", "h5", "h6", "hr", "header", "footer", "main", "aside", "details", "summary"]

    static func read(_ data: Data) -> HTMLImport {
        let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) ?? ""
        var parser = Parser(text: text)
        return parser.run()
    }

    private struct Tag {
        var name: String
        var attributes: [String: String]
        var closing: Bool
    }

    private struct Parser {
        let bytes: [UInt8]
        var at = 0
        var result = HTMLImport()
        /// Blocks outside any section go to a flow page made on first use, after the sections before it.
        var flowIndex: Int?
        var sectionIndex: Int?
        var blockOrdinal = 0
        var pendingText = ""
        var heading: Int?
        var skipping: String?
        var inTitle = false
        var inNav = 0
        struct LinkState { var href: String; var rect: HTMLImport.PercentRect?; var text = ""; var image = false }
        struct MediaState { var video: Bool; var sources: [String]; var poster: String?; var title: String }
        struct TemplateState { var id: String; var mime: String; var base64 = "" }
        var link: LinkState?
        var media: MediaState?
        var template: TemplateState?

        init(text: String) { bytes = Array(text.utf8) }

        mutating func run() -> HTMLImport {
            while at < bytes.count {
                if bytes[at] == UInt8(ascii: "<"), let tag = readTag() {
                    handle(tag)
                } else {
                    readText()
                }
            }
            flushText()
            if result.pages.isEmpty { result.pages = [HTMLImport.Page()] }
            return result
        }

        // MARK: Tokens

        /// A tag at `at`, or nil when the `<` is just text. Comments and declarations are eaten whole.
        private mutating func readTag() -> Tag? {
            var i = at + 1
            guard i < bytes.count else { return nil }
            if bytes[i] == UInt8(ascii: "!") || bytes[i] == UInt8(ascii: "?") {
                // Comment, doctype or processing instruction: skip to its end.
                if i + 2 < bytes.count, bytes[i + 1] == UInt8(ascii: "-"), bytes[i + 2] == UInt8(ascii: "-") {
                    i += 3
                    while i + 2 < bytes.count, !(bytes[i] == UInt8(ascii: "-") && bytes[i + 1] == UInt8(ascii: "-") && bytes[i + 2] == UInt8(ascii: ">")) { i += 1 }
                    at = min(i + 3, bytes.count)
                } else {
                    while i < bytes.count, bytes[i] != UInt8(ascii: ">") { i += 1 }
                    at = min(i + 1, bytes.count)
                }
                return Tag(name: "", attributes: [:], closing: false)
            }
            var closing = false
            if bytes[i] == UInt8(ascii: "/") { closing = true; i += 1 }
            let nameStart = i
            while i < bytes.count, isName(bytes[i]) { i += 1 }
            guard i > nameStart else { return nil }
            let name = lower(bytes[nameStart..<i])
            var attributes: [String: String] = [:]
            while i < bytes.count {
                while i < bytes.count, isSpace(bytes[i]) { i += 1 }
                guard i < bytes.count, bytes[i] != UInt8(ascii: ">") else { break }
                if bytes[i] == UInt8(ascii: "/") { i += 1; continue }
                let keyStart = i
                while i < bytes.count, !isSpace(bytes[i]), bytes[i] != UInt8(ascii: "="), bytes[i] != UInt8(ascii: ">"), bytes[i] != UInt8(ascii: "/") { i += 1 }
                let key = lower(bytes[keyStart..<i])
                while i < bytes.count, isSpace(bytes[i]) { i += 1 }
                var value = ""
                if i < bytes.count, bytes[i] == UInt8(ascii: "=") {
                    i += 1
                    while i < bytes.count, isSpace(bytes[i]) { i += 1 }
                    if i < bytes.count, bytes[i] == UInt8(ascii: "\"") || bytes[i] == UInt8(ascii: "'") {
                        let quote = bytes[i]
                        i += 1
                        let valueStart = i
                        while i < bytes.count, bytes[i] != quote { i += 1 }
                        value = string(bytes[valueStart..<i])
                        if i < bytes.count { i += 1 }
                    } else {
                        let valueStart = i
                        while i < bytes.count, !isSpace(bytes[i]), bytes[i] != UInt8(ascii: ">") { i += 1 }
                        value = string(bytes[valueStart..<i])
                    }
                }
                if !key.isEmpty { attributes[key] = decode(value) }
            }
            at = min(i + 1, bytes.count)
            return Tag(name: name, attributes: attributes, closing: closing)
        }

        private mutating func readText() {
            let start = at
            while at < bytes.count, bytes[at] != UInt8(ascii: "<") { at += 1 }
            if at == start { at += 1 } // a lone "<"
            let chunk = decode(string(bytes[start..<at]))
            if template != nil {
                template?.base64 += chunk.filter { !$0.isWhitespace }
            } else if skipping == nil, inNav == 0 {
                if inTitle {
                    result.title = (result.title ?? "") + chunk
                } else if link != nil {
                    link?.text += chunk
                } else {
                    pendingText += chunk
                }
            }
        }

        // MARK: Meaning

        private mutating func handle(_ tag: Tag) {
            guard !tag.name.isEmpty else { return }
            if let skipping {
                if tag.closing, tag.name == skipping { self.skipping = nil }
                return
            }
            if template != nil {
                if tag.closing, tag.name == "template", let done = template {
                    result.embedded[done.id] = HTMLImport.Embedded(mime: done.mime, base64: done.base64)
                    template = nil
                }
                return
            }
            if inNav > 0, tag.name != "nav" { return }
            switch tag.name {
            case "script", "style", "noscript", "svg", "canvas", "form", "select", "textarea":
                if !tag.closing { skipping = tag.name }
            case "title":
                inTitle = !tag.closing
            case "nav":
                inNav = max(0, inNav + (tag.closing ? -1 : 1))
            case "template":
                if !tag.closing, let id = tag.attributes["id"] {
                    template = TemplateState(id: id, mime: tag.attributes["data-mime"] ?? "")
                } else if !tag.closing {
                    skipping = "template"
                }
            case "section":
                flushText()
                if tag.closing {
                    sectionIndex = nil
                } else if (tag.attributes["class"] ?? "").split(separator: " ").contains("page") {
                    result.pages.append(HTMLImport.Page(anchor: tag.attributes["id"], sectioned: true, overlay: true))
                    sectionIndex = result.pages.count - 1
                    flowIndex = nil
                    if let id = tag.attributes["id"] { anchor(id) }
                } else {
                    sectionIndex = nil
                }
            case "a":
                if tag.closing { closeLink() } else { openLink(tag) }
            case "button":
                if !tag.closing, let id = tag.attributes["data-local"] {
                    flushText()
                    add(.embedded(id: id, seconds: Double(tag.attributes["data-seconds"] ?? "") ?? 0,
                                  label: tag.attributes["data-title"] ?? tag.attributes["aria-label"] ?? "",
                                  rect: rect(in: tag.attributes["style"])))
                    skipping = "button"
                }
            case "img":
                if !tag.closing, let source = tag.attributes["src"], !source.isEmpty {
                    flushText()
                    add(.image(source: source, alt: tag.attributes["alt"] ?? ""))
                    if link != nil { link?.image = true }
                }
            case "video", "audio":
                if tag.closing {
                    closeMedia()
                } else {
                    flushText()
                    media = MediaState(video: tag.name == "video",
                                       sources: tag.attributes["src"].map { [$0] } ?? [],
                                       poster: tag.attributes["poster"],
                                       title: tag.attributes["title"] ?? tag.attributes["aria-label"] ?? "")
                }
            case "source", "track":
                if !tag.closing, media != nil, let source = tag.attributes["src"] { media?.sources.append(source) }
            case "iframe":
                if !tag.closing, let source = tag.attributes["src"], !source.isEmpty {
                    flushText()
                    add(.embed(source: source, seconds: 0, label: tag.attributes["title"] ?? "", rect: nil))
                }
            case "br":
                pendingText += "\n"
            default:
                if let level = headingLevel(tag.name) {
                    flushText()
                    heading = tag.closing ? nil : level
                } else if blockTags.contains(tag.name) {
                    flushText()
                }
            }
            if !tag.closing, tag.name != "section", let id = tag.attributes["id"], !id.isEmpty {
                anchor(id)
            }
            if tag.name == "div", !tag.closing, let index = sectionIndex,
               (tag.attributes["class"] ?? "").split(separator: " ").contains("sheet"),
               let sheet = sheet(in: tag.attributes["style"]) {
                result.pages[index].sheet = sheet
            }
        }

        private mutating func openLink(_ tag: Tag) {
            flushText()
            let href = tag.attributes["href"] ?? ""
            if let frame = tag.attributes["data-frame"] ?? tag.attributes["data-direct"] {
                add(.embed(source: frame, seconds: Double(tag.attributes["data-seconds"] ?? "") ?? 0,
                           label: tag.attributes["data-title"] ?? tag.attributes["aria-label"] ?? "",
                           rect: rect(in: tag.attributes["style"])))
                skipping = "a"
                return
            }
            link = LinkState(href: href, rect: rect(in: tag.attributes["style"]))
            if let label = tag.attributes["aria-label"], !label.isEmpty { link?.text = label }
        }

        private mutating func closeLink() {
            guard let done = link else { return }
            link = nil
            let label = tidy(done.text)
            guard !done.href.isEmpty, done.href != "#" else {
                if !label.isEmpty, !done.image { add(.text(label, heading: nil)) }
                return
            }
            add(.link(href: done.href, label: label, rect: done.rect))
        }

        private mutating func closeMedia() {
            guard let done = media else { return }
            media = nil
            guard !done.sources.isEmpty else { return }
            if done.video {
                add(.video(sources: done.sources, poster: done.poster, title: done.title))
            } else {
                add(.audio(sources: done.sources, title: done.title))
            }
        }

        private mutating func add(_ block: HTMLImport.Block) {
            if let index = sectionIndex {
                result.pages[index].blocks.append(block)
            } else {
                if flowIndex == nil {
                    result.pages.append(HTMLImport.Page())
                    flowIndex = result.pages.count - 1
                }
                result.pages[flowIndex!].blocks.append(block)
            }
            blockOrdinal += 1
        }

        private mutating func anchor(_ id: String) {
            if result.anchors[id] == nil { result.anchors[id] = blockOrdinal }
        }

        private mutating func flushText() {
            let text = tidy(pendingText)
            pendingText = ""
            guard !text.isEmpty else { return }
            add(.text(text, heading: heading))
        }

        // MARK: Small readings

        private func rect(in style: String?) -> HTMLImport.PercentRect? {
            guard let style else { return nil }
            func percent(_ key: String) -> Double? {
                guard let range = style.range(of: key + ":") else { return nil }
                let rest = style[range.upperBound...].trimmingCharacters(in: .whitespaces)
                guard rest.hasSuffix("%") || rest.contains("%") else { return nil }
                return Double(rest.prefix(while: { $0.isNumber || $0 == "." || $0 == "-" }))
            }
            guard let x = percent("left"), let y = percent("top"),
                  let width = percent("width"), let height = percent("height"),
                  width > 0, height > 0 else { return nil }
            return HTMLImport.PercentRect(x: x, y: y, width: width, height: height)
        }

        private func sheet(in style: String?) -> HTMLImport.Sheet? {
            guard let style, let widthRange = style.range(of: "width:"),
                  let ratioRange = style.range(of: "aspect-ratio:") else { return nil }
            let width = Double(style[widthRange.upperBound...].trimmingCharacters(in: .whitespaces)
                .prefix(while: { $0.isNumber || $0 == "." }))
            let ratio = Double(style[ratioRange.upperBound...].trimmingCharacters(in: .whitespaces)
                .prefix(while: { $0.isNumber || $0 == "." }))
            guard let width, let ratio, width > 0, ratio > 0 else { return nil }
            return HTMLImport.Sheet(width: width, ratio: ratio)
        }

        private func headingLevel(_ name: String) -> Int? {
            guard name.count == 2, name.hasPrefix("h"), let level = Int(name.dropFirst()), (1...6).contains(level) else { return nil }
            return level
        }

        private func tidy(_ text: String) -> String {
            text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        }

        private func decode(_ text: String) -> String {
            guard text.contains("&") else { return text }
            var out = ""
            var rest = Substring(text)
            while let amp = rest.firstIndex(of: "&") {
                out += rest[..<amp]
                let tail = rest[amp...]
                guard let semi = tail.firstIndex(of: ";"), tail.distance(from: tail.startIndex, to: semi) <= 10 else {
                    out += "&"
                    rest = tail.dropFirst()
                    continue
                }
                let entity = String(tail[tail.index(after: tail.startIndex)..<semi])
                switch entity {
                case "amp": out += "&"
                case "lt": out += "<"
                case "gt": out += ">"
                case "quot": out += "\""
                case "apos", "#39": out += "'"
                case "nbsp": out += " "
                default:
                    if entity.hasPrefix("#x") || entity.hasPrefix("#X"),
                       let value = UInt32(entity.dropFirst(2), radix: 16), let scalar = UnicodeScalar(value) {
                        out += String(scalar)
                    } else if entity.hasPrefix("#"), let value = UInt32(entity.dropFirst()), let scalar = UnicodeScalar(value) {
                        out += String(scalar)
                    } else {
                        out += "&" + entity + ";"
                    }
                }
                rest = tail[tail.index(after: semi)...]
            }
            out += rest
            return out
        }

        private func isName(_ byte: UInt8) -> Bool {
            (65...90).contains(byte) || (97...122).contains(byte) || (48...57).contains(byte) || byte == UInt8(ascii: "-")
        }

        private func isSpace(_ byte: UInt8) -> Bool {
            byte == 32 || byte == 9 || byte == 10 || byte == 13 || byte == 12
        }

        private func lower(_ slice: ArraySlice<UInt8>) -> String {
            String(decoding: slice.map { (65...90).contains($0) ? $0 + 32 : $0 }, as: UTF8.self)
        }

        private func string(_ slice: ArraySlice<UInt8>) -> String {
            String(decoding: slice, as: UTF8.self)
        }
    }
}
