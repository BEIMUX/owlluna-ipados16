#!/usr/bin/env python3
"""Verify a real ZoomNotes .znd/.zndpz package against the structure OwlLuna's
importer (OwlZNDPackage.swift) parses. Prints structure and counts only —
never note text, titles, or link labels.

Usage: ZNDSampleVerify.py <sample.zndpz> [--markdown]
Exit code 0 when every check that the importer relies on holds.
"""
import collections
import math
import json
import plistlib
import re
import struct
import sys
import urllib.parse
import uuid
import zipfile

NODE_MARK = struct.pack("<II", 33, 189)  # base-class marker inside every node


def nodes(data):
    """Object nodes: [class u32][byteLength u32][layerCount u32][33][189]...
    Node span is byteLength + 4. Returns sorted (offset, class, length, layers)."""
    out = []
    i = 0
    while True:
        i = data.find(NODE_MARK, i)
        if i < 0:
            break
        if i >= 12:
            cls, ln, cnt = struct.unpack_from("<III", data, i - 12)
            if 0 < cls < 600 and 0 < ln <= len(data) - (i - 12) and cnt < 30:
                out.append((i - 12, cls, ln, cnt))
        i += 4
    return sorted(out)


def strings(data, start, end):
    """Length-prefixed UTF-16LE strings with BOM: [u32 byteLen][FF FE][units]."""
    out = []
    i = start
    while True:
        i = data.find(b"\xff\xfe", i, end)
        if i < 0:
            break
        ln = struct.unpack_from("<I", data, i - 4)[0] if i >= 4 else 0
        if 2 <= ln <= 4000 and ln % 2 == 0 and i + ln <= end:
            try:
                out.append((i - 4, data[i:i + ln].decode("utf-16")))
                i += ln
                continue
            except UnicodeDecodeError:
                pass
        i += 2
    return out


def link_target(text, page_ids):
    """A link string -> ('page', uuid) / ('web', url) / None."""
    if "://" in text:
        url = urllib.parse.urlparse(text)
        if url.scheme.startswith("x-zoomnotes"):
            page = dict(urllib.parse.parse_qsl(url.query)).get("page", "")
            return ("page", page.upper()) if page else None
        if url.scheme in ("http", "https", "mailto", "tel", "sms"):
            return ("web", text)
        return ("other-scheme", url.scheme)
    if re.fullmatch(r"[0-9A-Fa-f-]{36}", text) and text.upper() in page_ids:
        return ("page", text.upper())
    return None


def blob_pdf(data):
    i = data.find(b"%PDF-")
    if i < 0:
        return None
    e = data.rfind(b"%%EOF")
    return (i, e + 5) if e > i else None


def blob_png(data, start=0):
    i = data.find(b"\x89PNG", start)
    if i < 0:
        return None
    e = data.find(b"IEND", i)
    return (i, e + 8) if e > i else None


def blob_jpegs(data):
    out = []
    i = 0
    while True:
        i = data.find(b"\xff\xd8\xff", i)
        if i < 0:
            break
        e = data.find(b"\xff\xd9", i)
        if e < 0:
            break
        out.append((i, e + 2))
        i = e + 2
    return out


def mp4_boxes(data, start):
    boxes = []
    at = start
    while at + 8 <= len(data):
        size = struct.unpack_from(">I", data, at)[0]
        kind = data[at + 4:at + 8].decode("latin1")
        if size < 8 or at + size > len(data):
            break
        boxes.append((kind, at, size))
        at += size
    return boxes, at


def caf_chunks(data, start):
    chunks = []
    at = start + 8
    while at + 12 <= len(data):
        kind = data[at:at + 4].decode("latin1")
        size = struct.unpack_from(">q", data, at + 4)[0]
        if size < 0 or at + 12 + size > len(data):
            break
        chunks.append((kind, at, size))
        at += 12 + size
    return chunks, at


def main():
    path = sys.argv[1]
    markdown = "--markdown" in sys.argv
    z = zipfile.ZipFile(path)
    names = z.namelist()
    stats = {}
    checks = []

    def check(name, ok, detail=""):
        checks.append({"check": name, "ok": bool(ok), "detail": detail})

    by_ext = collections.Counter(n.rsplit(".", 1)[-1].lower() for n in names)
    stats["entries"] = len(names)
    stats["entries_by_ext"] = dict(sorted(by_ext.items()))
    stats["uncompressed_bytes"] = sum(z.getinfo(n).file_size for n in names)

    # Description.plist: NSKeyedArchiver dict {Version, Date}
    desc = plistlib.loads(z.read("Description.plist"))
    objects = desc.get("$objects", [])
    stats["description_objects"] = len(objects)
    check("Description.plist is NSKeyedArchiver", desc.get("$archiver") == "NSKeyedArchiver")

    page_names = [n for n in names if n.endswith(".pge")]
    page_ids = {n.split("/")[-1][:-4].upper() for n in page_names}
    template_names = [n for n in names if n.endswith(".pdfpge")]
    template_ids = {n.split("/")[-1][:-7].upper() for n in template_names}

    # DocTopLevel.doctl: [115][len][3] ... title string, cover PNG, doc UUID,
    # then one class-106 stub per page in document order (UUID at stub+61).
    doctl = z.read("DocTopLevel.doctl")
    stats["doctl_bytes"] = len(doctl)
    title_len = struct.unpack_from("<I", doctl, 28)[0]
    title = doctl[32:32 + title_len].decode("utf-16")
    stats["doc_title_chars"] = len(title)
    cover_at = 32 + title_len
    cover_len = struct.unpack_from("<I", doctl, cover_at)[0]
    cover = doctl[cover_at + 4:cover_at + 4 + cover_len]
    check("doctl cover is PNG", cover[:4] == b"\x89PNG", f"{cover_len} bytes")
    doc_uuid_at = cover_at + 4 + cover_len
    doc_id = str(uuid.UUID(bytes=doctl[doc_uuid_at:doc_uuid_at + 16])).upper()
    stats["doc_uuid_present"] = True
    doctl_nodes = nodes(doctl)
    stats["doctl_node_classes"] = dict(sorted(collections.Counter(c for _, c, _, _ in doctl_nodes).items()))
    order = [str(uuid.UUID(bytes=doctl[a + 61:a + 77])).upper()
             for a, c, _, _ in doctl_nodes if c == 106]
    stats["pages_in_doctl_order"] = len(order)
    check("doctl page order covers every .pge exactly once",
          len(order) == len(page_names) and set(order) == page_ids)
    preview = z.read("preview.jpg")
    check("preview.jpg is PNG data", preview[:4] == b"\x89PNG", f"{len(preview)} bytes")

    # Paper templates: PDF+PNG preview, or PNG thumb + JPEGs.
    tmpl = {"pdf": 0, "image_only": 0, "referenced": 0, "unreferenced": 0}
    referenced = set()
    page_data = {}
    for n in page_names:
        page_data[n] = z.read(n)
    for tid in template_ids:
        raw = uuid.UUID(tid).bytes
        if any(raw in d[:600] for d in page_data.values()):
            referenced.add(tid)
    for n in template_names:
        d = z.read(n)
        if blob_pdf(d):
            tmpl["pdf"] += 1
            check(f"template {n.split('/')[-1][:8]} PNG preview present", blob_png(d) is not None)
        else:
            tmpl["image_only"] += 1
            check(f"template {n.split('/')[-1][:8]} JPEG or PNG present", len(blob_jpegs(d)) >= 1 or blob_png(d) is not None)
    tmpl["referenced"] = len(referenced)
    tmpl["unreferenced"] = len(template_ids) - len(referenced)
    stats["templates"] = tmpl

    # Embedded PDF sub-document, movie, sound.
    for n in names:
        d = z.read(n)
        if n.endswith(".pdfdoc"):
            span = blob_pdf(d)
            tail = d[span[1]:] if span else b""
            stats["pdfdoc"] = {"bytes": len(d), "pdf_bytes": span[1] - span[0] if span else 0,
                                "tail_bytes": len(tail), "tail_strings": len(strings(tail, 0, len(tail)))}
            check("pdfdoc PDF blob found", span is not None)
        elif n.endswith(".mvdata"):
            start = d.find(b"ftyp") - 4
            boxes, end = mp4_boxes(d, start)
            stats["movie"] = {"bytes": len(d), "mp4_start": start, "boxes": [b[0] for b in boxes],
                              "mp4_end": end, "trailing_bytes": len(d) - end}
            check("movie MP4 boxes walk to moov+mdat",
                  {"ftyp", "mdat", "moov"} <= {b[0] for b in boxes})
        elif n.endswith(".snd"):
            start = d.find(b"caff")
            chunks, end = caf_chunks(d, start)
            stats["sound"] = {"bytes": len(d), "caf_start": start, "chunks": [c[0] for c in chunks],
                              "caf_end": end, "trailing_bytes": len(d) - end}
            check("sound CAF chunks walk", start >= 0 and len(chunks) >= 2)

    # Pages and their objects.
    obj = collections.Counter()
    links = collections.Counter()
    link_targets = set()
    text_items = plain_text = linked_text = 0
    polygon_links = image_items = video_items = sound_items = shape_items = groups = 0
    pages_with_template = pages_titled = 0
    coord_bad = 0
    page_sizes = collections.Counter()
    unknown_classes = collections.Counter()
    known = {10, 12, 26, 14, 15, 18, 23, 24, 28, 30, 31, 106, 109, 122, 123}
    for n in page_names:
        d = page_data[n]
        ns = nodes(d)
        for _, c, _, _ in ns:
            obj[c] += 1
            if c not in known and c not in (96, 98):
                unknown_classes[c] += 1
        tln = struct.unpack_from("<I", d, 81)[0]
        page_title = d[85:85 + tln].decode("utf-16", errors="replace")
        if page_title.strip():
            pages_titled += 1
        width = struct.unpack_from("<f", d, 85 + tln + 62)[0]
        height = struct.unpack_from("<f", d, 85 + tln + 66)[0]
        page_sizes[(round(width), round(height))] += 1
        # Objects can be outside the paper. Check finite, bounded geometry.
        if any(uuid.UUID(t).bytes in d[:600] for t in template_ids):
            pages_with_template += 1
        for a, c, ln, _ in ns:
            end = a + ln + 4
            if c in (10, 12):
                offset = 212 if c == 10 else 208
                b = d[a:end]
                n = struct.unpack_from("<I", b, offset)[0]
                if not (1 <= n <= 100000 and len(b) == offset + (14 if c == 10 else 6) + n * 28
                        and all(struct.unpack_from("<I", b, offset - q)[0] == 73 for q in (12, 28))):
                    coord_bad += 1
                    continue
                x0,y0,x1,y1 = struct.unpack_from("<dddd", b, 83)
                for k in range(n):
                    x,y = struct.unpack_from("<ff", b, offset + 12 + k * 28)
                    if not (x0-.01 <= x <= x1+.01 and y0-.01 <= y <= y1+.01):
                        coord_bad += 1
            elif c == 26:
                valid = (end >= a+224 and str(uuid.UUID(bytes=d[a+208:a+224])).upper() in template_ids
                         and all(math.isfinite(v) and abs(v)<1000000 for v in struct.unpack_from("<dd", d, a+180))
                         and all(.01<=v<=32768 for v in struct.unpack_from("<ff", d, a+200)))
                if not valid: coord_bad += 1
            elif c == 30:
                groups += 1
            elif c == 24:
                shape_items += 1
            elif c == 15:
                image_items += 1
                size = struct.unpack_from("<I", d, a+204)[0]
                data = d[a+208:a+208+size]
                if a+208+size>end or not (blob_jpegs(data) or blob_png(data)):
                    coord_bad += 1
            elif c == 18:
                video_items += 1
            elif c == 28:
                sound_items += 1
            elif c in (14, 23):
                ss = [t for _, t in strings(d, a, end)]
                targets = [link_target(t, page_ids) for t in ss]
                targets = [t for t in targets if t]
                if c == 14:
                    text_items += 1
                    if targets:
                        linked_text += 1
                    else:
                        plain_text += 1
                else:
                    polygon_links += 1
                    count = struct.unpack_from("<I", d, a + 184)[0]
                    pts = []
                    if count > 512 or a+192+count*12-4 > end:
                        coord_bad += 1
                        continue
                    for k in range(count):
                        x, y = struct.unpack_from("<ff", d, a + 192 + k * 12)
                        pts.append((x, y))
                    if not pts or any(not (abs(x)<1000000 and abs(y)<1000000)
                                      for x, y in pts):
                        coord_bad += 1
                for kind, value in targets[:1]:
                    links[kind] += 1
                    if kind == "page":
                        link_targets.add(value)
    stats["pages"] = len(page_names)
    stats["pages_titled"] = pages_titled
    stats["page_size_variants"] = {f"{w}x{h}": c for (w, h), c in sorted(page_sizes.items())}
    stats["pages_with_template"] = pages_with_template
    stats["objects_by_class"] = dict(sorted(obj.items()))
    stats["opaque_records_unrendered"] = {k:obj[k] for k in (96,98) if obj[k]}
    stats["unknown_object_classes"] = dict(sorted(unknown_classes.items()))
    stats["text_items"] = text_items
    stats["plain_text_items"] = plain_text
    stats["linked_text_items"] = linked_text
    stats["polygon_link_items"] = polygon_links
    stats["image_items"] = image_items
    stats["video_items"] = video_items
    stats["sound_items"] = sound_items
    stats["shape_items_class24"] = shape_items
    stats["groups_class30"] = groups
    stats["links_by_kind"] = dict(links)
    stats["distinct_link_target_pages"] = len(link_targets)
    stats["link_targets_all_in_package"] = link_targets <= page_ids
    stats["coordinate_anomalies"] = coord_bad
    check("all page-link targets resolve inside package", link_targets <= page_ids,
          f"{len(link_targets)} distinct targets")
    check("no unexpected classes beyond documented opaque records", not unknown_classes, str(dict(unknown_classes)))
    check("valid ink, image and polygon records including off-page coordinates", coord_bad == 0, f"{coord_bad} anomalies")

    failed = [c for c in checks if not c["ok"]]
    if markdown:
        print("| 项 | 结果 |")
        print("|---|---|")
        for key in ("entries", "uncompressed_bytes", "pages", "pages_titled", "pages_with_template",
                    "text_items", "plain_text_items", "linked_text_items", "polygon_link_items",
                    "image_items", "video_items", "sound_items", "shape_items_class24", "groups_class30",
                    "distinct_link_target_pages", "coordinate_anomalies", "page_size_variants"):
            print(f"| {key} | {stats[key]} |")
        print(f"| entries_by_ext | {stats['entries_by_ext']} |")
        print(f"| objects_by_class | {stats['objects_by_class']} |")
        print(f"| links_by_kind | {stats['links_by_kind']} |")
        print(f"| templates | {stats['templates']} |")
        for key in ("pdfdoc", "movie", "sound"):
            if key in stats:
                print(f"| {key} | {stats[key]} |")
        print()
        for c in checks:
            print(f"- [{'x' if c['ok'] else ' '}] {c['check']}" + (f"（{c['detail']}）" if c["detail"] else ""))
    else:
        print(json.dumps({"stats": stats, "checks": checks}, ensure_ascii=False, indent=1))
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
