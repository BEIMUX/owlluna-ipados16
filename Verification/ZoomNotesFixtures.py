#!/usr/bin/env python3
"""Make sample ZoomNotes-style exports to test OwlLuna's import by hand.

    python3 Verification/ZoomNotesFixtures.py [output-dir]

Writes:
  zoomnotes-sample.pdf  3 pages; page 1 links to page 3 (GoTo), to a web page (URI),
                        to a mail address, and one Hidden-flag link to page 2;
                        an outline (一月/二月/三月) for page bookmarks.
  html-package.zip      index.html + media/diagram.png + media/lecture.wav,
                        with web/anchor/mail links and a YouTube embed.
Import both from the library's New menu -> Import ZoomNotes Export…
"""
import struct
import sys
import wave
import zipfile
import zlib
from pathlib import Path


def make_pdf(path: Path) -> None:
    objects: list[bytes] = []

    def obj(body: bytes) -> int:
        objects.append(body)
        return len(objects)  # 1-based object number

    # Reserve numbers: 1 catalog, 2 pages, 3-5 page, 6 font, 7 outlines, 8-10 outline items,
    # 11-14 link annotations.
    catalog = obj(b"")          # 1
    pages = obj(b"")            # 2
    page_nums = [obj(b"") for _ in range(3)]
    font = obj(b"<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>")
    outlines = obj(b"")
    outline_items = [obj(b"") for _ in range(3)]
    links = [obj(b"") for _ in range(4)]

    def content(text: str) -> bytes:
        stream = f"BT /F1 24 Tf 72 720 Td ({text}) Tj ET".encode()
        return b"<< /Length %d >>\nstream\n%s\nendstream" % (len(stream), stream)

    contents = [obj(content(t)) for t in ("January - tap the boxes", "February", "March")]
    titles = ["\\376\\377\\116\\000\\346\\210", "\\376\\377\\116\\214\\346\\210",
              "\\376\\377\\116\\211\\346\\210"]  # UTF-16BE 一月 二月 三月, octal-escaped

    objects[catalog - 1] = (b"<< /Type /Catalog /Pages %d 0 R /Outlines %d 0 R /PageMode /UseOutlines >>"
                            % (pages, outlines))
    objects[pages - 1] = b"<< /Type /Pages /Kids [%s] /Count 3 >>" % b" ".join(
        b"%d 0 R" % n for n in page_nums)
    annots = {0: links, 1: [], 2: []}
    for i, page in enumerate(page_nums):
        annot = b" /Annots [%s]" % b" ".join(b"%d 0 R" % n for n in annots[i]) if annots[i] else b""
        objects[page - 1] = (b"<< /Type /Page /Parent %d 0 R /MediaBox [0 0 595 842] "
                             b"/Contents %d 0 R /Resources << /Font << /F1 %d 0 R >> >>%s >>"
                             % (pages, contents[i], font, annot))
    objects[outlines - 1] = (b"<< /Type /Outlines /First %d 0 R /Last %d 0 R /Count 3 >>"
                             % (outline_items[0], outline_items[2]))
    for i, item in enumerate(outline_items):
        prev = b" /Prev %d 0 R" % outline_items[i - 1] if i > 0 else b""
        nxt = b" /Next %d 0 R" % outline_items[i + 1] if i < 2 else b""
        objects[item - 1] = (b"<< /Title (%s) /Parent %d 0 R%s%s /Dest [%d 0 R /XYZ 0 842 0] >>"
                             % (titles[i].encode(), outlines, prev, nxt, page_nums[i]))
    # Link annotations on page 1, stacked boxes down the page.
    def link(rect: str, action: bytes, extra: bytes = b"") -> bytes:
        return (b"<< /Type /Annot /Subtype /Link /Rect [%s] /Border [0 0 0]%s %s >>"
                % (rect.encode(), extra, action))

    objects[links[0] - 1] = link("72 640 320 680",
                                 b"/A << /S /GoTo /D [%d 0 R /XYZ 0 842 0] >>" % page_nums[2],
                                 b" /Contents (Go to March)")
    objects[links[1] - 1] = link("72 560 320 600",
                                 b"/A << /S /URI /URI (https://example.com/guide) >>")
    objects[links[2] - 1] = link("72 480 320 520",
                                 b"/A << /S /URI /URI (mailto:teacher@example.com) >>")
    objects[links[3] - 1] = link("72 400 320 440",
                                 b"/A << /S /GoTo /D [%d 0 R /XYZ 0 842 0] >>" % page_nums[1],
                                 b" /F 2")  # Hidden flag, as an invisible ZoomNotes polygon link may carry

    out = bytearray(b"%PDF-1.4\n")
    offsets = []
    for number, body in enumerate(objects, start=1):
        offsets.append(len(out))
        out += b"%d 0 obj\n%s\nendobj\n" % (number, body)
    xref = len(out)
    out += b"xref\n0 %d\n0000000000 65535 f \n" % (len(objects) + 1)
    for offset in offsets:
        out += b"%010d 00000 n \n" % offset
    out += (b"trailer\n<< /Size %d /Root %d 0 R >>\nstartxref\n%d\n%%%%EOF\n"
            % (len(objects) + 1, catalog, xref))
    path.write_bytes(bytes(out))


def make_png(path: Path) -> None:
    def chunk(kind: bytes, data: bytes) -> bytes:
        return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))

    width, height = 320, 200
    raw = b"".join(b"\x00" + bytes([169, 214, 173]) * width for _ in range(height))
    path.write_bytes(b"\x89PNG\r\n\x1a\n"
                     + chunk(b"IHDR", struct.pack(">IIBBBBB", width, height, 8, 2, 0, 0, 0))
                     + chunk(b"IDAT", zlib.compress(raw))
                     + chunk(b"IEND", b""))


def make_wav(path: Path) -> None:
    with wave.open(str(path), "wb") as wav:
        wav.setnchannels(1)
        wav.setsampwidth(2)
        wav.setframerate(8000)
        wav.writeframes(b"\x00\x10" * 8000)  # one second


def make_html_zip(path: Path, work: Path) -> None:
    media = work / "media"
    media.mkdir(parents=True, exist_ok=True)
    make_png(media / "diagram.png")
    make_wav(media / "lecture.wav")
    html = """<!DOCTYPE html><html><head><meta charset="utf-8"><title>课程导出</title></head><body>
<nav><a href="#lesson">导航（不应导入）</a></nav>
<h1 id="lesson">第一课</h1>
<p>看 <a href="https://example.com/guide">指南</a>，<a href="#lesson">回顶部</a>，
邮件 <a href="mailto:teacher@example.com">老师</a>。</p>
<img src="media/diagram.png" alt="示意图">
<audio src="media/lecture.wav" title="讲座录音"></audio>
<iframe src="https://www.youtube.com/embed/dQw4w9WgXcQ" title="示例视频"></iframe>
</body></html>
"""
    with zipfile.ZipFile(path, "w", zipfile.ZIP_DEFLATED) as archive:
        archive.writestr("index.html", html)
        archive.write(media / "diagram.png", "media/diagram.png")
        archive.write(media / "lecture.wav", "media/lecture.wav")
        archive.writestr("__MACOSX/._index.html", "junk")


def main() -> None:
    out = Path(sys.argv[1] if len(sys.argv) > 1 else ".")
    out.mkdir(parents=True, exist_ok=True)
    make_pdf(out / "zoomnotes-sample.pdf")
    make_html_zip(out / "html-package.zip", out / ".fixture-work")
    print(out / "zoomnotes-sample.pdf")
    print(out / "html-package.zip")


if __name__ == "__main__":
    main()
