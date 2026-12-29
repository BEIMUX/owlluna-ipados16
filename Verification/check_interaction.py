"""Portable source-contract checks. These do not execute Swift or replace UI tests."""
from pathlib import Path
import json
import re
import subprocess
import tempfile

here = Path(__file__).resolve().parent
root = here.parent / "OwlLuna"

def read(name):
    return (root / (name + ".swift")).read_text()

def between(text, start, end):
    return text.split(start, 1)[1].split(end, 1)[0]

edit = "\n".join(read("Editor/" + name) for name in ("OwlEditMenu", "OwlEditPageActions", "OwlEditMenuPanel",
    "OwlEditSubPanel", "OwlImageEditPanel", "OwlEditorWiringHost"))
stack = read("Canvas/PageStack")
tray = read("Editor/ToolTray")
preset = read("Models/ToolPreset")
catalogue = read("Editor/OwlABWorkspace").split("enum OwlCatalogueCommandID:", 1)[1]
commands = [word for row in re.findall(r"^    case ([^\n]+)", catalogue.split("    var id:")[0], re.M)
            for word in row.split(", ")]
routes = between(catalogue, "var toolExtra: ToolExtra?", "static func command")
assert len(commands) == len(set(commands)) == 30
assert {"picture", "importImage", "importPDF", "importWord"} <= set(commands)
assert "catalogueOnlyTile" not in read("Editor/ShortcutOptions")
for cmd in commands:
    if cmd in {"pen", "eraser", "lasso"}:
        assert "case ." + cmd + ":" in tray
    else:
        target = re.search(r"case \." + cmd + r": \.(\w+)", routes)[1]
        assert "." + target in read("Editor/EditorView") or "." + target in tray
        assert "case ." + target + ":" in preset
assert "case .layerShortcut: ToolExtra.layers.symbol" in preset
assert "if owlHasLasso" in between(edit, "func owlTargets()", "if let pageID = owlMultiPageID")
assert "session.editorSelection.strokes" in stack and "session.editorSelection.objects" in stack
assert "session.commitSelection(next)" in stack and "session.editorSelection.loop(" in stack
assert "@Published private(set) var editorSelection" in read("Editor/EditorSession")
assert "session.owlLassoObjects = objectSelection" not in stack
caught = between(stack, "private func caughtInk()", "private func pasteTarget(")
assert "if pieces.count == 1 { return first.ink }" in caught
assert "pieces.count == inkSelection.count" in caught
cut = caught.split("func cutInkSelection()")[1]
assert cut.index("guard InkClipboard.copy(ink)") < cut.index("removeInkSelection(")
placement = between(edit, "func owlPasteItems(", "/// Paste as image:")
assert "payload" not in placement and "UIPasteboard" not in placement
assert "OwlConnectorLayout.retargeted" in placement and "ids[binding.tableID]" in placement
assert "chart.sourceTableID = ids[table]" in placement and "ids[shot]" in placement
assert "owlPasteItems(items, ink: ink" in read("Editor/OwlClipPlacement")
assert "session.owlPaste(at: menu.clipDrop)" in read("Editor/InkCard")
assert "origin === session" in edit and "OwlClipLibrary.pasteNote" not in edit
assert "owlRememberCopy(items, ink: ink)" in edit
assert "OwlClipLibrary.shared.clips.first" not in edit
paste = between(edit, "func owlPaste(inPlace:", "/// Paste as image:")
assert "document.updateLasso(" in paste and "selectPastedLasso(" in paste
replacement = between(paste, "if replacing {", "guard let current = shownPage")
assert "target.pageID" in replacement and "page = source" in replacement
assert "target.items.allSatisfy" in replacement and "OwlLayerLogic.isProtected" in replacement
assert "OwlLayers.layers(forPage: source" in replacement
assert "owlSelectionPages.count != 1" in replacement
assert "selectedStrokeIndicesForReplacement" in replacement and "InkLasso.replacementParts" in replacement
assert "bounds.union(parts.bounds)" in replacement
assert "base.count..<joined.strokes.count" in paste and "keptInk ?? before.strokes" in paste
assert "InkClipboard.ink()" in paste and "canvas?.clearInkSelection()" in paste
assert "payloadIsSound(pasted)" in replacement and "fileExists" in replacement
assert "bounds.midX" in replacement and "bounds.midY" in replacement
assert paste.index("if replacing {") < paste.index("if pasted.isEmpty")
filtered = between(edit, "func owlFilterSelection(", "func owlStorageSize()")
assert "pageID = selected.pageID" in filtered and "owlReselect(pageID: pageID" in filtered
assert filtered.index("else if owlHasLasso") < filtered.index("else if let page = shownPage")
objects = filtered.split("let items = pool.filter", 1)[1]
assert objects.index("if items.isEmpty") < objects.index("owlTypeFilter =")
assert 'if kind == "ink"' in filtered and "keepOnlySelectedInk()" in filtered
assert "objects: [:]" in between(stack, "func keepOnlySelectedInk()", "func selectPageContents(")
assert "owlImageOpacity" in edit and "owlBakeImage" not in between(edit, "func owlSetOpacity(", "/// Trim edges")
assert "owlImageScale" in read("Canvas/PageItemRenderer") and "owlImageScale" in read("Services/PageSVG")
assert "owlClipboardItems()" not in edit
assert "defer { self.toolbox.finishEraserRub() }" not in stack
rub = between(stack, "canvas.pressureEraserFinished =", "return canvas\n")
assert rub.index("canErase(on: canvas)") < rub.index("guard document.updateInk") < rub.index("toolbox.finishEraserRub()")
assert stack.count("preferred: UIPencilInteraction.preferredTapAction, doubleTap: true") == 2
assert "case .doubleTap: .fitPage" in read("Canvas/PencilGestures")
assert "fitContentOrPage()" in stack.split("case .fitPage:", 1)[1].split("case .toggleTools", 1)[0]
assert "fit(.page)" in between(stack, "func fitContentOrPage()", "private var pendingPage")
assert "fineLanded" not in preset and "color: .clear" not in preset
assert "median * factor" not in preset
assert "let candidates: [Data?]" in read("Library/OwlZNDPackage")
assert "soundFiles.removeFirst()" not in read("Library/OwlZNDPackage")
assert "OwlZNDPackage.roots(" in read("Library/LibraryStore")
assert "importZoomNotes" in read("Library/LibraryRail")
assert "importPDFs(result, zoomNotes: true)" in read("Library/ShelfView")
assert "!children.contains(where:" in read("Library/LibraryStore")
assert "allowedContentTypes: [.data]" in read("Library/ShelfView")
print("PASS: catalogue", len(commands), "commands; lasso, paste, eraser, fit, ink and import source contracts")
# Inject a deterministic config into the shipped HTML to exercise its JS without Swift.
html = between(read("Editor/OwlYouTubeEmbed"), 'return """', '"""')
with tempfile.TemporaryDirectory() as directory:
    for autoplay in [True, False]:
        config = dict(videoID="M7lc1UVf-VE", playlistID="PL123456789", index=2,
                      start=42, origin="https://org.owlluna.test", token="fixture", autoplay=autoplay)
        url = "https://www.youtube.com/embed/M7lc1UVf-VE?origin=https://org.owlluna.test&controls=1&playsinline=1&enablejsapi=1&autoplay=" + str(int(autoplay))
        sample = Path(directory) / "youtube.html"
        sample.write_text(html.replace(r"\(config)", json.dumps(config)).replace(r"\(source)",url))
        subprocess.run(["node", str(here / "OwlYouTubeIFrameTests.cjs"), str(sample)], check=True)
