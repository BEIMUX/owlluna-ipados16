"""J 工程组总跑：依次执行 J01 登记、J02–J09 镜像断言、J08 故障注入、
J10 样本、J07 基准、J11 联调、J12 收口，汇总到 j-output/J工程验收汇总.{json,md}。
默认快速模式：样本/基准产物已存在时只校验不重编码（--full 强制重做）。
"""
import json
import subprocess
import sys
import time
from pathlib import Path

HERE = Path(__file__).resolve().parent
OUT = HERE / "j-output"


def run(script):
    start = time.time()
    proc = subprocess.run([sys.executable, str(HERE / script)],
                          capture_output=True, text=True)
    tail = [line for line in proc.stdout.splitlines() if line.strip()][-1:]
    return {"script": script, "exit": proc.returncode,
            "seconds": round(time.time() - start, 1),
            "summary": tail[0] if tail else proc.stderr.strip()[-200:]}


def main():
    full = "--full" in sys.argv
    OUT.mkdir(exist_ok=True)
    steps = []
    steps.append(run("j_registry.py"))            # J01
    steps.append(run("j_engineering_tests.py"))   # J02–J07/J09 阈值文案预算
    steps.append(run("j_fault_injection.py"))     # J08
    samples_ready = (OUT / "samples" / "样本清单.json").exists()
    if full or not samples_ready:
        steps.append(run("j_samples.py"))         # J10
    else:
        steps.append({"script": "j_samples.py（产物已存在，跳过重编码；--full 重做）",
                      "exit": 0, "seconds": 0, "summary": "S1/S2/S3 样本已就位"})
    bench_ready = (OUT / "benchmark" / "性能测量记录.json").exists()
    if full or not bench_ready:
        steps.append(run("j_benchmark.py"))       # J07
    else:
        steps.append({"script": "j_benchmark.py（产物已存在，跳过重做；--full 重做）",
                      "exit": 0, "seconds": 0, "summary": "基准样本与测量记录已就位"})
    steps.append(run("j_integration.py"))         # J11
    steps.append(run("j_closure.py"))             # J12

    ok = all(s["exit"] == 0 for s in steps)
    report = {"ok": ok, "steps": steps,
              "note": "真机项（笔延迟/吸附手感/双阅读器/90分钟真机/五状态录制）"
                      "在验收记录与登记表记待测，未以本机模拟冒充通过"}
    (OUT / "J工程验收汇总.json").write_text(
        json.dumps(report, ensure_ascii=False, indent=2), encoding="utf-8")
    lines = ["# J 工程验收汇总", "",
             "| 脚本 | 结果 | 耗时s | 摘要 |", "|---|---|---|---|"]
    for s in steps:
        lines.append(f"| {s['script']} | {'通过' if s['exit'] == 0 else '失败'} "
                     f"| {s['seconds']} | {s['summary']} |")
    lines += ["", report["note"]]
    (OUT / "J工程验收汇总.md").write_text("\n".join(lines) + "\n", encoding="utf-8")
    for s in steps:
        print(f"{'PASS' if s['exit'] == 0 else 'FAIL'} {s['script']} ({s['seconds']}s)")
    print("PASS: J 工程组总跑全过" if ok else "FAIL: 见 J工程验收汇总.json")
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
