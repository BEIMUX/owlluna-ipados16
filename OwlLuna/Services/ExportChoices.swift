import SwiftUI

/// What an export asks before it starts: which pages, the paper, how fine, whether the handwriting can be searched, or for
/// text whether it is Markdown.
struct ExportChoices: View {
    @ObservedObject var job: ExportJob
    let cancel: () -> Void
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: Space.x4) {
                    destinationControls
                    if job.format == .notebook {
                        Text("将导出完整的 OwlLuna 笔记包，包含隐藏层、原始附件、录音及视频。这里的页范围和过滤设置不适用于整本备份。")
                            .font(.subheadline).foregroundStyle(Color.textSecondary)
                            .accessibilityIdentifier("export.native.warning")
                    } else {
                        pageControls
                        if job.format == .timelapse {
                            note("每次导出一页的书写过程，需有手写笔迹。")
                        } else {
                            contentControls
                            formatControls
                        }
                    }
                }
                .padding(Space.x5)
                .frame(maxWidth: 560)
                .frame(maxWidth: .infinity)
            }
            .scrollBounceBehavior(.basedOnSize)
            Rectangle().fill(Color.hairline).frame(height: 1)
            HStack(spacing: Space.x3) {
                Button("取消", role: .cancel) { cancel() }.buttonStyle(.owlLuna)
                Spacer(minLength: 0)
                Button(startTitle) { job.start() }
                    .disabled(!job.readyToStart)
                    .buttonStyle(.owlLuna(.primary))
                    .accessibilityIdentifier("export.start")
            }
            .padding(.horizontal, Space.x5)
            .padding(.vertical, Space.x3)
            .frame(maxWidth: 600)
        }
    }

    private var destinationControls: some View {
        VStack(alignment: .leading, spacing: Space.x3) {
            Text("发送到").font(.subheadline.weight(.semibold))
            Picker("发送到", selection: $job.target) {
                Text("系统分享").tag(OwlExportTarget.share)
                Text("存到文件").tag(OwlExportTarget.files)
                if job.format == .pdf || job.format == .images {
                    Text("打印").tag(OwlExportTarget.print)
                }
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("export.target")
            if !job.isSeveral && !job.pages.isEmpty {
                HStack {
                    Text("格式")
                    Spacer()
                    Picker("格式", selection: Binding(get: { job.format }, set: { job.chooseFormat($0) })) {
                        Text("PDF").tag(ExportJob.Format.pdf)
                        Text("图片（PNG / JPEG）").tag(ExportJob.Format.images)
                        Text("矢量图（SVG）").tag(ExportJob.Format.svg)
                        Text("书写影片（MP4）").tag(ExportJob.Format.timelapse)
                        Text("单文件 HTML").tag(ExportJob.Format.html)
                        Text("文本 / Markdown").tag(ExportJob.Format.text)
                        if job.supportsNativeFile {
                            Text("OwlLuna 笔记包（整本）").tag(ExportJob.Format.notebook)
                        }
                    }
                    .pickerStyle(.menu)
                    .accessibilityIdentifier("export.format")
                }
                HStack {
                    Text("文件名").fixedSize()
                    TextField(job.suggestedName, text: $job.outputName)
                        .textFieldStyle(.roundedBorder)
                        .submitLabel(.done)
                        .accessibilityIdentifier("export.filename")
                }
                Text("扩展名按格式自动添加。ZND 暂仅支持导入。")
                    .font(.footnote).foregroundStyle(Color.textSecondary)
            }
        }.font(.subheadline)
    }

    @ViewBuilder private var pageControls: some View {
        if !job.isSeveral && !job.pages.isEmpty {
            let single = job.format == .timelapse
            VStack(alignment: .leading, spacing: Space.x2) {
                Text("页面范围").font(.subheadline.weight(.semibold))
                Picker("页面范围", selection: Binding(get: { job.scope }, set: { scope in
                    if single && scope == .selected { job.selectPages([job.currentPage ?? 0]) }
                    else { job.setScope(scope) }
                })) {
                    ForEach(OwlExportScope.allCases, id: \.self) { scope in
                        if (scope != .current || job.currentPage != nil) && (!single || scope == .current || scope == .selected) {
                            Text(scope.rawValue).tag(scope)
                        }
                    }
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("export.scope")
                if job.scope == .selected {
                    if let package = job.package, !single {
                        ProofStrip(pages: job.pages, package: package, range: Binding(get: { job.range }, set: { range in
                            job.range = range
                            job.selectPages(Set(range))
                        }), current: job.currentPage)
                        Text("拖动预览框选连续页，或点下方页码单独选择。").font(.footnote)
                    }
                    ScrollView(.horizontal, showsIndicators: false) {
                        LazyHStack(spacing: Space.x2) {
                            ForEach(job.pages.indices, id: \.self) { index in
                                Button("\(index + 1)") {
                                    if single { job.selectPages([index]) }
                                    else if job.selectedIndices.contains(index) { job.selectedIndices.remove(index) }
                                    else { job.selectedIndices.insert(index) }
                                }
                                .buttonStyle(.owlLuna(job.selectedIndices.contains(index) ? .primary : .secondary, compact: true))
                                .accessibilityIdentifier("export.pick.\(index)")
                            }
                        }
                    }
                    if !single {
                        HStack {
                            Toggle("按点选顺序导出", isOn: $job.useTapOrder)
                                .toggleStyle(.owlLuna)
                                .accessibilityIdentifier("export.tapOrder")
                            Button("清空选页") { job.selectedIndices.removeAll() }
                                .buttonStyle(.owlLuna(.secondary, compact: true))
                                .accessibilityIdentifier("export.resetPages")
                        }.font(.subheadline)
                    }
                }
                if job.scope == .annotated {
                    Text("按含笔迹、添加的对象或 PDF 批注筛选，导出仍受可见图层和下方选项限制。").font(.footnote)
                }
                if job.outputIndices.isEmpty {
                    Text("没有符合条件的页面，请调整范围。").foregroundStyle(Color.red)
                } else {
                    Text(job.preview.summary)
                        .font(.footnote).foregroundStyle(Color.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("export.preview.summary")
                }
            }
        }
    }

    private var contentControls: some View {
        VStack(alignment: .leading, spacing: Space.x2) {
            Text("包含内容（隐藏层默认排除）").font(.footnote).foregroundStyle(Color.textSecondary)
            if job.format == .pdf && !job.isSeveral {
                DisclosureGroup("选择可见图层") {
                    ForEach(job.exportLayers) { layer in
                        Toggle(layer.name, isOn: Binding(get: {
                            !job.extra.excludedLayers.contains(layer.id)
                        }, set: { included in
                            if included { job.extra.excludedLayers.remove(layer.id) }
                            else { job.extra.excludedLayers.insert(layer.id) }
                        }))
                    }
                }
            }
            Toggle("母版图层", isOn: $job.extra.includeMaster)
            if job.format != .text && job.options.paper {
                Toggle("纸张格线", isOn: $job.extra.includeRuling)
            }
            Toggle("书签", isOn: $job.extra.includeBookmarks)
            Toggle("评论批注", isOn: $job.extra.includeComments)
            Toggle("日历事件与提醒", isOn: $job.extra.includeAgenda)
            Toggle("子页", isOn: $job.extra.includeSubpages)
            Toggle("展开子文档（入口+返回链接）", isOn: $job.extra.expandSubdocuments)
                .disabled(!job.extra.includeSubpages)
            if job.extra.includeSubpages && !job.extra.expandSubdocuments && job.preview.unexpandedSubpages > 0 {
                Text("当前默认仅导出子文档入口预览，另有 \(job.preview.unexpandedSubdocs) 个子文档（共 \(job.preview.unexpandedSubpages) 页）未展开；如需一并导出请开启「展开子文档」。")
                    .font(.footnote).foregroundStyle(Color.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("export.subdoc.unexpanded")
            }
            if job.extra.includeSubpages && job.extra.expandSubdocuments && !job.preview.omittedSubdocuments.isEmpty {
                Text("部分子文档超出展开上限未纳入：" + job.preview.omittedSubdocuments.map { "\($0.title)（\($0.pageCount) 页，\($0.reason.rawValue)）" }.joined(separator: "、"))
                    .font(.footnote).foregroundStyle(Color.red)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("export.subdoc.omitted")
            }
            Toggle("可用链接", isOn: $job.extra.includeLinks)
            Text("分享前逐类取消").font(.footnote).foregroundStyle(Color.textSecondary)
            Toggle("位置信息", isOn: $job.extra.includeLocation)
            Toggle("私人日历", isOn: $job.extra.includePrivateCalendar)
            Toggle("音视频资源", isOn: $job.extra.includeMedia)
            if job.format == .html && job.extra.includeMedia && job.canShareLibrary {
                Toggle("附上整个音视频库", isOn: $job.extra.shareEntireMediaLibrary)
                    .accessibilityIdentifier("export.html.library")
                Text("开启后也会包含未在页面显示的录音和课程。")
                    .font(.footnote).foregroundStyle(Color.textSecondary)
            }
        }
        .font(.subheadline).toggleStyle(.owlLuna)
    }

    @ViewBuilder private var formatControls: some View {
        if job.format == .images {
            Picker("导出倍率", selection: $job.options.imageScale) {
                ForEach([1, 2, 3, 4], id: \.self) { n in
                    Text("\(n)×").tag(CGFloat(n))
                }
            }.pickerStyle(.segmented)
            Text("图片长边最多 6000 像素。").font(.footnote)
            VStack(alignment: .leading, spacing: Space.x2) {
                Picker("图片格式", selection: $job.extra.imageFormat) {
                    Text("PNG").tag(OwlExportOptions.ImageFormat.png)
                    Text("JPEG").tag(OwlExportOptions.ImageFormat.jpeg)
                }.pickerStyle(.segmented)
                if job.extra.imageFormat == .jpeg {
                    HStack {
                        Text("JPEG 质量 \(Int(job.extra.jpegQuality * 100))%").font(.footnote)
                        Slider(value: $job.extra.jpegQuality, in: 0.3...1)
                    }
                }
                Toggle("多页图片放进一个文件夹", isOn: $job.extra.imagesToFolder).disabled(job.target == .print)
                    .font(.subheadline).toggleStyle(.owlLuna)
            }
        }
        if job.outsideLinkCount > 0 {
            Label("有 \(job.outsideLinkCount) 条页链接无法跳转。请将目标页一起导出。若原 PDF 页缺失或有多个副本，请先在笔记里重新指定目标页。",
                  systemImage: "link.badge.plus")
                .font(.footnote)
                .foregroundStyle(Color.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("export.outsideLinks")
        }
        if job.format == .text {
            PlatePair(title: "Text", selection: $job.options.markdown, first: (false, "Plain Text"), second: (true, "Markdown"),
                      identifier: "export.markdown")
            note("Markdown gives the notebook and each page a heading.")
        } else {
            PlatePair(title: "Paper", selection: $job.options.paper, first: (true, "Paper On"), second: (false, "No Paper"),
                      identifier: "export.paper")
            note(job.options.paper ? "Pages keep their colour and ruling." : "Leaves out the colour and ruling. Imported PDF pages and photos stay.")
        }
        if job.format == .html || job.format == .pdf || job.format == .images {
            PlatePair(title: "导出区域", selection: $job.options.area,
                      first: (.pageOnly, "仅页面框内"), second: (.everything, "含周围全部"),
                      identifier: "export.area")
            note(job.options.area == .pageOnly
                 ? "按纸张边缘裁切。白板按内容范围导出。"
                 : "保留原纸张比例，并扩展到四周的笔迹和对象。")
        }
        if job.format == .html {
            if let estimate = job.htmlEstimate {
                Text(estimate.summary)
                    .font(.footnote)
                    .foregroundStyle(estimate.overBudget ? Color.red : Color.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("export.html.estimate")
                if estimate.overBudget {
                    Picker("超过预算时", selection: $job.htmlChoice) {
                        ForEach(NotebookHTML.OverBudget.allCases, id: \.rawValue) {
                            Text($0.title).tag($0)
                        }
                    }.pickerStyle(.segmented)
                    note("请先选择处理方式，或减少选页。压缩副本会降低页面和视频清晰度。排除媒体会保留时间文字和在线链接。")
                }
            } else {
                ProgressView("正在估算所选页面与音视频大小…")
            }
            if !job.extra.includeMedia {
                note("不附带音视频。普通照片和截图仍保留在页面上。")
            } else if job.htmlChoice == .excludeMedia {
                note("此文件不附带本地音视频。在线课程仍需联网打开。")
            } else {
                note("单个 HTML 文件，无需解压。默认只附带选中页面可见内容引用的音视频。本地资源可离线播放，在线课程受平台和网络限制。")
            }
        }
        if job.format == .svg {
            note("Each stroke is a shape of its own that other apps can edit. Everything else goes in as pictures.")
        }
        if job.format == .pdf {
            Toggle("将纸外内容缩放至原纸张", isOn: Binding(get: {
                job.options.fitToPaper && job.options.area == .everything
            }, set: { enabled in
                job.options.fitToPaper = enabled
                if enabled { job.options.area = .everything }
            })).toggleStyle(.owlLuna)
            Toggle("仅导出笔迹", isOn: $job.options.inkOnly).toggleStyle(.owlLuna)
                .accessibilityIdentifier("export.inkOnly")
            if job.options.inkOnly { note("不含底图、页面对象、标签和链接。可保留笔迹的搜索文字层。") }
            Toggle("显示页面标签", isOn: $job.options.tagMarkers).toggleStyle(.owlLuna)
                .disabled(job.options.inkOnly)
            Toggle("白板按网格分页", isOn: $job.options.splitBoards).toggleStyle(.owlLuna)
                .accessibilityIdentifier("export.splitBoards")
            if job.options.splitBoards { note("按原纸张大小从左到右、从上到下分页，每块白板最多拆为 100 页。") }
            Toggle("实边墨迹（将软笔边缘转为实线）", isOn: $job.options.solidInk).toggleStyle(.owlLuna)
            PlatePair(title: "Quality", selection: $job.options.quality, first: (.smaller, "Smaller File"), second: (.sharper, "Sharper Ink"),
                      identifier: "export.quality")
            note(job.options.quality == .smaller ? "Pencil, highlighter, photos and scans go in at screen sharpness."
                                                 : "Pencil, highlighter, photos and scans go in as fine as they are.")
            Toggle(isOn: $job.options.searchable) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("可搜索手写文字").foregroundStyle(Color.ink)
                    Text("在 PDF 中加入可搜索、选择的文字层。")
                        .font(.footnote)
                        .foregroundStyle(Color.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .toggleStyle(.owlLuna)
            .accessibilityIdentifier("export.searchable")
        }
    }

    private func note(_ text: LocalizedStringKey) -> some View {
        Text(text)
            .font(.footnote)
            .foregroundStyle(Color.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.top, -Space.x2)
    }

    private var startTitle: String {
        if job.format == .notebook { return "导出整本笔记包" }
        if !job.choosesPages { return "生成文件" }
        return "导出 \(job.outputIndices.count) 页"
    }
}

/// Two choices side by side as plates, the chosen one in cloth. At the largest text sizes they stack.
struct PlatePair<Value: Hashable>: View {
    let title: LocalizedStringKey
    @Binding var selection: Value
    let first: (Value, LocalizedStringKey)
    let second: (Value, LocalizedStringKey)
    var identifier: String?
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let layout = dynamicTypeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: Space.x2)) : AnyLayout(HStackLayout(spacing: Space.x2))
        layout {
            plate(first, tag: "first")
            plate(second, tag: "second")
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text(title))
    }

    private func plate(_ choice: (Value, LocalizedStringKey), tag: String) -> some View {
        let chosen = selection == choice.0
        return Button { selection = choice.0 } label: { Text(choice.1).frame(maxWidth: .infinity) }
            .buttonStyle(.owlLuna(chosen ? .primary : .secondary))
            .accessibilityAddTraits(chosen ? .isSelected : [])
            .legacyAccessibilityID(identifier.map { "\($0).\(tag)" } ?? "", isEnabled: identifier != nil)
    }
}

/// The notebook's pages in a row, the chosen run of them between two mustard ends. Drag an end, or tap a page to bring the
/// nearer end to it.
struct ProofStrip: View {
    let pages: [NotebookPage]
    let package: NotebookPackage
    @Binding var range: ClosedRange<Int>
    let current: Int?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let cell = CGSize(width: 44, height: 60)
    private let gap: CGFloat = 6
    private let inset = Space.x4

    var body: some View {
        VStack(alignment: .leading, spacing: Space.x2) {
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: gap) {
                        ForEach(pages.indices, id: \.self) { index in
                            ProofThumb(page: pages[index], package: package, number: index + 1, chosen: range.contains(index))
                                .frame(width: cell.width, height: cell.height + 16)
                                .contentShape(Rectangle())
                                .onTapGesture { reach(index) }
                                .id(index)
                                .accessibilityHidden(true)
                        }
                    }
                    .padding(inset)
                    .overlay(alignment: .topLeading) { bracket }
                    .coordinateSpace(name: Self.space)
                }
                .onAppear { proxy.scrollTo(range.lowerBound, anchor: .center) }
            }
            .background(Color.desk, in: RoundedRectangle.plate)
            .overlay { RoundedRectangle.plate.strokeBorder(Color.hairline).allowsHitTesting(false) }
            HStack(spacing: Space.x3) {
                Text(summary)
                    .font(.subheadline)
                    .foregroundStyle(Color.textSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityIdentifier("export.pages")
                if let current, range != current...current {
                    Button("This Page") { set(current...current) }
                        .buttonStyle(.owlLuna(.secondary, compact: true))
                        .accessibilityIdentifier("export.thisPage")
                }
                if range != 0...(pages.count - 1) {
                    Button("All Pages") { set(0...(pages.count - 1)) }
                        .buttonStyle(.owlLuna(.secondary, compact: true))
                        .accessibilityIdentifier("export.allPages")
                }
            }
        }
    }

    private static let space = "proof-strip"

    private var summary: String {
        if range.count == pages.count { return String(localized: "All \(pages.count) pages") }
        if range.count == 1 { return String(localized: "Page \(range.lowerBound + 1) of \(pages.count)") }
        return String(localized: "Pages \(range.lowerBound + 1)–\(range.upperBound + 1) of \(pages.count)")
    }

    private func x(of index: Int) -> CGFloat { inset + CGFloat(index) * (cell.width + gap) }

    private func index(at x: CGFloat) -> Int {
        min(max(Int(((x - inset + gap / 2) / (cell.width + gap)).rounded(.down)), 0), pages.count - 1)
    }

    private var bracket: some View {
        let left = x(of: range.lowerBound) - 4, right = x(of: range.upperBound) + cell.width + 4
        return ZStack(alignment: .topLeading) {
            RoundedRectangle.plate
                .strokeBorder(Color.mustard, lineWidth: 2)
                .frame(width: right - left, height: cell.height + 8)
                .offset(x: left, y: inset - 4)
                .allowsHitTesting(false)
            end(first: true).offset(x: left - 11, y: inset + cell.height / 2 - 18)
            end(first: false).offset(x: right - 11, y: inset + cell.height / 2 - 18)
        }
        .animation(reduceMotion ? nil : Motion.quick, value: range)
    }

    /// A mustard tab on the frame's edge, dragged along the strip.
    private func end(first: Bool) -> some View {
        Rectangle()
            .fill(Color.mustard)
            .frame(width: 10, height: 36)
            .overlay {
                VStack(spacing: 3) { ForEach(0..<3, id: \.self) { _ in Rectangle().fill(Color.onMustard.opacity(0.6)).frame(width: 4, height: 1) } }
            }
            .clipShape(RoundedRectangle.thumb)
            .frame(width: 22, height: 44)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named(Self.space)).onChanged { value in
                let at = index(at: value.location.x)
                range = first ? min(at, range.upperBound)...range.upperBound : range.lowerBound...max(at, range.lowerBound)
            })
            .accessibilityElement()
            .accessibilityLabel(first ? Text("First page") : Text("Last page"))
            .accessibilityValue(Text("Page \((first ? range.lowerBound : range.upperBound) + 1)"))
            .accessibilityAdjustableAction { direction in
                let step = direction == .increment ? 1 : -1
                if first {
                    range = min(max(range.lowerBound + step, 0), range.upperBound)...range.upperBound
                } else {
                    range = range.lowerBound...min(max(range.upperBound + step, range.lowerBound), pages.count - 1)
                }
            }
            .accessibilityIdentifier(first ? "export.firstPage" : "export.lastPage")
    }

    private func reach(_ index: Int) {
        if index < range.lowerBound { return set(index...range.upperBound) }
        if index > range.upperBound { return set(range.lowerBound...index) }
        set(index - range.lowerBound <= range.upperBound - index ? index...range.upperBound : range.lowerBound...index)
    }

    private func set(_ new: ClosedRange<Int>) {
        range = new
    }
}

private struct ProofThumb: View {
    let page: NotebookPage
    let package: NotebookPackage
    let number: Int
    let chosen: Bool
    @PaperNight private var night
    @AppStorage(SettingsKey.evenHighlights) private var evenHighlights = false
    @State private var image: UIImage?

    var body: some View {
        VStack(spacing: 2) {
            ZStack {
                Color.white
                if let image { Image(uiImage: image).resizable().scaledToFill() }
            }
            .aspectRatio(page.shownSize.width / max(page.shownSize.height, 1), contentMode: .fit)
            .clipShape(RoundedRectangle.thumb)
            .overlay { RoundedRectangle.thumb.strokeBorder(Color.hairline.opacity(0.5)) }
            .frame(maxHeight: .infinity)
            .opacity(chosen ? 1 : 0.45)
            Text(number, format: .number)
                .font(.caption2.weight(chosen ? .semibold : .regular).monospacedDigit())
                .foregroundStyle(chosen ? Color.ink : Color.textSecondary)
        }
        .task(id: "\(page.id)-\(page.inkHash ?? "")-\(page.appearanceKey)-\(night)-\(evenHighlights)") {
            if let document = DocumentRegistry.shared.document(for: package.id) {
                image = await document.thumbnail(for: page, night: night)
            } else {
                image = await PageThumbnailer.thumbnail(package: package, page: page, night: night, even: evenHighlights)
            }
        }
    }
}
