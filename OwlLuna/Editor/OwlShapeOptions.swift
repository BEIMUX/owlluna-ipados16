import SwiftUI
import EventKit

struct OwlCornerControls: View {
    @ObservedObject var session: EditorSession
    let spec: OwlShapeSpec
    @State private var index = -1

    private var labels: [String] {
        spec.kind == .diamond ? ["上", "右", "下", "左"] : ["左上", "右上", "右下", "左下"]
    }

    private var radius: Binding<Double> {
        Binding(get: { Double(spec.profile.radius(index, base: spec.cornerRadius)) }, set: { value in
            session.updateSelectedShape {
                if index < 0 { $0.cornerRadius = CGFloat(value); $0.profile.corners.removeAll() }
                else { $0.profile.corners[index] = value }
            }
        })
    }

    var body: some View {
        if spec.kind == .rectangle {
            Picker("形状", selection: Binding(get: { spec.profile.form }, set: { form in
                session.updateSelectedShape { $0.profile.form = form }
            })) {
                ForEach(OwlShapeProfile.Form.allCases, id: \.self) { Text($0.title).tag($0) }
            }.pickerStyle(.segmented)
            if spec.profile.form != .regular {
                HStack {
                    Text("倾斜")
                    Slider(value: Binding(get: { spec.profile.slant }, set: { value in
                        session.updateSelectedShape { $0.profile.slant = value }
                    }), in: -0.45...0.45, step: 0.01)
                }
            }
        }
        HStack {
            let cells = spec.kind == .diamond ? [-2,0,-2,3,-1,1,-2,2,-2] : [0,-2,1,-2,-1,-2,3,-2,2]
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(44), spacing: 1), count: 3), spacing: 1) {
                ForEach(0..<9, id: \.self) { slot in
                    corner(cells[slot])
                }
            }.frame(width: 134)
            VStack(alignment: .leading) {
                Text(index < 0 ? "全部圆角" : "\(labels[index])角")
                Slider(value: radius, in: 0...400, step: 1)
                Stepper("半径 \(Int(radius.wrappedValue))", value: radius, in: 0...400)
            }
        }.font(.subheadline)
    }

    @ViewBuilder private func corner(_ i: Int) -> some View {
        if i == -2 { Color.clear.frame(height: 44) }
        else {
            Button { index = i } label: {
                Text(i < 0 ? "全部" : "\(Int(spec.profile.radius(i, base: spec.cornerRadius)))")
                    .frame(width: 44, height: 44).contentShape(Rectangle())
                    .foregroundStyle(i == index ? Color.white : Color.ink)
                    .background(i == index ? Color.accentColor : Color.well, in: RoundedRectangle(cornerRadius: 8))
            }.buttonStyle(.plain).accessibilityLabel(i < 0 ? "全部圆角" : labels[i] + "角")
        }
    }
}

struct OwlScheduleControls: View {
    @ObservedObject var session: EditorSession
    let spec: OwlShapeSpec
    @State private var sources: [String:String] = [:]
    @State private var message = ""
    @State private var pending = false

    private func update(_ change: (inout OwlShapeSchedule) -> Void) {
        session.updateSelectedShape { shape in
            guard var value = shape.schedule else { return }
            change(&value)
            shape.schedule = value
        }
    }

    private func link(_ reminders: Bool) {
        guard let id = session.selectedItem?.id else { return }
        pending = true
        Task { @MainActor in
            defer { pending = false }
            let kind: OwlLocalEvent.Kind = reminders ? .reminder : .event
            guard await OwlEventPermissions.recheck(for: kind),
                  OwlScheduleReader.allowed(reminders) else {
                message = "请在系统设置中允许读取所选日程。"
                return
            }
            guard session.selectedItem?.id == id else { return }
            var value = session.selectedItem?.shape?.schedule ?? OwlShapeSchedule()
            value.id = UUID()
            if value.reminders != reminders { value.calendarID = nil }
            value.reminders = reminders
            OwlScheduleReader.enable(value)
            session.updateSelectedShape {
                $0.windowKind = nil
                $0.windowPageID = nil
                $0.windowPreview = []
                $0.throughWrite = false
                $0.schedule = value
            }
            loadSources(value)
            message = ""
        }
    }

    private func loadSources(_ value: OwlShapeSchedule) {
        guard OwlScheduleReader.allowed(value.reminders) else { sources = [:]; return }
        let calendars = value.reminders ? OwlEventPermissions.reminderLists() : OwlEventPermissions.calendars()
        sources = [:]
        for calendar in calendars { sources[calendar.calendarIdentifier] = calendar.title }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("动态日程").font(.headline)
            HStack {
                Button { link(false) } label: { sourceLabel("关联日历") }
                Button { link(true) } label: { sourceLabel("关联提醒事项") }
                if spec.schedule != nil {
                    Button(role: .destructive) {
                        session.updateSelectedShape { $0.schedule = nil }
                    } label: { sourceLabel("解除关联") }
                }
            }.disabled(pending)
            if let value = spec.schedule {
                options(value).task(id: value.reminders) { loadSources(value) }
            }
            if !message.isEmpty { Text(message).foregroundStyle(.red) }
            Text("仅在本机显示，不导出日程内容。关联日程会替换形状中的页面窗口。")
                .font(.footnote).foregroundStyle(Color.textSecondary)
        }.font(.subheadline)
    }

    private func sourceLabel(_ text: String) -> some View {
        Text(text).frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
    }

    private func options(_ value: OwlShapeSchedule) -> some View {
        VStack(alignment: .leading) {
            Menu {
                Button("全部") { update { $0.calendarID = nil } }
                ForEach(sources.keys.sorted(), id: \.self) { id in
                    Button(sources[id] ?? "") { update { $0.calendarID = id } }
                }
            } label: {
                let source = value.calendarID.map { sources[$0] ?? "来源不可用" } ?? "全部"
                Label((value.reminders ? "提醒列表 · " : "日历 · ") + source, systemImage: "calendar")
            }
            TextField("按标题或备注中的标签筛选", text: Binding(get: { value.tag }, set: { tag in
                update { $0.tag = tag }
            })).textFieldStyle(.roundedBorder)
            Picker("日期", selection: Binding(get: { value.upcoming ? 2 : value.day == nil ? 0 : 1 }, set: { option in
                update { $0.upcoming = option == 2; $0.day = option == 1 ? .now : nil }
            })) {
                Text("今天").tag(0)
                Text("指定日期").tag(1)
                Text("未来 30 天").tag(2)
            }.pickerStyle(.segmented)
            if let day = value.day {
                DatePicker("日期", selection: Binding(get: { day }, set: { date in
                    update { $0.day = date }
                }), displayedComponents: .date)
            }
        }
    }
}
