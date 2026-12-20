import SwiftUI

/// A notebook's Move to Shelf row: every shelf by its path and spine, the one it is on checked.
struct MoveToShelfMenu: View {
    let current: UUID?
    var nativeMenu = false
    let move: (FolderRecord?) -> Void
    @IndexQuery(sort: \FolderRecord.sortIndex) private var folders: [FolderRecord]

    @ViewBuilder var body: some View {
        if nativeMenu {
            Menu { rows } label: { Label("Move to Shelf", systemImage: "folder") }
        } else {
            OwlLunaMenu { rows } label: { Label("Move to Shelf", systemImage: "folder") }
        }
    }

    private func choiceIcon(_ id: UUID?, fallback: String) -> String {
        nativeMenu && current == id ? "checkmark" : fallback
    }

    @ViewBuilder private var rows: some View {
        let tree = FolderTree(folders: folders)
        Button { move(nil) } label: { Label("Not on a shelf", systemImage: choiceIcon(nil, fallback: "tray")) }
            .menuChosen(current == nil)
        ForEach(folders) { folder in
            Button { move(folder) } label: {
                if nativeMenu {
                    Label { Text(tree.path(of: folder.id)) } icon: { Image(systemName: choiceIcon(folder.id, fallback: "folder")) }
                } else {
                    Label { Text(tree.path(of: folder.id)) } icon: { SpineChip(cloth: folder.cloth, width: 12) }
                }
            }
            .menuChosen(current == folder.id)
        }
    }
}
