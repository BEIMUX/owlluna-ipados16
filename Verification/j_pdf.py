"""最小 PDF 写入器（无第三方依赖）：文本层、图片页、旋转页、目录、内部链接。

J07 基准样本、J10 S3、J11 T04 共用。只写我们需要的对象，xref 偏移精确，
生成后可被本模块的 parse_annotations / parse_outline 回读校验。
"""
import zlib


def _escape(text: str) -> str:
    return text.replace("\\", r"\\").replace("(", r"\(").replace(")", r"\)")


class PDFBuilder:
    def __init__(self):
        self.objects = []  # bytes per object, index+1 = object number

    def add(self, body: bytes) -> int:
        self.objects.append(body)
        return len(self.objects)

    def reserve(self) -> int:
        self.objects.append(b"")
        return len(self.objects)

    def set(self, num: int, body: bytes):
        self.objects[num - 1] = body

    def stream(self, dict_extra: str, data: bytes) -> bytes:
        return (f"<< /Length {len(data)} {dict_extra} >>\nstream\n".encode()
                + data + b"\nendstream")

    def build(self, root_num: int) -> bytes:
        out = bytearray(b"%PDF-1.7\n%\xe2\xe3\xcf\xd3\n")
        offsets = []
        for i, body in enumerate(self.objects, start=1):
            offsets.append(len(out))
            out += f"{i} 0 obj\n".encode() + body + b"\nendobj\n"
        xref_pos = len(out)
        out += f"xref\n0 {len(self.objects) + 1}\n".encode()
        out += b"0000000000 65535 f \n"
        for off in offsets:
            out += f"{off:010d} 00000 n \n".encode()
        out += (f"trailer\n<< /Size {len(self.objects) + 1} /Root {root_num} 0 R >>\n"
                f"startxref\n{xref_pos}\n%%EOF\n").encode()
        return bytes(out)


def make_pdf(pages, outline=None):
    """pages: list of dicts:
       {width, height, texts:[(x,y,size,str)], rotate:int,
        image:(w,h,rgb_bytes) or None, links:[(rect, dest_page_index)]}
       outline: [(title, page_index)]
       返回 PDF bytes。"""
    pdf = PDFBuilder()
    catalog = pdf.reserve()
    pages_root = pdf.reserve()
    font = pdf.add(b"<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>")
    page_nums = [pdf.reserve() for _ in pages]

    for idx, page in enumerate(pages):
        w, h = page.get("width", 600), page.get("height", 800)
        content = []
        resources = f"/Font << /F1 {font} 0 R >>"
        if page.get("image"):
            iw, ih, rgb = page["image"]
            img = pdf.add(pdf.stream(
                f"/Type /XObject /Subtype /Image /Width {iw} /Height {ih} "
                f"/ColorSpace /DeviceRGB /BitsPerComponent 8 /Filter /FlateDecode",
                zlib.compress(rgb)))
            resources += f" /XObject << /Im1 {img} 0 R >>"
            content.append(f"q {w} 0 0 {h} 0 0 cm /Im1 Do Q")
        for (x, y, size, text) in page.get("texts", []):
            content.append(f"BT /F1 {size} Tf {x} {y} Td ({_escape(text)}) Tj ET")
        stream = pdf.add(pdf.stream("/Filter /FlateDecode",
                                    zlib.compress("\n".join(content).encode())))
        annots = ""
        link_nums = []
        for (rect, dest) in page.get("links", []):
            x0, y0, x1, y1 = rect
            link_nums.append(pdf.add(
                f"<< /Type /Annot /Subtype /Link /Rect [{x0} {y0} {x1} {y1}] "
                f"/Border [0 0 0] /Dest [{page_nums[dest]} 0 R /XYZ 0 {pages[dest].get('height', 800)} null] >>".encode()))
        if link_nums:
            annots = " /Annots [" + " ".join(f"{n} 0 R" for n in link_nums) + "]"
        rotate = page.get("rotate", 0)
        pdf.set(page_nums[idx],
                f"<< /Type /Page /Parent {pages_root} 0 R /MediaBox [0 0 {w} {h}] "
                f"/Rotate {rotate} /Resources << {resources} >> "
                f"/Contents {stream} 0 R{annots} >>".encode())

    kids = " ".join(f"{n} 0 R" for n in page_nums)
    pdf.set(pages_root, f"<< /Type /Pages /Kids [{kids}] /Count {len(pages)} >>".encode())

    outlines_ref = ""
    if outline:
        outlines_root = pdf.reserve()
        item_nums = [pdf.reserve() for _ in outline]
        for i, (title, dest) in enumerate(outline):
            prev = f" /Prev {item_nums[i-1]} 0 R" if i > 0 else ""
            nxt = f" /Next {item_nums[i+1]} 0 R" if i < len(outline) - 1 else ""
            pdf.set(item_nums[i],
                    f"<< /Title ({_escape(title)}) /Parent {outlines_root} 0 R{prev}{nxt} "
                    f"/Dest [{page_nums[dest]} 0 R /XYZ 0 {pages[dest].get('height', 800)} null] >>".encode())
        pdf.set(outlines_root,
                f"<< /Type /Outlines /First {item_nums[0]} 0 R /Last {item_nums[-1]} 0 R "
                f"/Count {len(outline)} >>".encode())
        outlines_ref = f" /Outlines {outlines_root} 0 R /PageMode /UseOutlines"

    pdf.set(catalog, f"<< /Type /Catalog /Pages {pages_root} 0 R{outlines_ref} >>".encode())
    return pdf.build(catalog)


def parse_link_dests(data: bytes):
    """回读校验：返回 [(rect_str, dest_obj_num)]，与页对象号对照判目标页。"""
    import re
    links = []
    for m in re.finditer(rb"/Subtype /Link /Rect \[([^\]]+)\].*?/Dest \[(\d+) 0 R", data, re.S):
        links.append((m.group(1).decode(), int(m.group(2))))
    page_objs = [int(m.group(1)) for m in
                 re.finditer(rb"(\d+) 0 obj\s*<< /Type /Page ", data)]
    return links, page_objs


def count_pages(data: bytes) -> int:
    import re
    m = re.search(rb"/Type /Pages /Kids \[[^\]]*\] /Count (\d+)", data)
    return int(m.group(1)) if m else 0
