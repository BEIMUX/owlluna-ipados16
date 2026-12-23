import SwiftUI

/// A grid tile, or a row at accessibility sizes; the current page is stitched and wears the notebook's ribbon.
struct PageThumbnailCell: View {
    @ObservedObject var document: NotebookDocument
    let page: NotebookPage
    let index: Int
    let isCurrent: Bool
    /// While pages are being selected the stitching marks the ticked tiles, not the current page, and every row has a box.
    var isSelecting = false
    var isSelected = false
    /// A row even at ordinary text sizes: the page manager's list layout.
    var forceRow = false
    /// Where the thumbnail is left for a drag's preview.
    var images: PageImages?
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @PaperNight private var night
    @AppStorage(SettingsKey.evenHighlights) private var evenHighlights = false
    @State private var image: UIImage?
    @State private var ribbonDropped = false

    var body: some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize || forceRow { row } else { tile }
        }
        .contentShape(Rectangle())
        .task(id: "\(page.thumbnailKey)-\(page.id)-\(document.masterPreviewVersion)-\(OwlLayers.stateFingerprint(notebook: document.id, page: page))-\(night)-\(evenHighlights)") {
            image = nil
            images?[page.id] = nil
            let loaded = await document.thumbnail(for: page, night: night)
            guard !Task.isCancelled else { return }
            image = loaded
            images?[page.id] = loaded
        }
    }

    private var tile: some View {
        VStack(spacing: Space.x2) {
            thumbnail
            VStack(spacing: 0) {
                Text(index + 1, format: .number)
                    .font(.caption.weight(isCurrent ? .bold : .regular).monospacedDigit())
                    .foregroundStyle(isCurrent ? Color.ink : Color.textSecondary)
                if isCurrent { Text("Current").metaStyle(.caption) }
                if page.isBoard { Text("Whiteboard").metaStyle(.caption) }
                if let caption = pageCaption {
                    Text(caption).metaStyle(.caption).lineLimit(1)
                }
            }
        }
    }

    private var row: some View {
        HStack(spacing: Space.x4) {
            if isSelecting { SelectionBox(isSelected: isSelected) }
            thumbnail.frame(width: 80)
            VStack(alignment: .leading, spacing: Space.x1) {
                Text("Page \(index + 1) of \(document.pages.count)")
                    .font(.headline.weight(isCurrent ? .bold : .semibold))
                    .foregroundStyle(Color.ink)
                if isCurrent { Text("Current").metaStyle(.subheadline) }
                Text(paperName).font(.subheadline).foregroundStyle(Color.textSecondary)
                if let caption = pageCaption {
                    Text(caption).font(.subheadline).foregroundStyle(Color.textSecondary).lineLimit(1)
                }
                if !page.tags.isEmpty { Text(Tags.line(page.tags)).font(.subheadline).foregroundStyle(Color.textSecondary) }
            }
            Spacer(minLength: 0)
        }
        .padding(Space.x3)
        .background {
            ZStack(alignment: .leading) {
                Color.surface
                if isSelecting, isSelected {
                    Color.well
                    Rectangle().fill(Color.mustard).frame(width: 3)
                }
            }
            .clipShape(RoundedRectangle.plate)
        }
    }

    /// A ticked row has its box, as a ticked notebook's row has in the library.
    private var isStitched: Bool {
        isSelecting ? isSelected && !dynamicTypeSize.isAccessibilitySize && !forceRow : isCurrent
    }

    private var thumbnail: some View {
        Group {
            if let image {
                Image(uiImage: image).resizable()
            } else {
                Rectangle().fill(Color(uiColor: page.paperShown(night: night)))
            }
        }
        .aspectRatio(page.shownSize.width / max(page.shownSize.height, 1), contentMode: .fit)
        .overlay { Rectangle().strokeBorder(Color.hairline, lineWidth: 1) }
        .overlay { if isStitched { StitchedSelection() } }
        .overlay(alignment: .topTrailing) { if isCurrent { ribbon } }
        .overlay(alignment: .topLeading) { if page.bookmark != nil { bookmarkFlag } }
        .overlay(alignment: .bottomLeading) { if !page.tags.isEmpty { TagMark().padding(6) } }
        .overlay(alignment: .bottomTrailing) {
            if isSelecting, !dynamicTypeSize.isAccessibilitySize, !forceRow {
                SelectionBox(isSelected: isSelected).padding(6)
            }
        }
        .padding(4)
    }

    private var ribbon: some View {
        let cloth = document.manifest.cover.cloth
        return RibbonShape()
            .fill(cloth.color)
            .overlay { RibbonShape().stroke(Color.labelCream, lineWidth: contrast == .increased ? 1.5 : 0) }
            .shadow(color: .black.opacity(0.2), radius: 0.5, y: 0.5)
            .frame(width: 12, height: 30)
            .padding(.trailing, 10)
            .offset(y: ribbonDropped || reduceMotion ? -4 : -22)
            .opacity(ribbonDropped || reduceMotion ? 1 : 0)
            .onAppear { withAnimation(Motion.ribbon.delay(0.2)) { ribbonDropped = true } }
    }

    private var bookmarkFlag: some View {
        RibbonShape()
            .fill(Color.mustard)
            .overlay { RibbonShape().stroke(Color.onMustard.opacity(contrast == .increased ? 0.8 : 0.25), lineWidth: 1) }
            .frame(width: 12, height: 24)
            .padding(.leading, 10)
            .offset(y: -4)
            .accessibilityHidden(true)
    }

    /// The bookmark's name, or a sub-page's title, under the page number.
    private var pageCaption: String? {
        if let bookmark = page.bookmark, !bookmark.isEmpty { return bookmark }
        if page.owlParentID != nil { return page.owlSubTitle ?? String(localized: "子页面") }
        return nil
    }

    private var paperName: String {
        switch page.background {
        case .template where page.isBoard: String(localized: "Whiteboard, \(page.paperColor.displayName)")
        case .template: "\(page.template?.displayName ?? PaperTemplate.blank.displayName), \(page.paperColor.displayName)"
        case .pdf: String(localized: "PDF page")
        case .image: String(localized: "Photo")
        case .unknown: String(localized: "Page")
        }
    }
}

extension NotebookDocument {
    /// "1 page", "12 pages".
    var pageCountText: String {
        String(localized: "\(pages.count) pages")
    }

    /// Thumbnail reflecting unsaved ink when the page is in memory, otherwise the cached saved one.
    /// Master-layer objects show on every page, thumbnails included; injecting them changes the
    /// appearance key, so a master change isn't served a stale cached thumbnail.
    func thumbnail(for page: NotebookPage, night: Bool = false) async -> UIImage? {
        let page = OwlLayers.exportPage(page, allPages: pages, notebook: id)
        let layersFade = OwlLayers.layers(forPage: page, notebook: id).contains { !$0.visible || $0.opacity < 1 }
        if layersFade || hasUnsavedInk(page.id), let ink = loadedInk(page.id) {
            let ink = OwlLayers.exportInk(ink, page: page, notebook: id)
            let assets = package.assetsDirectory
            return await Task.detached(priority: .utility) { PageThumbnailer.render(page: page, ink: ink, assets: assets, night: night) }.value
        }
        return await PageThumbnailer.thumbnail(package: package, page: page, night: night, prepared: true)
    }
}
