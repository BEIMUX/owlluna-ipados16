import Foundation
import UniformTypeIdentifiers
import UIKit

enum OwlGoodNotesImport {
    static var types: [UTType] {
        [UTType(filenameExtension: "goodnotes"), UTType("com.goodnotesapp.notebook"), .zip, .data].compactMap { $0 }
    }
    static let note = "已导入可读取的 PDF 和图片底图。原笔迹、文本和其他专有数据保留在随附原件中。"

    static func resources(_ archive: URL, in root: URL) throws -> [URL] {
        let paths = try ZipArchive.extract(archive, to: root)
        var files = [URL]()
        for path in paths {
            let name = path.lowercased()
            guard !["thumbnail", "preview", "cover."].contains(where: { name.contains($0) }) else { continue }
            let url = root.appending(path: path)
            guard !name.contains("/") || name.contains("attachments/") || name.contains("pages/") ||
                    name.hasSuffix(".pdf") else { continue }
            if ["pdf","png","jpg","jpeg","heic","tiff"].contains(url.pathExtension.lowercased()) {
                files.append(url)
            } else if name.contains("attachments/") {
                let handle = try FileHandle(forReadingFrom: url)
                defer { try? handle.close() }
                let prefix = try handle.read(upToCount: 8) ?? Data()
                if prefix.starts(with: "%PDF-".utf8) { files.append(url) }
            }
        }
        guard !files.isEmpty else { throw OwlDocumentError("未找到可用的底图。请在 GoodNotes 中导出包含批注的 PDF 后导入。") }
        files.sort { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
        for path in paths where ["manifest.json", "document.json", "pages.json"].contains(path.split(separator: "/").last?.lowercased() ?? "") {
            let url = root.appending(path: path)
            guard (try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0) < 4_000_000,
                  let object = try? JSONSerialization.jsonObject(with: Data(contentsOf: url)) else { continue }
            let dict = object as? [String: Any]
            guard let order = (dict?["pageOrder"] ?? dict?["pages"] ?? object) as? [Any] else { continue }
            var ordered = [URL]()
            var byName = [String: URL]()
            for file in files { byName[file.lastPathComponent] = file }
            for item in order {
                let entry = item as? [String: Any]
                if let path = (item as? String) ?? (entry?["attachment"] as? String) ?? (entry?["file"] as? String),
                   let file = byName[(path as NSString).lastPathComponent] { ordered.append(file) }
            }
            if !ordered.isEmpty {
                let used = Set(ordered)
                return ordered + files.filter { !used.contains($0) }
            }
        }
        return files
    }

    static func pages(source: String, package: NotebookPackage, password: PDFImport.Password?,
                      progress: PDFImport.Progress?) async throws -> ([NotebookPage], [String]) {
        let temp = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: temp) }
        let files = try resources(package.assetURL(source), in: temp)
        var assets = [String]()
        var pages = [NotebookPage]()
        do {
            for (index, url) in files.enumerated() {
                try Task.checkCancellation()
                if ["png","jpg","jpeg","heic","tiff"].contains(url.pathExtension.lowercased()) {
                    let (data, size) = try PhotoImport.normalize(Data(contentsOf: url))
                    let file = try await package.writeAsset(data, ext: "jpg")
                    assets.append(file)
                    pages.append(NotebookPage(background: .image(file: file), paperColor: .white, size: size))
                } else {
                    let file = try await package.importAsset(from: url, ext: "pdf")
                    assets.append(file)
                    pages += try await PDFImport.pages(in: package, file: file, password: password, progress: nil)
                }
                progress?(Double(index + 1) / Double(files.count))
            }
            guard !pages.isEmpty else { throw ImportError.empty }
            return (pages, assets)
        } catch {
            for asset in assets { try? FileManager.default.removeItem(at: package.assetURL(asset)) }
            throw error
        }
    }
}
