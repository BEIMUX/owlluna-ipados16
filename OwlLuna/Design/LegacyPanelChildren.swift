import SwiftUI

// The old variadic root retains child identities and ForEach rows on iPadOS 16.
private struct LegacyChildrenRoot<Result: View>: _VariadicView_MultiViewRoot {
    let render: @MainActor @Sendable (_VariadicView.Children) -> Result
    @MainActor func body(children: _VariadicView.Children) -> Result { render(children) }
}

@MainActor
func legacyPanelChildren<Content: View, Result: View>(
    _ content: Content,
    @ViewBuilder render: @escaping @MainActor @Sendable (_VariadicView.Children) -> Result
) -> some View {
    _VariadicView.Tree(LegacyChildrenRoot(render: render)) { content }
}

private enum LegacyPanelBoundary: _ViewTraitKey {
    enum Mark { case row, start(Bool), end(Bool) }
    static let defaultValue = Mark.row
}

struct LegacyPanelSection<Header: View, Content: View, Footer: View>: View {
    let header: Header
    let content: Content
    let footer: Footer

    init(@ViewBuilder content: () -> Content, @ViewBuilder header: () -> Header,
         @ViewBuilder footer: () -> Footer) {
        self.header = header()
        self.content = content()
        self.footer = footer()
    }

    var body: some View {
        Group {
            // Keep headers and footers as atoms, even if their content is a Group.
            VStack(alignment: .leading, spacing: 0) { header }
                ._trait(LegacyPanelBoundary.self, .start(Header.self != EmptyView.self))
            content
            VStack(alignment: .leading, spacing: 0) { footer }
                ._trait(LegacyPanelBoundary.self, .end(Footer.self != EmptyView.self))
        }
    }
}

extension LegacyPanelSection where Footer == EmptyView {
    init(@ViewBuilder content: () -> Content, @ViewBuilder header: () -> Header) {
        self.init(content: content, header: header) { EmptyView() }
    }
}

extension LegacyPanelSection where Header == EmptyView, Footer == EmptyView {
    init(@ViewBuilder content: () -> Content) {
        self.init(content: content, header: { EmptyView() }) { EmptyView() }
    }
}

extension LegacyPanelSection where Header == EmptyView {
    init(@ViewBuilder content: () -> Content, @ViewBuilder footer: () -> Footer) {
        self.init(content: content, header: { EmptyView() }, footer: footer)
    }
}

extension LegacyPanelSection where Header == Text, Footer == EmptyView {
    init(_ label: String, @ViewBuilder content: () -> Content) {
        self.init(content: content, header: { Text(label) }) { EmptyView() }
    }
}

struct LegacyPanelRows: Identifiable {
    typealias Element = _VariadicView.Children.Element
    var id: AnyHashable
    var header: Element? = nil
    var rows: [Element] = []
    var footer: Element? = nil
}

@MainActor
func legacyPanelSections(_ children: _VariadicView.Children) -> [LegacyPanelRows] {
    var sections: [LegacyPanelRows] = []
    var active: LegacyPanelRows?
    func finish() {
        if let section = active, section.header != nil || !section.rows.isEmpty || section.footer != nil {
            sections.append(section)
        }
        active = nil
    }
    for child in children {
        switch child[LegacyPanelBoundary.self] {
        case .row:
            if active == nil { active = LegacyPanelRows(id: child.id) }
            active?.rows.append(child)
        case .start(let hasHeader):
            finish()
            active = LegacyPanelRows(id: child.id, header: hasHeader ? child : nil)
        case .end(let hasFooter):
            active?.footer = hasFooter ? child : nil
            finish()
        }
    }
    finish()
    return sections
}

enum OwlLunaLegacyTag: _ViewTraitKey {
    static var defaultValue: AnyHashable? { nil }
}

extension View {
    // Retain the native tag when the same row is used by SwiftUI's selection controls.
    func owlLunaTag<Value: Hashable>(_ value: Value) -> some View {
        tag(value)._trait(OwlLunaLegacyTag.self, AnyHashable(value))
    }
}
