import Foundation
import Compression

// Standalone checks for the ZoomNotes import reader (zip unpacking + HTML package parsing).
// Run on a Mac from the repo root:
//   swiftc -O OwlLuna/Library/ZoomNotesImport.swift Verification/ZoomNotesImportTests.swift -o /tmp/zn-tests && /tmp/zn-tests

@main
struct ZoomNotesImportTests {
    static func main() throws {
        try zipRoundTrip()
        try zipRefusesEscape()
        htmlSectionedPage()
        htmlFlowPage()
        print("ZoomNotesImportTests: all passed")
    }

    // MARK: Zip

    /// A zip written by hand: one stored entry, one deflated, one in a folder, plus the
    /// `__MACOSX` and dot-file entries a real archive carries.
    static func makeZip(entries: [(name: String, data: Data, deflate: Bool)]) -> Data {
        var zip = Data()
        var central = Data()
        func append16(_ value: UInt16, to data: inout Data) {
            data.append(UInt8(value & 0xff)); data.append(UInt8(value >> 8))
        }
        func append32(_ value: UInt32, to data: inout Data) {
            append16(UInt16(value & 0xffff), to: &data); append16(UInt16(value >> 16), to: &data)
        }
        for entry in entries {
            let name = Data(entry.name.utf8)
            var packed = entry.data
            if entry.deflate {
                var out = Data(count: entry.data.count + 64)
                let written = out.withUnsafeMutableBytes { destination in
                    entry.data.withUnsafeBytes { source in
                        compression_encode_buffer(destination.bindMemory(to: UInt8.self).baseAddress!, out.count,
                                                  source.bindMemory(to: UInt8.self).baseAddress!, entry.data.count,
                                                  nil, COMPRESSION_ZLIB)
                    }
                }
                precondition(written > 0)
                packed = out.prefix(written)
            }
            let offset = UInt32(zip.count)
            append32(0x0403_4b50, to: &zip)
            append16(20, to: &zip); append16(0x0800, to: &zip) // version, UTF-8 names
            append16(entry.deflate ? 8 : 0, to: &zip)
            append16(0, to: &zip); append16(0, to: &zip) // time, date
            append32(0, to: &zip) // crc, unread by the reader
            append32(UInt32(packed.count), to: &zip)
            append32(UInt32(entry.data.count), to: &zip)
            append16(UInt16(name.count), to: &zip); append16(0, to: &zip)
            zip.append(name); zip.append(packed)

            append32(0x0201_4b50, to: &central)
            append16(20, to: &central); append16(20, to: &central)
            append16(0x0800, to: &central)
            append16(entry.deflate ? 8 : 0, to: &central)
            append16(0, to: &central); append16(0, to: &central)
            append32(0, to: &central)
            append32(UInt32(packed.count), to: &central)
            append32(UInt32(entry.data.count), to: &central)
            append16(UInt16(name.count), to: &central)
            append16(0, to: &central); append16(0, to: &central); append16(0, to: &central)
            append16(0, to: &central); append32(0, to: &central)
            append32(offset, to: &central)
            central.append(name)
        }
        let directoryOffset = UInt32(zip.count)
        zip.append(central)
        append32(0x0605_4b50, to: &zip)
        append16(0, to: &zip); append16(0, to: &zip)
        append16(UInt16(entries.count), to: &zip); append16(UInt16(entries.count), to: &zip)
        append32(UInt32(central.count), to: &zip)
        append32(directoryOffset, to: &zip)
        append16(0, to: &zip)
        return zip
    }

    static func zipRoundTrip() throws {
        let page = Data(String(repeating: "<p>手帐</p>", count: 200).utf8)
        let zip = makeZip(entries: [
            ("手帐.pdf", Data("%PDF-fake".utf8), false),
            ("media/clip.mp4", Data(repeating: 7, count: 5_000), true),
            ("index.html", page, true),
            ("__MACOSX/._index.html", Data("junk".utf8), false),
            (".DS_Store", Data("junk".utf8), false),
        ])
        let root = FileManager.default.temporaryDirectory.appending(path: "zn-test-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let archive = root.appending(path: "export.zip")
        try zip.write(to: archive)
        let files = try ZipArchive.extract(archive, to: root.appending(path: "out"))
        precondition(files == ["手帐.pdf", "media/clip.mp4", "index.html"], "files: \(files)")
        let html = try Data(contentsOf: root.appending(path: "out/index.html"))
        precondition(html == page)
        let clip = try Data(contentsOf: root.appending(path: "out/media/clip.mp4"))
        precondition(clip == Data(repeating: 7, count: 5_000))
    }

    static func zipRefusesEscape() throws {
        precondition(ZipArchive.safePath("../evil.txt") == nil)
        precondition(ZipArchive.safePath("/etc/passwd") == "etc/passwd")
        precondition(ZipArchive.safePath("a/../../b") == nil)
        precondition(ZipArchive.safePath("media/./clip.mp4") == "media/clip.mp4")
        precondition(ZipArchive.safePath("folder/") == nil)
    }

    // MARK: HTML

    static func htmlSectionedPage() {
        // The shape OwlLuna's own HTML export writes: nav, a sectioned page with the picture and
        // percentage-positioned links over it, a media list, and embedded media in a template.
        let html = """
        <!DOCTYPE html><html><head><title>手帐 &amp; 笔记</title><style>.x{}</style></head><body>
        <nav><ul><li><a href="#page-1">第1页</a></li></ul></nav>
        <main>
        <section class="page" id="page-1"><h2>一月</h2>
        <div class="sheet" style="width:800px;aspect-ratio:0.7071">
        <img alt="一月" src="data:image/png;base64,iVBORw0KGgo=">
        <a class="spot" style="left:10%;top:20%;width:30%;height:5%" aria-label="二月" href="#page-2"></a>
        <a class="spot" style="left:10%;top:30%;width:30%;height:5%" aria-label="官网" href="https://example.com" target="_blank"></a>
        <button type="button" class="spot" style="left:10%;top:40%;width:20%;height:5%" data-local="audio-1" data-seconds="0" data-title="录音一"></button>
        </div></section>
        <section class="page" id="page-2"><h2>二月</h2>
        <div class="sheet" style="width:800px;aspect-ratio:0.7071"><img src="page2.png"></div></section>
        </main>
        <template id="audio-1" data-mime="audio/mp4"><b>AAAA</b><b>BBBB</b></template>
        <script>var x = "<p>not content</p>";</script>
        </body></html>
        """
        let read = HTMLImportReader.read(Data(html.utf8))
        precondition(read.title == "手帐 & 笔记", "title: \(String(describing: read.title))")
        precondition(read.pages.count == 2, "pages: \(read.pages.count)")
        precondition(read.pages[0].sectioned && read.pages[0].sheet?.width == 800)
        precondition(read.embedded["audio-1"]?.mime == "audio/mp4")
        precondition(read.embedded["audio-1"]?.base64 == "AAAABBBB")
        // Nav links and script text are not page content.
        let blocks = read.pages.flatMap(\.blocks)
        precondition(!blocks.contains { if case .text(let text, _) = $0 { return text.contains("not content") }; return false })
        let links = blocks.compactMap { block -> (String, HTMLImport.PercentRect?)? in
            if case .link(let href, _, let rect) = block { return (href, rect) }
            return nil
        }
        precondition(links.count == 2, "links: \(links)")
        precondition(links[0].0 == "#page-2" && links[0].1?.x == 10 && links[0].1?.height == 5)
        precondition(links[1].0 == "https://example.com")
        precondition(blocks.contains { if case .embedded(let id, _, _, let rect) = $0 { return id == "audio-1" && rect != nil }; return false })
        // The anchor for page 2 stands before its first block.
        precondition(read.anchors["page-2"] != nil)
    }

    static func htmlFlowPage() {
        let html = """
        <html><head><title>课程</title></head><body>
        <h1 id="top">第一课</h1>
        <p>看 <a href="https://example.com/guide">指南</a> 和 <a href="#top">回顶部</a>，
           邮件 <a href="mailto:a@example.com">老师</a>。</p>
        <img src="media/diagram.png" alt="示意图">
        <video poster="media/poster.jpg" title="演示"><source src="media/demo.mp4"></video>
        <audio src="media/lecture.m4a" title="讲座"></audio>
        <iframe src="https://www.youtube.com/embed/abcdefghijk" title="视频"></iframe>
        <a href="media/extra.mov">补充视频</a>
        </body></html>
        """
        let read = HTMLImportReader.read(Data(html.utf8))
        precondition(read.pages.count == 1 && !read.pages[0].sectioned)
        let blocks = read.pages[0].blocks
        precondition(blocks.contains(.text("第一课", heading: 1)), "blocks: \(blocks)")
        precondition(blocks.contains(.image(source: "media/diagram.png", alt: "示意图")))
        precondition(blocks.contains(.video(sources: ["media/demo.mp4"], poster: "media/poster.jpg", title: "演示")))
        precondition(blocks.contains(.audio(sources: ["media/lecture.m4a"], title: "讲座")))
        precondition(blocks.contains { if case .embed(let source, _, _, _) = $0 { return source.contains("youtube.com/embed/") }; return false })
        let hrefs = blocks.compactMap { block -> String? in
            if case .link(let href, _, _) = block { return href }
            return nil
        }
        precondition(hrefs == ["https://example.com/guide", "#top", "mailto:a@example.com", "media/extra.mov"], "hrefs: \(hrefs)")
        precondition(read.anchors["top"] == 0)
    }
}
