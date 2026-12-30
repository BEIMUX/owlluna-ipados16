import SwiftUI

struct ZNTextStyle: Codable, Equatable {
    var size: CGFloat = 17
    var bold = false
    var italic = false
    var underline = false
    var face = "system"
    var tint = "ink"
    var alignment = "leading"
    var assignedLayerName: String?

    static let key = "znTextStyle"
    static var current: Self {
        get {
            guard let data = UserDefaults.standard.data(forKey: key),
                  let style = try? JSONDecoder().decode(Self.self, from: data) else { return Self() }
            return style
        }
        set { UserDefaults.standard.set(try? JSONEncoder().encode(newValue), forKey: key) }
    }

    func box() -> TextBox {
        var box = TextBox(string: "")
        apply(to: &box)
        return box
    }

    func apply(to box: inout TextBox) {
        box.fontSize = min(200, max(8, size))
        box.isBold = bold
        box.isItalic = italic
        box.isUnderlined = underline
        box.face = TextBox.Face(rawValue: face) ?? .system
        box.tint = TextBox.Tint(rawValue: tint) ?? .ink
        box.alignment = TextBox.Alignment(rawValue: alignment) ?? .leading
    }

    static func capture(_ box: TextBox) -> Self {
        Self(size: box.fontSize, bold: box.isBold, italic: box.isItalic, underline: box.isUnderlined,
             face: box.face.rawValue, tint: box.tint.rawValue, alignment: box.alignment.rawValue,
             assignedLayerName: current.assignedLayerName)
    }
}

struct ZNLayerDefaults: View {
    let layers: [OwlLayer]
    @AppStorage("znAutoCreateAssignedLayer") private var automatic = false
    @AppStorage(ZNTextStyle.key) private var data = Data()
    var body: some View {
        Toggle("缺少指定图层时自动新建", isOn: $automatic)
        let style = (try? JSONDecoder().decode(ZNTextStyle.self, from: data)) ?? ZNTextStyle()
        Picker("新建文本的图层", selection: Binding(get: { style.assignedLayerName ?? "" }, set: { name in
            var value = style
            value.assignedLayerName = name.isEmpty ? nil : name
            if let encoded = try? JSONEncoder().encode(value) { data = encoded }
        })) {
            Text("跟随当前图层").tag("")
            let names = Set(layers.filter { !$0.isMaster }.map(\.name))
            if let name = style.assignedLayerName, !names.contains(name) { Text(name).tag(name) }
            ForEach(names.sorted(), id: \.self) { Text($0).tag($0) }
        }.pickerStyle(.menu)
    }
}
