import SwiftUI
import UniformTypeIdentifiers

struct OwlLunaSettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var store: LibraryStore
    @EnvironmentObject private var activity: WritingActivity
    @LegacyOptionalObject(\.legacyAppModel) private var app
    @AppStorage(SettingsKey.drawingInput) private var drawingInput: DrawingInput = .initial
    @AppStorage(SettingsKey.defaultTemplate) private var template: PaperTemplate = .narrowRuled
    @AppStorage(SettingsKey.defaultPaperColor) private var color: PaperColor = .white
    @AppStorage(SettingsKey.defaultPageSize) private var size: PageSize = .letter
    @AppStorage(SettingsKey.defaultPaper) private var ownPaper = ""
    @State private var ownPaperName: String?
    @AppStorage(SettingsKey.darkPaper) private var darkPaper = true
    @AppStorage(SettingsKey.dailyJournalID) private var journalID = ""
    @AppStorage(SettingsKey.showsOnThisDay) private var showsOnThisDay = true
    @AppStorage("owlAllowLiftSmoothing") private var allowLiftSmoothing = false
    @AppStorage(SettingsKey.lineSmoothness) private var lineSmoothness: LineSmoothness = .standard
    @AppStorage(SettingsKey.snapsShapes) private var snapsShapes = true
    @AppStorage(SettingsKey.snapsHighlighter) private var snapsHighlighter = true
    @AppStorage(SettingsKey.scribbleErases) private var scribbleErases = false
    @AppStorage(SettingsKey.scribbleSensitivity) private var scribbleSensitivity: ScribbleSensitivity = .standard
    @AppStorage(SettingsKey.circleSelects) private var circleSelects = true
    @AppStorage(SettingsKey.pencilDoubleTap) private var pencilDoubleTap: GestureAction = .eraser
    @AppStorage(SettingsKey.pencilSqueeze) private var pencilSqueeze: GestureAction = .system
    @AppStorage(SettingsKey.fingerDoubleTap) private var fingerDoubleTap = FingerTap.doubleTap.initial
    @AppStorage(SettingsKey.twoFingerTap) private var twoFingerTap = FingerTap.twoFingers.initial
    @AppStorage(SettingsKey.twoFingerDoubleTap) private var twoFingerDoubleTap = FingerTap.twoFingerDoubleTap.initial
    @AppStorage(SettingsKey.threeFingerTap) private var threeFingerTap = FingerTap.threeFingers.initial
    @AppStorage(SettingsKey.topTapScrolls) private var topTapScrolls = false
    @AppStorage(SettingsKey.pencilSeen) private var pencilSeen = false

    /// An iPhone shows the Pencil's choices once a Pencil has touched it; a Mac never does.
    private var hasPencil: Bool { !Device.isMac && (!Device.isPhone || pencilSeen) }
    @AppStorage(SettingsKey.journalAgenda) private var printsAgenda = false
    @AppStorage(SettingsKey.spotlight) private var showsInSpotlight = true
    @AppStorage(SettingsKey.appearance) private var appearance: AppAppearance = .initial
    @AppStorage(SettingsKey.leftHanded) private var leftHanded = false
    @AppStorage(SettingsKey.trashLength) private var trashLength: TrashLength = .initial
    @AppStorage(SettingsKey.transcriptLanguage) private var transcriptLanguage = ""
    @State private var transcriptLanguages: [Locale] = []
    @StateObject private var toolbox = Toolbox.shared
    @ObservedObject private var workspaces = OwlWorkspaces.shared
    @State private var confirmingPenReset = false
    @State private var agendaMessage: String?
    @State private var confirmingHistoryClear = false
    @State private var backupWork: BackupWork?
    @State private var backupProgress: LibraryBackup.Progress?
    @State private var backingUp: Task<Void, Never>?
    @State private var lastBackup: URL?
    @State private var sharedBackup: SharedFile?
    @State private var choosingBackup = false
    @State private var backupMessage: String?
    @State private var autoBackup = OwlAutoBackupConfig.load()
    @State private var autoBackupStatus: String?
    @State private var autoBackupVersions: [LibraryBackup.Version] = []
    @State private var choosingAutoBackupFolder = false

    private enum BackupWork { case backingUp, restoring }

    private struct SharedFile: Identifiable {
        let id = UUID()
        let url: URL
    }

    private let repository = URL(string: "https://github.com/owaisazmal/OwlLuna")!
    private let author = URL(string: "https://github.com/owaisazmal")!
    private let website = URL(string: "https://owaisazmal.github.io/OwlLuna")!

    @State private var selected = Category.general
    @State private var search = ""
    @AppStorage("owlSettingsAdvanced") private var advanced = true
    @AppStorage("owlRecognitionLanguage") private var recognitionLanguage = ""
    @AppStorage("owlImageLongSide") private var resolution = 2048
    @AppStorage("owlShowTabs") private var tabs = true
    @AppStorage("owlFavoritesBarShown") private var favorites = false

    private enum Category: String, CaseIterable, Identifiable {
        case general, palm, stylus, interface, drawing, recognition, workspaces, backup, about
        var id: String { rawValue }
        var title: LocalizedStringKey {
            switch self {
            case .general: return "通用"
            case .palm: return "防误触"
            case .stylus: return "触控笔"
            case .interface: return "界面"
            case .drawing: return "文档编辑"
            case .recognition: return "手写识别"
            case .workspaces: return "工作台"
            case .backup: return "自动备份"
            case .about: return "关于"
            }
        }
        var systemImage: String {
            switch self {
            case .general: return "gearshape"
            case .palm: return "hand.raised"
            case .stylus: return "pencil.tip"
            case .interface: return "rectangle.3.group"
            case .drawing: return "scribble.variable"
            case .recognition: return "text.viewfinder"
            case .workspaces: return "square.grid.2x2"
            case .backup: return "icloud.and.arrow.up"
            case .about: return "info.circle"
            }
        }
    }

    private func matches(_ category: Category) -> Bool {
        let words: String
        switch category {
        case .general: words = "通用 纸张 模板 日记 回收站 录音 转录 搜索 同步 云端 历史"
        case .palm: words = "防误触 手掌 左手 手势 双击 三指 输入 手指"
        case .stylus: words = "触控笔 双击 捏合 橡皮擦"
        case .interface: words = "界面 主题 深色 外观 图标 笔栏 常用栏 标签栏 文件栏"
        case .drawing: words = "文档编辑 绘图 平滑 修整 荧光笔 拉直 形状 套索 图片 导入 分辨率"
        case .recognition: words = "手写识别 文字 语言 索引 OCR"
        case .workspaces: words = "工作台 工作区 工具 顶栏 页面栏 文本栏 全屏 底栏 调色 文件夹"
        case .backup: words = "自动备份 恢复 还原 导出 PDF 图层 子页"
        case .about: words = "关于 版本 帮助 致谢"
        }
        return search.split(whereSeparator: { $0.isWhitespace }).allSatisfy { words.localizedCaseInsensitiveContains(String($0)) }
    }

    private var categories: [Category] { Category.allCases.filter { matches($0) } }

    private var categoryList: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(categories) { item in
                    Button { selected = item } label: {
                        HStack(spacing: 8) {
                            Image(systemName: item.systemImage).frame(width: 23)
                            Text(item.title).font(.subheadline).multilineTextAlignment(.leading)
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 9).frame(minHeight: 46)
                        .background(selected == item ? Color.accentColor.opacity(0.14) : .clear,
                                    in: RoundedRectangle(cornerRadius: 9))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("settings.category.\(item.rawValue)")
                    .accessibilityAddTraits(selected == item ? .isSelected : [])
                }
            }.padding(8)
        }
    }

    private var detail: some View {
        VStack(spacing: 0) {
            if categories.isEmpty {
                Spacer()
                Text("没有找到相关设置").foregroundStyle(Color.textSecondary)
                Spacer()
            } else {
                NavigationStack {
                    categoryPage(selected)
                }.id(selected)
                Divider()
                Picker("设置范围", selection: $advanced) {
                    Text("基本").tag(false)
                    Text("一切").tag(true)
                }.pickerStyle(.segmented).frame(maxWidth: 210).padding(9)
            }
        }.frame(maxWidth: .infinity)
    }

    var body: some View {
        GeometryReader { proxy in
            VStack(spacing: 0) {
                HStack {
                    Button("完成") { dismiss() }.accessibilityIdentifier("settings.done")
                    if proxy.size.width < 540 {
                        Menu {
                            ForEach(categories) { item in Button(item.title) { selected = item } }
                        } label: { Label(selected.title, systemImage: "list.bullet") }
                    }
                    TextField("搜索设置", text: $search).textFieldStyle(.roundedBorder)
                        .accessibilityIdentifier("settings.search")
                    if !search.isEmpty { Button("清除") { search = "" } }
                }.padding(12)
                Divider()
                HStack(spacing: 0) {
                    if proxy.size.width >= 540 {
                        categoryList.frame(width: min(200, proxy.size.width * 0.29))
                        Divider()
                    }
                    detail
                }
            }.background(Color.surface)
        }
        .legacyOnChange(of: search) { _, _ in
            if !matches(selected), let first = categories.first { selected = first }
        }
        .tint(Color.accentColor)
        .sheet(item: $sharedBackup) { file in ShareSheet(items: [file.url]).presentationCornerRadius(Radius.sheet).appModels() }
        // The backup is kept to share again while Settings is open.
        .onDisappear {
            backingUp?.cancel()
            if let lastBackup { ExportFolder.discard([lastBackup]) }
        }
        .owlFilePicker(isPresented: $choosingBackup, allowedContentTypes: LibraryBackup.importContentTypes) { result in
            if case .success(let url) = result { restore(url) }
        }
        .notice("备份", message: $backupMessage)
    }

    @ViewBuilder
    private func categoryPage(_ category: Category) -> some View {
        VStack(alignment: .leading, spacing: Space.x8) {
            switch category {
            case .general:
                paperSection
                recordingsSection
                journalSection
                if advanced || !search.isEmpty { historySection }
                trashSection
                searchSection
                syncSection
            case .palm:
                inputSection
                if !Device.isMac { fingerSection }
            case .stylus:
                stylusSection
            case .interface:
                appearanceSection
                SettingsSection("编辑器") {
                    Toggle("显示文档标签栏", isOn: $tabs).settingsRow()
                    Toggle("显示常用栏", isOn: $favorites).settingsRow()
                }
                if advanced || !search.isEmpty { penTraySection }
                if (advanced || !search.isEmpty) && UIApplication.shared.supportsAlternateIcons {
                    SettingsSection("App Icon") { AppIconPicker().settingsRow() }
                }
            case .drawing:
                drawingSection
                SettingsSection("导入图片", note: "按长边限制像素数，小图保留原尺寸。只影响之后导入的图片。") {
                    Picker("最大分辨率", selection: $resolution) {
                        ForEach([512, 1024, 1536, 2048, 3072, 4096], id: \.self) { pixels in
                            Text("\(pixels) 像素").tag(pixels)
                        }
                    }.pickerStyle(.menu).settingsRow()
                }
            case .recognition:
                SettingsSection("手写识别", note: "使用设备上的文字识别功能。系统不支持所选语言时自动检测。") {
                    Picker("识别语言", selection: $recognitionLanguage) {
                        ForEach(OwlRecognition.languages, id: \.code) { option in
                            Text(option.title).tag(option.code)
                        }
                    }.pickerStyle(.menu).settingsRow()
                }
                searchSection
            case .workspaces:
                workspaceSection
            case .backup:
                backupSection
            case .about:
                aboutSection
            }
        }
        .settingsPage(category.title)
        .toggleStyle(.owlLuna)
        .navigationBarTitleDisplayMode(.inline)
    }

    private var appearanceSection: some View {
        SettingsSection("Appearance", note: Device.isMac
            ? "“System” follows the Mac's Light or Dark appearance. With Keep Paper Light on, pages, paper colours and templates stay light in Dark Mode, and ink looks as it does on light paper. A PDF, a photo and everything you export keep their own colours."
            : "“System” follows the iPad's Light or Dark appearance. With Keep Paper Light on, pages, paper colours and templates stay light in Dark Mode, and ink looks as it does on light paper. A PDF, a photo and everything you export keep their own colours.") {
            OwlLunaSegmentedPicker("Appearance", selection: $appearance, options: AppAppearance.allCases,
                                   identifier: { "settings.appearance.\($0.rawValue)" }) { Text($0.displayName) }
                .accessibilityIdentifier("settings.appearance")
                .padding(.vertical, Space.x2)
                .settingsRow()
            Toggle("Keep Paper Light", isOn: Binding(get: { !darkPaper }, set: { darkPaper = !$0 }))
                .accessibilityIdentifier("settings.appearance.paperLight")
                .settingsRow()
        }
    }

    /// An iPhone that has never had a Pencil on it draws with a finger, so there is nothing to choose.
    private var inputSection: some View {
        SettingsSection("Input", note: !hasPencil
                        ? "With Left-Handed on, the page ribbon, the zoom window's buttons and the panels beside the page are on the left."
                        : "“System Setting” follows Settings › Apple Pencil › Only Draw with Apple Pencil. With Left-Handed on, the page ribbon, the zoom window's buttons and the panels beside the page are on the left.") {
            if hasPencil {
                VStack(alignment: .leading, spacing: Space.x2) {
                    Text("Draw With")
                    OwlLunaSegmentedPicker("Draw With", selection: $drawingInput, options: DrawingInput.allCases) { Text($0.displayName) }
                }
                .padding(.vertical, Space.x2)
                .settingsRow()
            }
            Toggle("Left-Handed", isOn: $leftHanded)
                .accessibilityIdentifier("settings.input.leftHanded")
                .settingsRow()
        }
    }

    /// Workspaces (A05): tool set, gestures and bar layout per scene
    /// （上课/绘图/阅读 or custom), switched as one. The main workspace
    /// always exists; hiding a tool never deletes page content.
    private var workspaceSection: some View {
        SettingsSection("工作区", note: "每个工作区保存一套工具集、手势和栏布局，点名称整套切换。主工作区始终存在、不可删；隐藏工具（例如表格）不会删页面里已有的内容。") {
            NavigationLink {
                OwlWorkspacesView()
            } label: {
                HStack(spacing: Space.x3) {
                    Label("工作区", systemImage: "square.grid.2x2")
                    Spacer(minLength: 0)
                    Text(workspaces.current.name).foregroundStyle(Color.textSecondary)
                    SettingsRowGlyph(systemName: "chevron.forward")
                }
            }
            .buttonStyle(.settingsRow)
            .accessibilityIdentifier("settings.workspaces")
        }
    }

    private var penTraySection: some View {
        SettingsSection("Pen Tray") {
            SettingsActionRow(title: "Reset Pen Tray…", systemImage: "arrow.counterclockwise", role: .destructive) { confirmingPenReset = true }
                .disabled(toolbox.shelf.isAsItStarted)
                .accessibilityIdentifier("settings.pens.reset")
                .notice(String(localized: "Reset the pen tray?"), isPresented: $confirmingPenReset,
                        message: (String(localized: "It goes back to the four it started with: a black, a blue and a red pen and a yellow highlighter. Pens you added or changed are taken off it."))) {
                    OwlAction("取消", role: .cancel) {}
                    OwlAction("重置笔栏", role: .destructive) { toolbox.resetPens() }
                }
        }
    }

    private var recordingsSection: some View {
        let chosen = transcriptLanguage.isEmpty ? nil : Locale(identifier: transcriptLanguage)
        return SettingsSection("Recordings", note: Device.isMac
            ? "Recordings are transcribed on this Mac, in this language unless you pick another for one. Only the languages this Mac can transcribe without sending a recording away are listed."
            : "Recordings are transcribed on this iPad, in this language unless you pick another for one. Only the languages this iPad can transcribe without sending a recording away are listed.") {
            SettingsChoiceRow(title: "Transcription Language", value: chosen.map(Transcription.name(of:)) ?? (Device.isMac
                ? String(localized: "Same as Mac")
                : String(localized: "Same as iPad")),
                              selection: $transcriptLanguage) {
                LegacyPanelSection { (Device.isMac ? Text("Same as Mac") : Text("Same as iPad")).owlLunaTag("") }
                if !transcriptLanguages.isEmpty {
                    LegacyPanelSection {
                        ForEach(transcriptLanguages, id: \.identifier) { Text(Transcription.name(of: $0)).owlLunaTag($0.identifier(.bcp47)) }
                    }
                }
            }
            .accessibilityIdentifier("settings.transcription.language")
        }
        .task { transcriptLanguages = await Task.detached(priority: .userInitiated) { Transcription.onDeviceLanguages() }.value }
    }

    private var trashSection: some View {
        SettingsSection("Recently Deleted", note: "Notebooks in Recently Deleted are deleted for good once they have been there this long. Each device keeps to its own setting: with iCloud sync on, a notebook whose time runs out here stays on another device set to keep it longer, until its time there runs out too.") {
            VStack(alignment: .leading, spacing: Space.x2) {
                Text("Keep Deleted Notebooks For")
                OwlLunaSegmentedPicker("Keep Deleted Notebooks For", selection: $trashLength, options: TrashLength.allCases,
                                       identifier: { "settings.trash.\($0.days)" }) { Text($0.displayName) }
                    .accessibilityIdentifier("settings.trash.length")
            }
            .padding(.vertical, Space.x2)
            .settingsRow()
            .legacyOnChange(of: trashLength) { _, _ in
                if let app { Task { await app.trash.lengthChanged() } }
            }
        }
    }

    /// 绘图（ZoomNotes Drawing）：平滑修整、形状拉直、圈选与涂抹擦除，
    /// 自原 Apple Pencil 区拆出，开关与存储键不变。
    private var drawingSection: some View {
        SettingsSection("绘图", note: "Draw a line, arrow, circle, rectangle or triangle and hold still before lifting to straighten it, or draw a loop round ink and hold still to select it. When Scribble to Erase is enabled, scribble back and forth over ink with a pen to erase it; Undo brings it back. A highlighter drawn along a line of a PDF's text is laid straight over that line.") {
            if advanced || !search.isEmpty {
                Toggle("抬笔后修整原生笔迹", isOn: $allowLiftSmoothing).settingsRow()
                if allowLiftSmoothing { LineSmoothnessSetting(level: $lineSmoothness) }
            }
            Toggle("Straighten Shapes", isOn: $snapsShapes).settingsRow()
            Toggle("Snap Highlighter to PDF Text", isOn: $snapsHighlighter).settingsRow()
            Toggle("Circle and Hold to Select", isOn: $circleSelects)
                .accessibilityIdentifier("settings.pencil.circle")
                .settingsRow()
            Toggle("Scribble to Erase", isOn: $scribbleErases)
                .accessibilityIdentifier("settings.pencil.scribble")
                .settingsRow()
            if scribbleErases { ScribbleSensitivitySetting(level: $scribbleSensitivity) }
        }
    }

    /// 触控笔（ZoomNotes Stylus，9.5.0 p.128–129）：Apple Pencil 双击/捏合动作，
    /// “System Setting” 跟随系统设置；无 Pencil 时只说明、不自创开关。
    @ViewBuilder
    private var stylusSection: some View {
        if hasPencil {
            SettingsSection("Apple Pencil", note: "For Double-Tap and Squeeze, “System Setting” follows Settings › Apple Pencil.") {
                SettingsChoiceRow(title: "Double-Tap", value: pencilDoubleTap.displayName, selection: $pencilDoubleTap) {
                    ForEach(GestureAction.pencilChoices) { Text($0.displayName).owlLunaTag($0) }
                }
                .accessibilityIdentifier("settings.pencil.doubleTap")
                if #available(iOS 17.5, *) {
                    SettingsChoiceRow(title: "Squeeze", value: pencilSqueeze.displayName, selection: $pencilSqueeze) {
                        ForEach(GestureAction.pencilChoices) { Text($0.displayName).owlLunaTag($0) }
                    }
                    .accessibilityIdentifier("settings.pencil.squeeze")
                }
                Text("系统不向 App 提供笔身三击。双击设置不受影响。")
                    .font(.footnote)
                    .foregroundStyle(Color.textSecondary)
                    .settingsRow()
            }
        } else {
            SettingsSection("触控笔", note: "未检测到 Apple Pencil。连接并用笔书写一次后，这里会出现双击等笔身动作设置；手指手势在「防误触」分类里。") {
                Text("暂无可设置的触控笔")
                    .foregroundStyle(Color.textSecondary)
                    .settingsRow()
            }
        }
    }

    /// Where fingers draw, a double-tap would draw two dots first, so it is only offered where a Pencil draws.
    private var fingerSection: some View {
        SettingsSection("Finger Gestures", note: hasPencil
                        ? "Tap with two or three fingers anywhere on the pages. Double-Tap works with one finger on bare paper, while only Apple Pencil draws. With Tap Status Bar to Scroll to Top on, a tap on the strip with the clock scrolls the pages back to the top."
                        : "Tap with two or three fingers anywhere on the pages. With Tap Status Bar to Scroll to Top on, a tap on the strip with the clock scrolls the pages back to the top.") {
            SettingsChoiceRow(title: "单指双击空白处", value: fingerDoubleTap.fingerName, selection: $fingerDoubleTap) {
                ForEach(GestureAction.fingerChoices) { Text($0.fingerName).owlLunaTag($0) }
            }
            .accessibilityIdentifier("settings.fingers.doubleTap")
            Text("整页回正只调整视野。开启手指书写时，请用页面设置里的整页回正，也可以将双指轻点设为整页回正。")
                .font(.footnote).foregroundStyle(Color.textSecondary)
            SettingsChoiceRow(title: "Two-Finger Tap", value: twoFingerTap.fingerName, selection: $twoFingerTap) {
                ForEach(GestureAction.fingerChoices) { Text($0.fingerName).owlLunaTag($0) }
            }
            .accessibilityIdentifier("settings.fingers.twoFingerTap")
            SettingsChoiceRow(title: "双指双击", value: twoFingerDoubleTap.fingerName, selection: $twoFingerDoubleTap) {
                ForEach(GestureAction.fingerChoices) { Text($0.fingerName).owlLunaTag($0) }
            }
            .accessibilityIdentifier("settings.fingers.twoFingerDoubleTap")
            SettingsChoiceRow(title: "Three-Finger Tap", value: threeFingerTap.fingerName, selection: $threeFingerTap) {
                ForEach(GestureAction.fingerChoices) { Text($0.fingerName).owlLunaTag($0) }
            }
            .accessibilityIdentifier("settings.fingers.threeFingerTap")
            Toggle("Tap Status Bar to Scroll to Top", isOn: $topTapScrolls)
                .accessibilityIdentifier("settings.fingers.topTap")
                .settingsRow()
        }
    }

    private var paperSection: some View {
        SettingsSection("New Notebooks") {
            SettingsChoiceRow(title: "Template", value: ownPaperName ?? template.displayName,
                              selection: Binding(get: { template }, set: { template = $0; ownPaper = "" })) {
                ForEach(PaperFamily.allCases) { family in
                    LegacyPanelSection(family.displayName) {
                        ForEach(family.templates) { Text($0.displayName).owlLunaTag($0) }
                    }
                }
            }
            .task(id: ownPaper) {
                let id = ownPaper, root = store.root
                ownPaperName = id.isEmpty ? nil : await Task.detached(priority: .userInitiated) { PaperShelf.paper(id, in: root)?.name }.value
            }
            SettingsChoiceRow(title: "Paper Colour", value: color.displayName, selection: $color) {
                ForEach(PaperColor.allCases) { Text($0.displayName).owlLunaTag($0) }
            }
            SettingsChoiceRow(title: "Page Size", value: size.displayName, selection: $size) {
                ForEach(PageSize.allCases) { Text($0.displayName).owlLunaTag($0) }
            }
        }
    }

    private var journalSection: some View {
        let journal = journalID.isEmpty ? nil : store.dailyJournal
        return SettingsSection("Daily Journal", note: Device.isMac
            ? "Right-click a notebook, then choose Use as Daily Journal. Press ⌘T in the library to open today's page. With Print Today's Events on, each new day's page starts with that day's events from your calendar, as text you can move or delete. They are read on this Mac."
            : "Touch and hold a notebook, then choose Use as Daily Journal. Press ⌘T in the library to open today's page. With Print Today's Events on, each new day's page starts with that day's events from your calendar, as text you can move or delete. They are read on this iPad.") {
            SettingsValueRow(title: "Journal", value: journal?.title ?? String(localized: "None"))
            Toggle("Show On This Day", isOn: $showsOnThisDay).settingsRow()
            Toggle("Print Today's Events", isOn: Binding(get: { printsAgenda }, set: setPrintsAgenda))
                .accessibilityIdentifier("settings.journal.agenda")
                .settingsRow()
            if journal != nil {
                SettingsActionRow(title: "Stop Using Daily Journal", systemImage: "calendar.badge.minus") { store.setDailyJournal(nil) }
            }
        }
        .notice("日历", message: $agendaMessage)
    }

    private var historySection: some View {
        SettingsSection("Writing History", note: "OwlLuna keeps a list of the days you wrote and which pages, and the days you studied flashcards and how many. It is not synced, but it is part of every backup you make.") {
            Toggle("Keep Writing History", isOn: Binding(get: { activity.isEnabled }, set: { activity.isEnabled = $0 })).settingsRow()
            SettingsActionRow(title: "Clear Writing History…", systemImage: "trash", role: .destructive) { confirmingHistoryClear = true }
                .disabled(!activity.hasRecord)
                .notice(String(localized: "Clear your writing history?"), isPresented: $confirmingHistoryClear,
                        message: (String(localized: "The week strip and calendar start afresh. Your notebooks and pages aren't affected."))) {
                    OwlAction("取消", role: .cancel) {}
                    OwlAction("清除书写记录", role: .destructive) { Task { await activity.clear() } }
                }
        }
    }

    private var searchSection: some View {
        SettingsSection("Search", note: Device.isMac
            ? "Notebooks can be found with Spotlight by their title or by the words in them. That index is kept by macOS on this Mac. Locked notebooks are never in it."
            : "Notebooks can be found from the Home Screen by their title or by the words in them. That index is kept by iPadOS on this iPad. Locked notebooks are never in it.") {
            Toggle("Find Notebooks in Spotlight", isOn: $showsInSpotlight)
                .accessibilityIdentifier("settings.spotlight")
                .settingsRow()
                .legacyOnChange(of: showsInSpotlight) { _, _ in
                    if let app { app.spotlight.schedule(app.library, after: .zero) }
                }
        }
    }

    @ViewBuilder
    private var syncSection: some View {
        if let sync = app?.sync {
            SettingsSection("iCloud", note: Device.isMac
                ? "Each notebook is copied whole to your private iCloud storage and from there to your other devices, with your folders, smart shelves, stickers and pens. A notebook open here is sent a few seconds after you stop writing, and one open on another device then shows the newer version, unless it has changes of its own. If one was changed on two devices before they could sync, the newer version is kept and the older is saved beside it as a conflicted copy. Writing history is not synced. Turning sync off leaves the copy in iCloud. To remove it, turn sync off on every device, then delete OwlLuna's data in System Settings › your name › iCloud."
                : "Each notebook is copied whole to your private iCloud storage and from there to your other devices, with your folders, smart shelves, stickers and pens. A notebook open here is sent a few seconds after you stop writing, and one open on another device then shows the newer version, unless it has changes of its own. If one was changed on two devices before they could sync, the newer version is kept and the older is saved beside it as a conflicted copy. Writing history is not synced. Turning sync off leaves the copy in iCloud. To remove it, turn sync off on every device, then delete OwlLuna's data in Settings › your name › iCloud.") {
                Toggle("Sync with iCloud", isOn: Binding(get: { sync.isEnabled }, set: { sync.isEnabled = $0 }))
                    .accessibilityIdentifier("settings.sync.toggle")
                    .settingsRow()
                if case .unavailable(let reason) = sync.availability {
                    Text(reason).syncStatusRow("settings.sync.unavailable")
                } else if sync.question == .accountChanged {
                    Text(SyncQuestion.accountChangedMessage).syncStatusRow("settings.sync.account")
                    SettingsActionRow(title: "Sync with This Account", systemImage: "arrow.triangle.2.circlepath") {
                        Task { await sync.answer(true) }
                    }
                    .accessibilityIdentifier("settings.sync.account.allow")
                    SettingsActionRow(title: "Turn Off Sync", systemImage: "icloud.slash") {
                        Task { await sync.answer(false) }
                    }
                    .accessibilityIdentifier("settings.sync.account.refuse")
                } else if sync.isEnabled {
                    Toggle("暂停同步（本地照常保存）", isOn: Binding(
                        get: { sync.isPaused }, set: { sync.isPaused = $0 }))
                        .accessibilityIdentifier("settings.sync.pause")
                        .settingsRow()
                    Text(sync.isPaused
                         ? "同步已暂停：本地修改照常保存，恢复后一起上传。符号库随同步一起走。"
                         : "同步状态：\(sync.isSyncing ? "同步中" : "已开启")。符号库（符号包/分类/收藏）随 iCloud 同步。")
                        .syncStatusRow("settings.sync.state")
                    SettingsActionRow(title: "Sync Now", systemImage: "arrow.triangle.2.circlepath", isBusy: sync.isSyncing) {
                        Task { await sync.syncNow() }
                    }
                    .disabled(sync.isSyncing)
                    .accessibilityIdentifier("settings.sync.now")
                    if sync.isSyncing, let progress = sync.progress, progress.total > 1 {
                        SyncTicks(title: Text("Syncing \(min(progress.done + 1, progress.total)) of \(progress.total) notebooks"), progress: progress)
                            .accessibilityIdentifier("settings.sync.progress")
                            .settingsRow()
                    }
                    if let count = sync.uploadCount {
                        SyncTicks(title: Text("Uploading \(min(count.done + 1, count.total)) of \(count.total) notebooks to iCloud"), progress: count)
                            .accessibilityIdentifier("settings.sync.uploading")
                            .settingsRow()
                    }
                    if let date = sync.lastSynced {
                        let when = SyncCenter.formatted(date)
                        // What a pass did is shown once one has finished since launch, and not beside an error.
                        if let status = sync.status, sync.lastError == nil {
                            Text("\(status). Last synced \(when).").syncStatusRow("settings.sync.status")
                        } else {
                            Text("Last synced \(when).").syncStatusRow("settings.sync.last")
                        }
                    }
                    if let error = sync.lastError {
                        Text(error).syncStatusRow("settings.sync.error", color: .tomato)
                    }
                    if let problem = sync.uploads.problem {
                        Text(problem.message).syncStatusRow("settings.sync.uploads", color: .tomato)
                    }
                    ForEach(sync.lastReport?.failed ?? [], id: \.id) { failure in
                        SyncFailureRow(failure: failure, title: store.record(failure.id)?.title)
                    }
                }
            }
        }
    }

    private func pdfOption<T>(_ key: WritableKeyPath<OwlBackupPDFSettings, T>) -> Binding<T> {
        Binding(get: { (autoBackup.pdfSettings ?? OwlBackupPDFSettings())[keyPath: key] }, set: { value in
            var settings = autoBackup.pdfSettings ?? OwlBackupPDFSettings()
            settings[keyPath: key] = value
            autoBackup.pdfSettings = settings
        })
    }

    private var pdfBackupControls: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("备份中的 PDF").font(.headline)
            Picker("页面范围", selection: pdfOption(\.fit)) {
                Text("按纸张裁切").tag(false)
                Text("适合全部内容").tag(true)
            }.pickerStyle(.segmented)
            Toggle("仅导出笔迹", isOn: pdfOption(\.inkOnly))
            Toggle("包含子页", isOn: pdfOption(\.children))
            Toggle("纸张格线", isOn: pdfOption(\.ruling))
            Toggle("显示页面标签", isOn: pdfOption(\.markers))
            Toggle("可搜索手写文字", isOn: pdfOption(\.searchable))
            Toggle("日历事件与提醒", isOn: pdfOption(\.calendar))
            Toggle("白板按网格分页", isOn: pdfOption(\.grid))
            TextField("排除的图层名称，用逗号分隔", text: pdfOption(\.exceptions)).textFieldStyle(.roundedBorder)
            Text("所有笔记中同名的图层都将排除。以上选项只影响 PDF，不改变可编辑的工程文件。")
                .font(.footnote).foregroundStyle(Color.textSecondary)
        }.padding(.vertical, 8).settingsRow()
    }

    private var backupSection: some View {
        SettingsSection("Backup", note: "A backup is one file holding your whole library: every notebook, locked or recently deleted ones included, with your folders, smart shelves, stickers and writing history. It is not encrypted, so keep it somewhere you trust. Restoring adds what is missing and never replaces a notebook: one that differs from the backup comes back beside yours as a copy.") {
            SettingsActionRow(title: "Back Up Library…", systemImage: "externaldrive", isBusy: backupWork == .backingUp && backupTicks == nil, action: backUp)
                .accessibilityIdentifier("settings.backup.create")
            if let lastBackup {
                SettingsActionRow(title: "Share the Backup Again", systemImage: "square.and.arrow.up") { shareAgain(lastBackup) }
                    .accessibilityIdentifier("settings.backup.share")
            }
            SettingsActionRow(title: "Restore from a Backup…", systemImage: "arrow.counterclockwise", isBusy: backupWork == .restoring && backupTicks == nil) {
                choosingBackup = true
            }
            .accessibilityIdentifier("settings.backup.restore")
            if let ticks = backupTicks {
                SyncTicks(title: ticks.title, progress: ticks.progress)
                    .accessibilityIdentifier("settings.backup.progress")
                    .settingsRow()
            }
            Divider().settingsRow()
            Toggle("自动备份", isOn: $autoBackup.enabled)
                .accessibilityIdentifier("settings.autoBackup.toggle")
                .settingsRow()
            if autoBackup.enabled {
                Picker("自动备份格式", selection: $autoBackup.format) {
                    Text("工程文件").tag("project")
                    Text("PDF").tag("pdf")
                    Text("工程文件和 PDF").tag("both")
                }
                .settingsRow()
                if autoBackup.format != "project" { pdfBackupControls }
                Stepper("每 \(Int(autoBackup.frequencyHours)) 小时备份一次",
                        value: $autoBackup.frequencyHours, in: 1...168, step: 1)
                    .settingsRow()
                Stepper("保留最近 \(autoBackup.keepVersions) 个版本",
                        value: $autoBackup.keepVersions, in: 1...50)
                    .settingsRow()
                Toggle("允许蜂窝网络备份", isOn: $autoBackup.allowCellular)
                    .settingsRow()
                TextField("排除的标签（逗号分隔）", text: Binding(
                    get: { autoBackup.excludedTags.joined(separator: ",") },
                    set: { autoBackup.excludedTags = $0.split(separator: ",")
                        .map { $0.trimmingCharacters(in: .whitespaces) }
                        .filter { !$0.isEmpty } }))
                    .settingsRow()
                Text("目标文件夹：\(autoBackup.targetFolder.isEmpty ? "应用内自动备份目录" : autoBackup.targetFolder)")
                    .font(.footnote).foregroundStyle(Color.textSecondary)
                    .settingsRow()
                SettingsActionRow(title: "选择目标文件夹…", systemImage: "folder") {
                    choosingAutoBackupFolder = true
                }
                SettingsActionRow(title: "立即自动备份", systemImage: "externaldrive.badge.timemachine") {
                    autoBackup.save()
                    Task { @MainActor in
                        autoBackupStatus = await store.runAutoBackupIfDue(force: true)
                        refreshAutoBackupVersions()
                    }
                }
                .accessibilityIdentifier("settings.autoBackup.runNow")
                HStack(spacing: Space.x2) {
                    Button("暂停队列") { Task { await OwlBackupQueue.shared.pause() } }
                    Button("继续队列") { Task { await OwlBackupQueue.shared.resume() } }
                    Button("重试失败") { Task { await OwlBackupQueue.shared.retryFailed() } }
                    Button("清空队列") { Task { await OwlBackupQueue.shared.clearQueue() } }
                }
                .font(.subheadline)
                .settingsRow()
                if let last = LibraryStore.autoBackupLastRun {
                    Text("上次自动备份：\(last.formatted(date: .abbreviated, time: .shortened))")
                        .font(.footnote).foregroundStyle(Color.textSecondary)
                        .settingsRow()
                }
                if let autoBackupStatus {
                    Text(autoBackupStatus).font(.footnote)
                        .foregroundStyle(Color.textSecondary).settingsRow()
                }
                ForEach(autoBackupVersions) { version in
                    HStack(spacing: Space.x2) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(version.url.lastPathComponent).font(.footnote).lineLimit(1)
                            Text("\(version.createdAt.formatted(date: .abbreviated, time: .shortened)) · \(version.bytes / 1024) KB\(version.verified ? " · 已验证" : "")")
                                .font(.caption).foregroundStyle(Color.textSecondary)
                        }
                        Spacer()
                        Button("恢复演练") {
                            Task { @MainActor in
                                let folder = LibraryStore.autoBackupFolder(config: autoBackup, root: store.root)
                                let scoped = folder.startAccessingSecurityScopedResource()
                                defer { if scoped { folder.stopAccessingSecurityScopedResource() } }
                                let check = await LibraryBackup.drill(version.url)
                                autoBackupStatus = check.summary
                                refreshAutoBackupVersions()
                            }
                        }
                        .font(.subheadline)
                    }
                    .settingsRow()
                }
            }
        }
        .disabled(backupWork != nil)
        .onAppear {
            autoBackup = OwlAutoBackupConfig.load()
            autoBackupStatus = LibraryStore.autoBackupStatus
            refreshAutoBackupVersions()
        }
        .legacyOnChange(of: autoBackup) { _, config in config.save() }
        .owlFilePicker(isPresented: $choosingAutoBackupFolder,
                      allowedContentTypes: [.folder]) { result in
            if case .success(let url) = result {
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                do {
                    autoBackup.folderBookmark = try url.bookmarkData(options: .minimalBookmark,
                        includingResourceValuesForKeys: nil, relativeTo: nil)
                } catch {
                    backupMessage = "无法保留此文件夹的访问权限，请重新选择。"
                    return
                }
                autoBackup.targetFolder = url.path(percentEncoded: false)
                autoBackup.save()
                refreshAutoBackupVersions()
            }
        }
    }

    private func refreshAutoBackupVersions() {
        let folder = LibraryStore.autoBackupFolder(config: autoBackup, root: store.root)
        let scoped = folder.startAccessingSecurityScopedResource()
        defer { if scoped { folder.stopAccessingSecurityScopedResource() } }
        autoBackupVersions = LibraryBackup.versions(in: folder)
    }

    private var aboutSection: some View {
        SettingsSection("About") {
            Colophon(author: author)
            SettingsLinkRow(title: "Privacy Policy", systemImage: "hand.raised",
                            destination: website.appending(path: "privacy", directoryHint: .isDirectory))
                .accessibilityIdentifier("settings.about.privacy")
            SettingsLinkRow(title: "Support", systemImage: "lifepreserver",
                            destination: website.appending(path: "support", directoryHint: .isDirectory))
                .accessibilityIdentifier("settings.about.support")
            SettingsLinkRow(title: "Source Code on GitHub", systemImage: "chevron.left.forwardslash.chevron.right", destination: repository)
            SettingsLinkRow(title: "Report a Problem or Request a Feature", systemImage: "exclamationmark.bubble",
                            destination: repository.appendingPathComponent("issues"))
            SettingsLinkRow(title: "MIT License", systemImage: "doc.text", destination: repository.appendingPathComponent("blob/main/LICENSE"))
            NavigationLink {
                AcknowledgementsView()
            } label: {
                HStack(spacing: Space.x3) {
                    Label("Acknowledgements", systemImage: "text.book.closed")
                    Spacer(minLength: 0)
                    SettingsRowGlyph(systemName: "chevron.forward")
                }
            }
            .buttonStyle(.settingsRow)
        }
    }

    /// Turning it on asks for the calendar there and then, so a new day's page never has to.
    private func setPrintsAgenda(_ on: Bool) {
        printsAgenda = on
        guard on else { return }
        Task {
            do {
                _ = try await Agenda.calendar.events(on: .now, calendar: .current)
            } catch {
                printsAgenda = false
                agendaMessage = error.localizedDescription
            }
        }
    }

    /// The words and ticks for a backup or a restore under way, once it is known to hold several notebooks.
    private var backupTicks: (title: Text, progress: SyncProgress)? {
        guard backupWork != nil, let progress = backupProgress, progress.total > 1 else { return nil }
        let count = min(progress.done + 1, progress.total), whole = SyncProgress(done: progress.total, total: progress.total)
        switch progress.step {
        case .writing: return (Text("Backing up \(count) of \(progress.total) notebooks"), SyncProgress(done: progress.done, total: progress.total))
        case .checking: return (Text("Checking the backup"), whole)
        case .unpacking: return (Text("Restoring \(count) of \(progress.total) notebooks"), SyncProgress(done: progress.done, total: progress.total))
        case .adding, .reading: return (Text("Adding the notebooks to your library"), whole)
        }
    }

    /// Takes each report to the screen, in the order they were made.
    private var showingProgress: LibraryBackup.Report {
        let shown = $backupProgress
        return { step in DispatchQueue.main.async { shown.wrappedValue = step } }
    }

    private func backUp() {
        backupWork = .backingUp
        backupProgress = nil
        let progress = showingProgress
        backingUp = Task {
            defer { backupWork = nil }
            do {
                guard let url = try await store.backupToShare(progress: progress) else { return }
                guard !Task.isCancelled else { return ExportFolder.discard([url]) }
                if let lastBackup { ExportFolder.discard([lastBackup]) }
                lastBackup = url
                sharedBackup = SharedFile(url: url)
            } catch {
                backupMessage = error.localizedDescription
            }
        }
    }

    private func shareAgain(_ made: URL) {
        Task {
            do {
                if let url = try await store.backupToShare(made) { sharedBackup = SharedFile(url: url) }
            } catch {
                backupMessage = error.localizedDescription
            }
        }
    }

    private func restore(_ url: URL) {
        backupWork = .restoring
        backupProgress = nil
        let progress = showingProgress
        Task {
            defer { backupWork = nil }
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            do {
                let summary = try await store.restoreBackup(from: url, progress: progress)
                await activity.load()
                await AppModel.shared.flashcards.load()
                backupMessage = summary.message
            } catch {
                backupMessage = error.localizedDescription
            }
        }
    }
}

/// The book's last page: the mark, the name, what it costs and who made it.
private struct Colophon: View {
    let author: URL

    private var version: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "–" }

    var body: some View {
        VStack(spacing: Space.x3) {
            OwlLunaMark()
                .frame(width: 72, height: 72)
                .accessibilityLabel("OwlLuna")
                .accessibilityAddTraits(.isImage)
            VStack(spacing: Space.x1) {
                Text(verbatim: "OwlLuna").displayFont(28, relativeTo: .title)
                Text("Version \(version)").metaStyle()
            }
            .accessibilityElement(children: .combine)
            (Device.isMac
                ? Text("OwlLuna is free and open source. No ads, no subscriptions, no tracking. Your notes stay on your Mac, and in your own iCloud if you turn sync on.")
                : Text("OwlLuna is free and open source. No ads, no subscriptions, no tracking. Your notes stay on your iPad, and in your own iCloud if you turn sync on."))
                .font(.subheadline)
                .foregroundStyle(Color.textSecondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            Link(destination: author) {
                HStack(spacing: Space.x1) {
                    Text("Built by \(Text(verbatim: "Owais Khan").fontWeight(.semibold).foregroundStyle(Color.accentColor))")
                    Image(systemName: "arrow.up.right")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(Color.accentColor)
                        .accessibilityHidden(true)
                }
                .font(.subheadline)
                .foregroundStyle(Color.ink)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .hoverEffect(.highlight)
            .accessibilityIdentifier("settings.about.author")
        }
        .frame(maxWidth: 440)
        .frame(maxWidth: .infinity)
        .padding(.horizontal, Space.x5)
        .padding(.top, Space.x6)
        .padding(.bottom, Space.x3)
    }
}

struct AcknowledgementsView: View {
    private struct Entry: Identifiable {
        let id: String
        let name: String
        let use: String
        let license: String
    }

    private var entries: [Entry] {
        [("Fraunces", String(localized: "Library headings, cloth labels and empty states"), "OFL-Fraunces"),
         ("Bricolage Grotesque", String(localized: "Print cover titles"), "OFL-BricolageGrotesque"),
         ("Archivo", String(localized: "The opening screen"), "OFL-Archivo")].map { name, use, file in
            let url = Bundle.main.url(forResource: file, withExtension: "txt")
            return Entry(id: file, name: name, use: use, license: url.flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? "")
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.x8) {
            ForEach(entries) { entry in
                SettingsSection(title: Text(verbatim: entry.name)) {
                    Text(entry.use).foregroundStyle(Color.textSecondary).settingsRow()
                    DisclosureGroup("SIL Open Font License 1.1") {
                        Text(entry.license)
                            .font(.footnote.monospaced())
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.top, Space.x2)
                    }
                    .settingsRow()
                }
            }
        }
        .settingsPage("Acknowledgements")
    }
}

private extension View {
    /// A page of Settings: one column no wider than a page, scrolled on paper under a bar the paper's colour.
    func settingsPage(_ title: LocalizedStringKey) -> some View {
        ScrollView {
            self.frame(maxWidth: 640)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, Space.x5)
                .padding(.top, Space.x4)
                .padding(.bottom, Space.x10)
        }
        .foregroundStyle(Color.ink)
        .background(Color.paper)
        .navigationTitle(title)
        .barGround(.paper)
    }
}

@MainActor private extension Text {
    func syncStatusRow(_ identifier: String, color: Color = .textSecondary) -> some View {
        font(.subheadline).foregroundStyle(color).accessibilityIdentifier(identifier).settingsRow()
    }
}

/// A notebook the last sync couldn't copy, and why.
struct SyncFailureRow: View {
    let failure: SyncFailure
    let title: String?

    var body: some View {
        HStack(spacing: Space.x3) {
            Image(systemName: "exclamationmark.triangle").rowTile(tint: .tomato)
            VStack(alignment: .leading, spacing: 2) {
                Text("\(title ?? String(localized: "A notebook from iCloud")) didn't sync")
                Text(failure.reason.message).font(.subheadline).foregroundStyle(Color.textSecondary)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .settingsRow()
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("settings.sync.failed")
    }
}
