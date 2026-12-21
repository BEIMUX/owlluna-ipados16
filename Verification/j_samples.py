"""J10 跨功能样本制作 + 验收记录载体 + 设备矩阵。

S1 三页文档（600×800）：第1页文字/三笔/录音/旋转图片/时间卡，
第2页锁定背景+透明前景，第3页纸外对象，链接 1→3、3→1。
S2 2分钟 30fps 带帧号视频+音轨+可选字幕（10秒换字幕），
另无字幕版、不支持格式、被移走文件；时间卡固定 73420ms。
S3 PDF：文字层/扫描页/旋转页/目录/内部链接 + 密码保护样本（RC4 标准加密）。
验收记录字段：用例号/构建号/设备型号/系统/工作区/样本版本/前置状态/
动作/预期/实测/耗时/复现次数/截图或录像/日志号/责任人；
结论只选 通过/失败/受阻/不适用/待测，通过必须有证据。
"""
import csv
import hashlib
import io
import json
import struct
import subprocess
import sys
import uuid
from pathlib import Path

HERE = Path(__file__).resolve().parent
OUT = HERE / "j-output" / "samples"
sys.path.insert(0, str(HERE))
from j_pdf import make_pdf, parse_link_dests, count_pages  # noqa: E402

SAMPLE_VERSION = "S-1.0"
FONT = "/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf"
failures = []


def check(name, condition, detail=""):
    print(("PASS " if condition else "FAIL ") + name + (f"  {detail}" if detail and not condition else ""))
    if not condition:
        failures.append(name)


def uid(seed):
    return str(uuid.UUID(hashlib.md5(seed.encode()).hexdigest()))


# ---------------------------------------------------------------- S1
def make_s1():
    p1, p2, p3 = uid("S1-page1"), uid("S1-page2"), uid("S1-page3")
    img, card = uid("S1-image"), uid("S1-timecard")
    strokes = []
    for i in range(3):
        pts = [[80 + j * 12, 200 + i * 40 + (j % 3) * 4] for j in range(20)]
        strokes.append({"id": uid(f"S1-stroke{i}"), "points": pts,
                        "width": 2.0, "color": "#173949"})
    doc = {
        "sample": "S1", "version": SAMPLE_VERSION,
        "document": {"id": uid("S1-doc"), "schema": 3, "revision": 1,
                     "title": "S1 三页样本", "orderedPageIDs": [p1, p2, p3]},
        "pages": [
            {"id": p1, "paperRect": [0, 0, 600, 800], "rotation": 0,
             "layers": [{"id": uid("S1-p1-layer"), "scope": "page", "order": 0,
                         "visible": True, "locked": False, "opacity": 1}],
             "items": [
                 {"id": uid("S1-text"), "kind": "text", "center": [300, 120],
                  "size": [440, 60], "text": "S1 第一页：文字、三笔、录音、旋转图、时间卡"},
                 {"id": img, "kind": "image", "file": "assets/s1-photo.jpg",
                  "center": [380, 420], "size": [240, 160], "rotation": 0.5236,
                  "crop": [0, 0, 1, 1], "owlMaskFile": None, "owlCorrection": None},
                 {"id": uid("S1-recording"), "kind": "recording",
                  "file": "assets/s1-recording.m4a", "center": [120, 560],
                  "size": [180, 44], "durationMs": 30000},
                 {"id": card, "kind": "timecard", "center": [380, 620],
                  "size": [220, 64], "label": "01:13.420"},
             ],
             "strokes": strokes,
             "links": [{"id": uid("S1-link13"), "sourceID": uid("S1-text"),
                        "hitPath": [[80, 90], [520, 90], [520, 150], [80, 150]],
                        "targetKind": "page", "targetID": p3,
                        "viewRect": [0, 0, 600, 800],
                        "fallback": "目标页已删除"}],
             "timeAnchors": [{"id": uid("S1-anchor"), "mediaID": uid("S2-media"),
                              "tMs": 73420, "origin": "player", "frameMs": 73433,
                              "ownerID": card, "captionRef": "s2-subtitle-2"}]},
            {"id": p2, "paperRect": [0, 0, 600, 800], "rotation": 0,
             "layers": [
                 {"id": uid("S1-p2-bg"), "scope": "page", "order": 0,
                  "visible": True, "locked": True, "opacity": 1},
                 {"id": uid("S1-p2-fg"), "scope": "page", "order": 1,
                  "visible": True, "locked": False, "opacity": 0.5}],
             "items": [{"id": uid("S1-p2-text"), "kind": "text",
                        "center": [300, 400], "size": [400, 60],
                        "text": "S1 第二页：锁定背景 + 透明前景"}],
             "strokes": [], "links": [], "timeAnchors": []},
            {"id": p3, "paperRect": [0, 0, 600, 800], "rotation": 0,
             "layers": [{"id": uid("S1-p3-layer"), "scope": "page", "order": 0,
                         "visible": True, "locked": False, "opacity": 1}],
             "items": [
                 {"id": uid("S1-offpaper"), "kind": "text",
                  "center": [-140, 300], "size": [200, 60],
                  "text": "纸外对象（x 为负）"},
                 {"id": uid("S1-p3-text"), "kind": "text", "center": [300, 200],
                  "size": [400, 60], "text": "S1 第三页"}],
             "strokes": [],
             "links": [{"id": uid("S1-link31"), "sourceID": uid("S1-p3-text"),
                        "hitPath": [[100, 170], [500, 170], [500, 230], [100, 230]],
                        "targetKind": "page", "targetID": p1,
                        "viewRect": [0, 0, 600, 800], "fallback": "目标页已删除"}],
             "timeAnchors": []},
        ],
    }
    path = OUT / "S1-三页文档.json"
    path.write_text(json.dumps(doc, ensure_ascii=False, indent=2), encoding="utf-8")
    check("S1 三页 600×800", len(doc["pages"]) == 3
          and all(p["paperRect"] == [0, 0, 600, 800] for p in doc["pages"]))
    check("S1 第1页三笔+录音+旋转图+时间卡73420",
          len(doc["pages"][0]["strokes"]) == 3
          and doc["pages"][0]["timeAnchors"][0]["tMs"] == 73420
          and doc["pages"][0]["timeAnchors"][0]["frameMs"] == 73433)
    check("S1 第2页锁定背景+透明前景",
          doc["pages"][1]["layers"][0]["locked"]
          and doc["pages"][1]["layers"][1]["opacity"] == 0.5)
    check("S1 第3页纸外对象+双向链接",
          doc["pages"][2]["items"][0]["center"][0] < 0
          and doc["pages"][0]["links"][0]["targetID"] == p3
          and doc["pages"][2]["links"][0]["targetID"] == p1)
    return doc


# ---------------------------------------------------------------- S2
def make_s2():
    srt = OUT / "S2-字幕.srt"
    srt.write_text(
        "1\n00:00:00,000 --> 00:00:10,000\n第一句字幕\n\n"
        "2\n00:00:10,000 --> 00:02:00,000\n10 秒后更换的字幕\n",
        encoding="utf-8")
    base_cmd = [
        "ffmpeg", "-y", "-hide_banner", "-loglevel", "error",
        "-f", "lavfi", "-i",
        "testsrc2=size=640x360:rate=30:duration=120,"
        f"drawtext=fontfile={FONT}:text='FRAME %{{n}}  %{{pts\\:hms}}':"
        "fontsize=36:fontcolor=white:borderw=2:x=20:y=20",
        "-f", "lavfi", "-i", "sine=frequency=440:duration=120",
    ]
    with_sub = OUT / "S2-带帧号-有字幕.mp4"
    subprocess.run(base_cmd + ["-i", str(srt), "-map", "0:v", "-map", "1:a",
                               "-map", "2:s", "-c:v", "libx264", "-preset", "veryfast",
                               "-pix_fmt", "yuv420p", "-c:a", "aac", "-c:s", "mov_text",
                               "-shortest", str(with_sub)], check=True)
    no_sub = OUT / "S2-带帧号-无字幕.mp4"
    subprocess.run(base_cmd + ["-map", "0:v", "-map", "1:a", "-c:v", "libx264",
                               "-preset", "veryfast", "-pix_fmt", "yuv420p",
                               "-c:a", "aac", "-shortest", str(no_sub)], check=True)
    unsupported = OUT / "S2-不支持格式.xyz"
    unsupported.write_bytes(b"NOT-A-VIDEO" * 100)
    moved_manifest = {
        "sample": "S2-moved", "version": SAMPLE_VERSION,
        "mediaID": uid("S2-media"),
        "expectedPath": "samples/S2-已被移走.mp4",
        "note": "文件故意不存在，验附件缺失占位与重新定位入口",
        "timeCardMs": 73420,
    }
    (OUT / "S2-被移走文件.json").write_text(
        json.dumps(moved_manifest, ensure_ascii=False, indent=2), encoding="utf-8")

    def probe(path):
        out = subprocess.run(
            ["ffprobe", "-v", "error", "-show_entries",
             "stream=codec_type,codec_name,r_frame_rate:format=duration",
             "-of", "json", str(path)], capture_output=True, text=True)
        return json.loads(out.stdout) if out.returncode == 0 else {}

    info = probe(with_sub)
    streams = info.get("streams", [])
    duration = float(info.get("format", {}).get("duration", 0))
    check("S2 2分钟/30fps", 119 <= duration <= 121
          and any(s.get("r_frame_rate") == "30/1" for s in streams),
          f"duration={duration} streams={streams}")
    check("S2 音轨+字幕轨", {s["codec_type"] for s in streams} >= {"video", "audio", "subtitle"})
    info2 = probe(no_sub)
    check("S2 无字幕版无字幕轨",
          all(s["codec_type"] != "subtitle" for s in info2.get("streams", [])))
    check("S2 不支持格式/被移走文件就位",
          unsupported.exists() and not (OUT / "S2-已被移走.mp4").exists())
    return {"with_subtitle": with_sub.name, "duration": duration}


# ---------------------------------------------------------------- S3
def _rc4(key, data):
    S = list(range(256))
    j = 0
    for i in range(256):
        j = (j + S[i] + key[i % len(key)]) % 256
        S[i], S[j] = S[j], S[i]
    i = j = 0
    out = bytearray()
    for byte in data:
        i = (i + 1) % 256
        j = (j + S[i]) % 256
        S[i], S[j] = S[j], S[i]
        out.append(byte ^ S[(S[i] + S[j]) % 256])
    return bytes(out)


def encrypt_pdf(data: bytes, password: str) -> bytes:
    """标准安全处理器 V2/R3 40 位 RC4：给样本加打开密码。
    只加密字符串与流；本样本的流已压缩，加密后阅读器需密码才能打开。"""
    import re
    pad = bytes([0x28, 0xBF, 0x4E, 0x5E, 0x4E, 0x75, 0x8A, 0x41, 0x64, 0x00,
                 0x4E, 0x56, 0xFF, 0xFA, 0x01, 0x08, 0x2E, 0x2E, 0x00, 0xB6,
                 0xD0, 0x68, 0x3E, 0x80, 0x2F, 0x0C, 0xA9, 0xFE, 0x64, 0x53,
                 0x69, 0x7A])
    pwd = (password.encode("latin-1") + pad)[:32]
    file_id = hashlib.md5(data).digest()
    permissions = -4
    owner = _rc4(hashlib.md5(pwd).digest()[:5], pad)  # O 值（所有者密码同用户密码）
    m = hashlib.md5()
    m.update(pwd); m.update(owner)
    m.update(struct.pack("<i", permissions)); m.update(file_id)
    key = m.digest()[:5]
    user = _rc4(key, pad)  # U 值

    def object_key(num):
        return hashlib.md5(key + struct.pack("<I", num)[:3] + b"\x00\x00").digest()[:10]

    out = bytearray()
    pos = 0
    for match in re.finditer(rb"(\d+) 0 obj\n(.*?)\nendobj\n", data, re.S):
        out += data[pos:match.start()]
        num, body = int(match.group(1)), match.group(2)
        okey = object_key(num)
        # 加密流
        sm = re.search(rb"stream\n(.*)\nendstream", body, re.S)
        if sm:
            enc = _rc4(okey, sm.group(1))
            body = body[:sm.start(1)] + enc + body[sm.end(1):]
            body = re.sub(rb"/Length \d+", f"/Length {len(enc)}".encode(), body, count=1)
        # 加密字面字符串（流外部分）
        head, sep, tail = body.partition(b"stream\n")
        head = re.sub(rb"\((?:[^()\\]|\\.)*\)",
                      lambda mm: b"<" + _rc4(okey, mm.group(0)[1:-1]).hex().encode() + b">",
                      head)
        body = head + sep + tail
        out += f"{num} 0 obj\n".encode() + body + b"\nendobj\n"
        pos = match.end()
    rest = data[pos:]
    # 重写 xref/trailer（偏移已变）
    body_all = bytes(out)
    offsets = {}
    for match in re.finditer(rb"(?m)^(\d+) 0 obj$", body_all):
        offsets[int(match.group(1))] = match.start()
    size = max(offsets) + 2  # +1 加密字典对象
    enc_num = size - 1
    encrypt_obj = (f"{enc_num} 0 obj\n<< /Filter /Standard /V 2 /R 3 /Length 40 "
                   f"/P {permissions} /O <{owner.hex()}> /U <{user.hex()}> >>\nendobj\n")
    offsets[enc_num] = len(body_all)
    body_all += encrypt_obj.encode()
    root = int(re.search(rb"/Root (\d+) 0 R", rest).group(1))
    xref_pos = len(body_all)
    xref = f"xref\n0 {size}\n0000000000 65535 f \n"
    for i in range(1, size):
        xref += f"{offsets[i]:010d} 00000 n \n"
    trailer = (f"trailer\n<< /Size {size} /Root {root} 0 R /Encrypt {enc_num} 0 R "
               f"/ID [<{file_id.hex()}> <{file_id.hex()}>] >>\n"
               f"startxref\n{xref_pos}\n%%EOF\n")
    return body_all + xref.encode() + trailer.encode()


def make_s3():
    from PIL import Image, ImageDraw
    img = Image.new("RGB", (600, 800), (245, 242, 235))
    draw = ImageDraw.Draw(img)
    for i in range(12):
        draw.line([(60, 100 + i * 50), (540, 100 + i * 50)], fill=(120, 120, 120), width=2)
    draw.text((60, 40), "SCANNED PAGE (image, no text layer)", fill=(20, 20, 20))
    pages = [
        {"width": 600, "height": 800,
         "texts": [(50, 720, 24, "S3 Page 1 - text layer"),
                   (50, 680, 14, "Link to page 3 below")],
         "links": [((50, 600, 250, 640), 2)]},
        {"width": 600, "height": 800, "image": (600, 800, img.tobytes())},
        {"width": 600, "height": 800, "rotate": 90,
         "texts": [(50, 720, 24, "S3 Page 3 - rotated"),
                   (50, 680, 14, "Link back to page 1")],
         "links": [((50, 600, 250, 640), 0)]},
    ]
    data = make_pdf(pages, outline=[("Chapter 1", 0), ("Scanned", 1), ("Rotated", 2)])
    (OUT / "S3-目录链接旋转扫描.pdf").write_bytes(data)
    links, page_objs = parse_link_dests(data)
    check("S3 三页+双向内部链接", count_pages(data) == 3 and len(links) == 2
          and links[0][1] == page_objs[2] and links[1][1] == page_objs[0])
    check("S3 目录/旋转页", b"/Outlines" in data and b"/Rotate 90" in data)
    encrypted = encrypt_pdf(data, "owl1234")
    (OUT / "S3-密码保护-owl1234.pdf").write_bytes(encrypted)
    check("S3 加密样本带 Encrypt 字典", b"/Encrypt" in encrypted and b"/Filter /Standard" in encrypted)
    return {"pages": 3, "password": "owl1234"}


# ---------------------------------------------------------------- 记录载体
RECORD_FIELDS = ["case_id", "build", "device", "system", "workspace",
                 "sample_version", "precondition", "action", "expected",
                 "actual", "duration_ms", "repro_count", "evidence",
                 "log_id", "owner", "result"]
RESULTS = ["通过", "失败", "受阻", "不适用", "待测"]


def make_records():
    case_ids = ([f"{g}{n:02d}" for g, c in [("A", 6), ("B", 6), ("C", 8), ("D", 7),
                                            ("E", 8), ("F", 9), ("G", 6), ("H", 5),
                                            ("J", 12)] for n in range(1, c + 1)]
                + [f"T0{i}" for i in range(1, 7)])
    carrier_path = OUT.parent / "验收记录.json"
    existing = {}
    if carrier_path.exists():
        existing = {r["case_id"]: r for r in
                    json.loads(carrier_path.read_text(encoding="utf-8"))["records"]}
    records = []
    for case_id in case_ids:
        record = {field: "" for field in RECORD_FIELDS}
        record.update({"case_id": case_id, "sample_version": SAMPLE_VERSION,
                       "result": "待测"})
        record.update(existing.get(case_id, {}))
        records.append(record)
    carrier = {
        "fields": RECORD_FIELDS, "results": RESULTS,
        "blocking_standard": "数据丢失/错页写入/跨本串音/隐私外泄为最高级；"
                             "不可退出/工具失灵/跳转错误/恢复失败阻断对应版本",
        "records": records,
    }
    carrier_path.write_text(json.dumps(carrier, ensure_ascii=False, indent=2),
                            encoding="utf-8")
    with open(OUT.parent / "验收记录.csv", "w", newline="", encoding="utf-8") as f:
        writer = csv.DictWriter(f, fieldnames=RECORD_FIELDS)
        writer.writeheader()
        writer.writerows(records)
    matrix = {
        "priority": "目标 iPadOS 16.6 真机优先",
        "dimensions": {
            "input": ["指触", "Apple Pencil"],
            "orientation": ["横屏", "竖屏"],
            "window": ["全宽", "半屏", "紧凑"],
            "keyboard": ["开", "关"],
            "appearance": ["浅色", "深色"],
            "lifecycle": ["前台", "后台切换"],
            "network": ["无网", "慢网", "断网切换"],
            "extras": ["外接屏（按设备实际支持另记）", "笔身双击（按设备实际支持另记）"],
        },
        "combinations_note": "全组合过大：每用例至少跑 横屏全宽+笔、竖屏+指触、"
                             "紧凑半屏、深色、断网 五组，其余按风险抽样并在记录里写明",
    }
    (OUT.parent / "设备矩阵.json").write_text(
        json.dumps(matrix, ensure_ascii=False, indent=2), encoding="utf-8")
    errors = validate_records(carrier)
    check("J10 验收记录载体 73 用例字段齐全", not errors and len(records) == 73,
          str(errors))
    return carrier


def validate_records(carrier):
    errors = []
    for r in carrier["records"]:
        if set(r.keys()) != set(RECORD_FIELDS):
            errors.append(f"{r.get('case_id')} 字段不全")
        if r["result"] not in RESULTS:
            errors.append(f"{r['case_id']} 结果非法 {r['result']}")
        if r["result"] == "通过" and not (r["evidence"] and r["device"] and r["build"]):
            errors.append(f"{r['case_id']} 通过但缺证据/设备/构建")
    return errors


def main():
    OUT.mkdir(parents=True, exist_ok=True)
    make_s1()
    make_s2()
    make_s3()
    make_records()
    manifest = {"sample_version": SAMPLE_VERSION,
                "files": sorted(p.name for p in OUT.iterdir())}
    (OUT / "样本清单.json").write_text(
        json.dumps(manifest, ensure_ascii=False, indent=2), encoding="utf-8")
    print()
    if failures:
        print(f"FAIL {len(failures)} 项: {failures}")
        return 1
    print("PASS: J10 S1/S2/S3 样本 + 验收记录载体 + 设备矩阵就位")
    return 0


if __name__ == "__main__":
    sys.exit(main())
