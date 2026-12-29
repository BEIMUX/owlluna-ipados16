import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif

/// A bounded, offline text recovery path. Never runs Office code or reads
/// links. Only the main story is imported, not revisions from unused sectors.
enum OwlWordBody {
    enum Failure: LocalizedError {
        case invalid, encrypted, oversized
        var errorDescription: String? {
            switch self {
            case .encrypted: "请先在 Word 中解除文档密码，再导入副本。"
            case .oversized: "正文过长，请分卷后再导入。"
            case .invalid: "无法读取 Word 正文。请检查文件是否损坏，或另存为 DOCX、PDF 后导入。"
            }
        }
    }

    private struct Bytes {
        let data: Data
        func int(_ offset: Int, _ width: Int = 4) throws -> Int {
            guard offset >= 0, offset <= data.count - width else { throw Failure.invalid }
            var value = 0
            for i in 0..<width { value |= Int(data[offset+i]) << (8*i) }
            return value
        }
        func slice(_ start: Int, _ count: Int) throws -> Data {
            guard start >= 0, count >= 0, start <= data.count - count else { throw Failure.invalid }
            return data.subdata(in: start..<(start+count))
        }
    }

    /// MS-CFB, regular and mini sector chains. All indices are file-bounded.
    static func binary(_ data: Data) throws -> String {
        let file = Bytes(data: data)
        guard data.count <= 64 * 1024 * 1024, data.starts(with: [208,207,17,224,161,177,26,225]),
              try file.int(28,2) == 0xfffe, try file.int(32,2) == 6 else { throw Failure.invalid }
        let shift = try file.int(30,2)
        guard shift == 9 || shift == 12 else { throw Failure.invalid }
        let size = 1 << shift, count = data.count / size - 1
        let fatCount = try file.int(44)
        guard fatCount > 0, fatCount <= (count + size/4 - 1)/(size/4) + 1 else { throw Failure.invalid }
        func sector(_ id: Int) throws -> Data {
            guard id < count else { throw Failure.invalid }
            return try file.slice((id+1)*size, size)
        }
        var fat = Data(), dif = try file.slice(76, 436), next = try file.int(68)
        var seen = Set<Int>()
        while fat.count < fatCount * size {
            for i in stride(from: 0, to: dif.count, by: 4) where fat.count < fatCount * size {
                let index = try Bytes(data: dif).int(i)
                guard seen.insert(index).inserted else { throw Failure.invalid }
                fat.append(try sector(index))
            }
            if fat.count < fatCount * size {
                let more = Bytes(data: try sector(next))
                dif = try more.slice(0, size-4)
                next = try more.int(size-4)
            }
        }
        func chain(_ first: Int, length: Int? = nil, mini: (Bytes,Bytes)? = nil) throws -> Bytes {
            let limit = length ?? 4_194_304
            guard limit <= data.count || length == nil else { throw Failure.invalid }
            var output = Data(), visited = Set<Int>(), id = first
            while id != 0xfffffffe && output.count < limit {
                guard visited.insert(id).inserted else { throw Failure.invalid }
                if let (stream, links) = mini {
                    output.append(try stream.slice(id*64,64))
                    id = try links.int(id*4)
                } else {
                    output.append(try sector(id))
                    id = try Bytes(data: fat).int(id*4)
                }
            }
            if let length {
                guard output.count >= length else { throw Failure.invalid }
                output.count = length
            }
            return Bytes(data: output)
        }
        let dir = try chain(file.int(48))
        var entries: [String: (Int,Int)] = [:]
        for i in stride(from: 0, to: dir.data.count, by: 128) {
            let n = try dir.int(i+64,2)
            guard (4...64).contains(n), try dir.int(i+66,1) == 2,
                  let name = String(data: try dir.slice(i,n-2), encoding: .utf16LittleEndian) else { continue }
            if name == "EncryptedPackage" { throw Failure.encrypted }
            if ["WordDocument","0Table","1Table"].contains(name) {
                guard entries[name] == nil else { throw Failure.invalid }
                entries[name] = (try dir.int(i+116), try dir.int(i+120))
            }
        }
        func stream(_ name: String) throws -> Bytes {
            guard let (id,length) = entries[name] else { throw Failure.invalid }
            if length >= 4096 { return try chain(id, length: length) }
            let mini = try chain(dir.int(116), length: dir.int(120))
            let links = try chain(file.int(60), length: file.int(64)*size)
            return try chain(id, length: length, mini: (mini,links))
        }
        let word = try stream("WordDocument")
        guard try word.int(0,2) == 0xa5ec, try word.int(2,2) >= 0xc1 else { throw Failure.invalid }
        let flags = try word.int(10,2)
        guard flags & 0x8100 == 0 else { throw Failure.encrypted }
        let table = try stream(flags & 0x0200 == 0 ? "0Table" : "1Table")
        // MS-DOC FibRgLw97.ccpText and FibRgFcLcb97.fcClx/lcbClx.
        let length = try word.int(76)
        guard length <= 2_000_000 else { throw Failure.oversized }
        let clx = Bytes(data: try table.slice(word.int(418), word.int(422)))
        var p = 0
        while try clx.int(p,1) == 1 { p += 3 + (try clx.int(p+1,2)) }
        guard try clx.int(p,1) == 2 else { throw Failure.invalid }
        let n = try clx.int(p+1)
        guard n >= 16, n <= 12_000_004, n % 12 == 4 else { throw Failure.invalid }
        let pieces = Bytes(data: try clx.slice(p+5,n)), total = (n-4)/12
        var text = "", cursor = 0
        for i in 0..<total {
            if cursor == length { break }
            try Task.checkCancellation()
            let end = min(try pieces.int(4*i+4), length)
            guard try pieces.int(4*i) == cursor, end > cursor else { throw Failure.invalid }
            let fc = try pieces.int(4*(total+1)+8*i+2)
            let compressed = fc & 0x40000000 != 0
            let segment = try word.slice((fc & 0x3fffffff)/(compressed ? 2 : 1), (end-cursor)*(compressed ? 1 : 2))
            if compressed {
                text += String(data: segment, encoding: .windowsCP1252) ?? String(decoding: segment, as: UTF8.self)
            } else {
                guard let value = String(data: segment, encoding: .utf16LittleEndian) else { throw Failure.invalid }
                text += value
            }
            cursor = end
        }
        guard cursor == length else { throw Failure.invalid }
        var clean = "", fields = [Bool]()
        for c in text.unicodeScalars {
            switch c.value {
            case 19: fields.append(true)
            case 20: if !fields.isEmpty { fields[fields.count-1] = false }
            case 21: _ = fields.popLast()
            default:
                guard fields.count < 128 else { throw Failure.invalid }
                if fields.contains(true) { continue }
                if (10...13).contains(c.value) { clean.append("\n") }
                else if c.value == 7 || c.value == 9 { clean.append("\t") }
                else if c.value >= 32 { clean.unicodeScalars.append(c) }
            }
        }
        return try checked(clean)
    }

    private static func checked(_ text: String) throws -> String {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { throw Failure.invalid }
        return clean
    }

    static func xml(_ string: String) throws -> String {
        guard !string.contains("<!DOCTYPE"), !string.contains("<!ENTITY") else { throw Failure.invalid }
        let parser = XMLParser(data: Data(string.utf8))
        let collector = Paragraphs()
        parser.delegate = collector
        parser.shouldProcessNamespaces = true
        parser.shouldResolveExternalEntities = false
        guard parser.parse() else { throw Failure.invalid }
        return try checked(collector.text)
    }

    private final class Paragraphs: NSObject, XMLParserDelegate {
        var text = "", reading = false, skipped = 0
        func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
                    qualifiedName: String?, attributes: [String:String]) {
            if skipped > 0 || ["del","moveFrom","Fallback"].contains(name) { skipped += 1; return }
            reading = name == "t"
            if name == "tab" { text.append("\t") }
            if name == "br" || name == "cr" { text.append("\n") }
        }
        func parser(_ parser: XMLParser, foundCharacters string: String) {
            if reading { text.append(string) }
        }
        func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
            if skipped > 0 { skipped -= 1; return }
            reading = false
            if name == "p" { text.append("\n") }
        }
    }
}
