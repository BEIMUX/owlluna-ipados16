"""J07 性能预算：基准样本生成器 + 时延/内存测量工具与记录。

基准负载：100 页 PDF、当前页 5000 笔、20 张压缩照片、一段 1080p 本地视频；
压力样本 500 页。测量在本机（非真机）跑样本解码/查询/图块键/缓存模拟，
记录如实标注设备与「非真机」；真机 p95 结论必须在目标 iPad 上用
OwlLatencyRecorder 采满 100 次后填入同一记录格式，样本不足不下结论。
"""
import json
import math
import platform
import random
import resource
import subprocess
import sys
import time
from pathlib import Path

HERE = Path(__file__).resolve().parent
OUT = HERE / "j-output" / "benchmark"
sys.path.insert(0, str(HERE))
from j_pdf import make_pdf, count_pages  # noqa: E402

BUDGETS = {"frame_p95_ms": 16.7, "ink_to_pixel_ms": 50,
           "panel_feedback_ms": 100, "hot_page_switch_ms": 300}
failures = []


def check(name, condition, detail=""):
    print(("PASS " if condition else "FAIL ") + name + (f"  {detail}" if detail and not condition else ""))
    if not condition:
        failures.append(name)


def percentile(samples, fraction):
    if not samples:
        return None
    ordered = sorted(samples)
    rank = fraction * (len(ordered) - 1)
    lo, hi = math.floor(rank), math.ceil(rank)
    if lo == hi:
        return ordered[lo]
    return ordered[lo] + (ordered[hi] - ordered[lo]) * (rank - lo)


def generate_samples():
    OUT.mkdir(parents=True, exist_ok=True)
    rng = random.Random(20261221)
    # 100 页 PDF（基准）+ 500 页（压力）
    for pages_count, name in [(100, "基准-100页.pdf"), (500, "压力-500页.pdf")]:
        pages = [{"width": 595, "height": 842,
                  "texts": [(50, 780, 18, f"Benchmark page {i + 1}"),
                            (50, 740, 12, "Lorem ipsum dolor sit amet " * 3)]}
                 for i in range(pages_count)]
        data = make_pdf(pages)
        (OUT / name).write_bytes(data)
        check(f"J07 {name} 页数", count_pages(data) == pages_count)
    # 当前页 5000 笔
    strokes = []
    for i in range(5000):
        x, y = rng.uniform(0, 560), rng.uniform(0, 800)
        strokes.append({"id": i, "width": rng.choice([0.5, 1.25, 2.5, 5]),
                        "points": [[x + j * 3, y + math.sin(j) * 4] for j in range(12)]})
    (OUT / "基准-当前页5000笔.json").write_text(json.dumps(strokes), encoding="utf-8")
    check("J07 5000 笔样本", len(strokes) == 5000)
    # 20 张压缩照片
    from PIL import Image, ImageDraw
    photos = OUT / "photos"
    photos.mkdir(exist_ok=True)
    for i in range(20):
        img = Image.new("RGB", (1600, 1200),
                        (rng.randint(60, 220), rng.randint(60, 220), rng.randint(60, 220)))
        draw = ImageDraw.Draw(img)
        for _ in range(40):
            x, y = rng.randint(0, 1500), rng.randint(0, 1100)
            draw.ellipse([x, y, x + rng.randint(30, 200), y + rng.randint(30, 200)],
                         fill=(rng.randint(0, 255), rng.randint(0, 255), rng.randint(0, 255)))
        img.save(photos / f"photo-{i:02d}.jpg", quality=72)
    check("J07 20 张压缩照片", len(list(photos.glob("*.jpg"))) == 20)
    # 1080p 本地视频（10 秒段）
    video = OUT / "基准-1080p.mp4"
    if not video.exists():
        subprocess.run(["ffmpeg", "-y", "-hide_banner", "-loglevel", "error",
                        "-f", "lavfi", "-i", "testsrc2=size=1920x1080:rate=30:duration=10",
                        "-f", "lavfi", "-i", "sine=frequency=330:duration=10",
                        "-c:v", "libx264", "-preset", "veryfast", "-pix_fmt", "yuv420p",
                        "-c:a", "aac", "-shortest", str(video)], check=True)
    probe = subprocess.run(["ffprobe", "-v", "error", "-select_streams", "v:0",
                            "-show_entries", "stream=width,height", "-of", "csv=p=0",
                            str(video)], capture_output=True, text=True)
    check("J07 1080p 视频段", probe.stdout.strip() == "1920,1080", probe.stdout)
    return strokes


def measure(strokes):
    records = []

    def timed(name, budget_key, fn, rounds=120):
        samples = []
        for _ in range(rounds):
            start = time.perf_counter()
            fn()
            samples.append((time.perf_counter() - start) * 1000)
        p95 = percentile(samples, 0.95)
        records.append({
            "metric": name, "budget_ms": BUDGETS[budget_key],
            "samples": len(samples), "p50_ms": round(percentile(samples, 0.5), 3),
            "p95_ms": round(p95, 3),
            "verdict": ("within" if p95 <= BUDGETS[budget_key] else "over")
                       if len(samples) >= 100 else "insufficient",
            "note": "本机模拟路径，非真机帧耗时；真机结论待目标 iPad 采满 100 次",
        })
        return p95

    # 热切页模拟：解析当前页 5000 笔并建空间索引
    raw = (OUT / "基准-当前页5000笔.json").read_bytes()
    def hot_switch():
        data = json.loads(raw)
        index = {}
        for s in data:
            x, y = s["points"][0]
            index.setdefault((int(x // 512), int(y // 512)), []).append(s["id"])
        return index
    timed("热切页模拟(5000笔解析+索引)", "hot_page_switch_ms", hot_switch)

    # 图块键核对：512 图块、页/层修订/倍率级/位置；可见区+邻近一圈
    def tile_keys(page_id, layer_rev, zoom_level, rect, tile=512):
        min_x = math.floor(rect[0] / tile) - 1
        max_x = math.floor(rect[2] / tile) + 1
        min_y = math.floor(rect[1] / tile) - 1
        max_y = math.floor(rect[3] / tile) + 1
        return [(page_id, layer_rev, zoom_level, x, y)
                for x in range(min_x, max_x + 1) for y in range(min_y, max_y + 1)]
    keys = tile_keys("page-1", 3, 2, (0, 0, 512, 512))
    check("J07 512图块键 可见区+一圈=16", len(keys) == 16
          and all(k[1] == 3 and k[2] == 2 for k in keys))
    # 层修订变化 => 键全变，旧图块不会命中
    keys_new = tile_keys("page-1", 4, 2, (0, 0, 512, 512))
    check("J07 层修订进键 旧块失效", set(keys).isdisjoint(keys_new))
    timed("图块键生成(可见区+一圈)", "frame_p95_ms",
          lambda: tile_keys("page-1", 3, 2, (0, 0, 1194, 834)))

    # 面板开关 500 次内存模拟：反复建/毁面板状态对象
    baseline = resource.getrusage(resource.RUSAGE_SELF).ru_maxrss
    panels = []
    for i in range(500):
        panels.append({"kind": "layers", "rows": list(range(50)), "id": i})
        panels.pop()
    after = resource.getrusage(resource.RUSAGE_SELF).ru_maxrss
    growth = (after - baseline) / baseline if baseline else 0
    records.append({
        "metric": "连续开关面板500次内存", "budget": "增长 ≤15%",
        "baseline_kb": baseline, "after_kb": after,
        "growth": round(growth, 4),
        "verdict": "within" if growth <= 0.15 else "over",
        "note": "本机 ru_maxrss 峰值口径，非真机常驻内存",
    })
    check("J07 面板500次内存增长≤15%(本机口径)", growth <= 0.15, f"{growth:.2%}")
    return records


def main():
    strokes = generate_samples()
    records = measure(strokes)
    report = {
        "sample": {"pdf_pages": 100, "stress_pdf_pages": 500,
                   "strokes_on_current_page": 5000, "photos": 20,
                   "video": "1920x1080"},
        "budgets": BUDGETS,
        "environment": {"device": platform.machine(), "system": platform.platform(),
                        "note": "非真机；真机记录须含机型/温度/剩余空间/刷新率/页复杂度"},
        "records": records,
    }
    (OUT / "性能测量记录.json").write_text(
        json.dumps(report, ensure_ascii=False, indent=2), encoding="utf-8")
    for r in records:
        print(f"  {r['metric']}: p95={r.get('p95_ms', r.get('growth'))} "
              f"budget={r.get('budget_ms', r.get('budget'))} verdict={r['verdict']}")
    print()
    if failures:
        print(f"FAIL {len(failures)} 项: {failures}")
        return 1
    print("PASS: J07 基准/压力样本 + 图块键核对 + 时延内存测量记录就位")
    return 0


if __name__ == "__main__":
    sys.exit(main())
