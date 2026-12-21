import SwiftUI

/// The layer collections as display strips at the top of the layers panel:
/// page layers one strip, master layers another, every layer chipped in its
/// strip with its eye / lock / current state readable at a glance. This is
/// display plus the same tap-to-make-current the rows below already do;
/// visibility, locking, opacity and content ownership stay with the rows
/// and `OwlLayers` — nothing here changes them.
struct OwlLayerStripsView: View {
    let layers: [OwlLayer]
    let currentID: UUID?
    let select: (OwlLayer) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Space.x2) {
            strip(name: "页面图层", members: layers.filter { !$0.isMaster })
            strip(name: "主图层", members: layers.filter(\.isMaster))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, Space.x2)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("editor.layers.strips")
    }

    private func strip(name: String, members: [OwlLayer]) -> some View {
        VStack(alignment: .leading, spacing: Space.x1) {
            HStack(spacing: Space.x2) {
                Text(name).font(.caption.weight(.semibold)).foregroundStyle(Color.ink)
                    .accessibilityAddTraits(.isHeader)
                Text("\(members.count) 层").font(.caption2).foregroundStyle(Color.textSecondary)
                Spacer(minLength: 0)
            }
            if members.isEmpty {
                Text(name == "主图层" ? "还没有主图层，点右上 Master layers 后用 + 新建。" : "没有页面图层。")
                    .font(.caption2).foregroundStyle(Color.textSecondary)
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 84), spacing: Space.x1)],
                          alignment: .leading, spacing: Space.x1) {
                    ForEach(members) { layer in
                        chip(layer)
                    }
                }
            }
        }
        .padding(Space.x2)
        .background(Color.paper, in: RoundedRectangle.plate)
        .overlay { RoundedRectangle.plate.strokeBorder(Color.hairline) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text("\(name)集合，\(members.count) 层"))
    }

    private func chip(_ layer: OwlLayer) -> some View {
        let isCurrent = layer.id == currentID
        return Button { select(layer) } label: {
            HStack(spacing: 4) {
                Image(systemName: layer.isMaster ? "square.3.layers.3d" : "square.stack.3d.up")
                    .font(.caption2)
                    .foregroundStyle(layer.isMaster ? Color.accentColor : Color.textSecondary)
                Text(layer.name).font(.caption.weight(isCurrent ? .semibold : .regular))
                    .foregroundStyle(Color.ink).lineLimit(1)
                Spacer(minLength: 0)
                Image(systemName: layer.visible ? "eye" : "eye.slash")
                    .font(.caption2)
                    .foregroundStyle(layer.visible ? Color.textSecondary : Color.accentColor)
                if layer.locked {
                    Image(systemName: "lock.fill").font(.caption2).foregroundStyle(Color.accentColor)
                }
                if isCurrent {
                    Image(systemName: "checkmark.circle.fill").font(.caption2)
                        .foregroundStyle(Color.accentColor)
                }
            }
            .padding(.horizontal, 6)
            .frame(maxWidth: .infinity, minHeight: 30)
            .background(isCurrent ? Color.well : Color.board, in: RoundedRectangle.plate)
            .overlay {
                RoundedRectangle.plate.strokeBorder(isCurrent ? Color.accentColor : Color.hairline,
                                                    lineWidth: isCurrent ? 1.5 : 1)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(layer.locked)
        .opacity(layer.locked ? 0.55 : 1)
        .accessibilityLabel(Text("图层 \(layer.name)\(layer.isMaster ? "，主图层" : "")\(layer.visible ? "" : "，已隐藏")\(layer.locked ? "，已锁定" : "")\(isCurrent ? "，当前层" : "，点按设为当前层")"))
        .accessibilityAddTraits(isCurrent ? .isSelected : [])
        .accessibilityIdentifier("editor.layers.strip.\(layer.id.uuidString)")
    }
}
