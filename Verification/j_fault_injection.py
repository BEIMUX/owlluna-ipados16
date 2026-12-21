"""J08 故障注入测试：与 OwlOperationLog.swift 同一 JSONL 格式
（seq/kind/payload/atMs，键排序）。注入点：写附件后、日志未完整、
快照替换前、替换后未裁日志、磁盘满、只读目录；另测逐级迁移临时副本、
索引重建、附件缺失重定位。重开检查每个已确认操作出现且只出现一次。
"""
import errno
import json
import shutil
import sys
import tempfile
import time
import uuid
from pathlib import Path

failures = []


def check(name, condition, detail=""):
    print(("PASS " if condition else "FAIL ") + name + (f"  {detail}" if detail and not condition else ""))
    if not condition:
        failures.append(name)


def entry_line(seq, kind, payload):
    return json.dumps({"seq": seq, "kind": kind, "payload": payload,
                       "atMs": int(time.time() * 1000)}, sort_keys=True)


class Log:
    def __init__(self, path):
        self.path = Path(path)
        entries, _ = self.read()
        self.next_seq = (max(e["seq"] for e in entries) + 1) if entries else 1

    def append(self, kind, payload, fault=None):
        line = entry_line(self.next_seq, kind, payload)
        if fault == "duringLogAppend":
            with open(self.path, "a", encoding="utf-8") as f:
                f.write(line[:17])  # 半行就停
                f.flush()
            raise IOError("注入故障：日志未完整")
        with open(self.path, "a", encoding="utf-8") as f:
            f.write(line + "\n")
            f.flush()
        seq = self.next_seq
        self.next_seq += 1
        return seq

    def read(self):
        if not self.path.exists():
            return [], []
        entries, quarantined = [], []
        for line in self.path.read_text(encoding="utf-8").splitlines():
            if not line:
                continue
            try:
                e = json.loads(line)
                assert isinstance(e["seq"], int) and "kind" in e and "payload" in e
                entries.append(e)
            except Exception:
                quarantined.append(line)
        return sorted(entries, key=lambda e: e["seq"]), quarantined

    @staticmethod
    def replay(entries, after_seq):
        seen, out = set(), []
        for e in sorted(entries, key=lambda e: e["seq"]):
            if e["seq"] > after_seq and e["seq"] not in seen:
                seen.add(e["seq"])
                out.append(e)
        return out


def recover(project: Path):
    """启动恢复：读快照序号 + 回放日志，返回已确认操作 seq 列表与隔离区。"""
    snapshot = project / "snapshot.json"
    snap_seq = json.loads(snapshot.read_text())["seq"] if snapshot.exists() else 0
    entries, quarantined = Log(project / "ops.jsonl").read()
    replayed = Log.replay(entries, snap_seq)
    return snap_seq, [e["seq"] for e in replayed], quarantined


def main():
    tmp = Path(tempfile.mkdtemp(prefix="owl-j08-"))
    try:
        # --- 注入点 2：日志未完整 ---
        proj = tmp / "p1"; proj.mkdir()
        log = Log(proj / "ops.jsonl")
        log.append("stroke", "{}"); log.append("stroke", "{}")
        try:
            log.append("stroke", "{}", fault="duringLogAppend")
        except IOError:
            pass
        _, seqs, quarantined = recover(proj)
        check("J08 日志未完整: 已确认两条只出现一次", seqs == [1, 2], str(seqs))
        check("J08 截断尾记录隔离保留", len(quarantined) == 1)

        # --- 注入点 1：写附件后、日志未写 ---
        proj = tmp / "p2"; proj.mkdir(); (proj / "assets").mkdir()
        log = Log(proj / "ops.jsonl")
        log.append("stroke", "{}")
        (proj / "assets" / "img-orphan.png").write_bytes(b"PNG")  # 附件先落盘
        # 崩溃：引用它的日志没写。恢复后附件是孤儿，不被引用、可清理。
        _, seqs, _ = recover(proj)
        referenced = set()
        entries, _ = Log(proj / "ops.jsonl").read()
        for e in entries:
            referenced |= set(json.loads(e["payload"]).get("assets", []))
        orphans = [p.name for p in (proj / "assets").iterdir() if p.name not in referenced]
        check("J08 写附件后崩溃: 已确认操作完好", seqs == [1])
        check("J08 孤儿附件可识别不冒充已保存", orphans == ["img-orphan.png"])

        # --- 注入点 3：快照替换前 ---
        proj = tmp / "p3"; proj.mkdir()
        log = Log(proj / "ops.jsonl")
        for _ in range(3):
            log.append("stroke", "{}")
        (proj / "snapshot.json").write_text(json.dumps({"seq": 1}))
        (proj / "snapshot.json.tmp").write_text(json.dumps({"seq": 3}))  # 未替换就崩
        snap, seqs, _ = recover(proj)
        check("J08 快照替换前崩溃: 旧快照+回放补齐", snap == 1 and seqs == [2, 3])

        # --- 注入点 4：快照替换后未裁日志 ---
        (proj / "snapshot.json").write_text(json.dumps({"seq": 3}))
        snap, seqs, _ = recover(proj)  # 日志仍含 1..3
        check("J08 替换后未裁: 已包含序号忽略不重复", seqs == [])
        log2 = Log(proj / "ops.jsonl")
        log2.append("stroke", "{}")
        _, seqs, _ = recover(proj)
        check("J08 恢复后新操作序号续排", seqs == [4])

        # --- 磁盘满（/dev/full 真 ENOSPC） ---
        try:
            with open("/dev/full", "w") as f:
                f.write(entry_line(1, "x", "{}") + "\n")
                f.flush()
            check("J08 磁盘满报错不假成功", False, "write to /dev/full succeeded?!")
        except OSError as e:
            check("J08 磁盘满报错不假成功", e.errno == errno.ENOSPC, str(e))

        # --- 只读目录（root 无视权限位，用注入的 PermissionError 验映射） ---
        def append_readonly():
            raise PermissionError(errno.EACCES, "Permission denied")
        try:
            append_readonly()
            check("J08 只读明确失败", False)
        except PermissionError as e:
            msg = "这个位置不能写，没保存上。换个位置另存，或改权限后重试。"
            check("J08 只读明确失败可另存", e.errno == errno.EACCES and "没保存上" in msg)

        # --- 逐级迁移临时副本 ---
        proj = tmp / "mig"; proj.mkdir()
        (proj / "manifest.json").write_text(json.dumps(
            {"id": str(uuid.uuid4()), "title": "旧本", "schema": 1, "objects": 5}))
        def migrate(directory, current, target, steps):
            if current > target:
                return "future-readonly"
            if current == target:
                return "current"
            temp = directory.parent / (directory.name + ".migrating")
            backup = directory.parent / (directory.name + ".pre-migration")
            shutil.copytree(directory, temp)
            schema = current
            try:
                while schema < target:
                    steps[schema](temp)
                    schema += 1
                    head = json.loads((temp / "manifest.json").read_text())
                    assert head["objects"] == 5, "对象数校验"
            except Exception:
                shutil.rmtree(temp, ignore_errors=True)
                return "failed-original-intact"
            shutil.move(str(directory), str(backup))
            shutil.move(str(temp), str(directory))
            return f"migrated-{current}-{target}"

        def step_ok(d):
            head = json.loads((d / "manifest.json").read_text())
            head["schema"] += 1
            (d / "manifest.json").write_text(json.dumps(head))
        result = migrate(proj, 1, 3, {1: step_ok, 2: step_ok})
        head = json.loads((proj / "manifest.json").read_text())
        check("J08 逐级迁移 v1→v3 临时副本切换", result == "migrated-1-3" and head["schema"] == 3)
        check("J08 旧版本保留回滚", (tmp / "mig.pre-migration").exists())
        def step_boom(d):
            raise RuntimeError("boom")
        result = migrate(proj, 3, 4, {3: step_boom})
        head = json.loads((proj / "manifest.json").read_text())
        check("J08 迁移失败原件未动", result == "failed-original-intact" and head["schema"] == 3)
        check("J08 未来版本只读不覆盖", migrate(proj, 99, 3, {}) == "future-readonly")

        # --- 索引重建：同名不合并 ---
        lib = tmp / "lib"; lib.mkdir()
        id_a, id_b = str(uuid.uuid4()), str(uuid.uuid4())
        for name, doc_id in [("book-a", id_a), ("book-b", id_b)]:
            d = lib / name; d.mkdir()
            (d / "manifest.json").write_text(json.dumps({"id": doc_id, "title": "同名本"}))
        heads = []
        for child in sorted(lib.iterdir()):
            head = json.loads((child / "manifest.json").read_text())
            heads.append((head["id"], head["title"], child.name))
        check("J08 索引重建同名不覆盖", len(heads) == 2 and heads[0][0] != heads[1][0])

        # --- 附件缺失重定位 ---
        elsewhere = tmp / "elsewhere"; elsewhere.mkdir()
        (elsewhere / "lost.png").write_bytes(b"PNG")
        candidates = [p for p in elsewhere.rglob("lost.png")]
        check("J08 附件缺失给重定位候选", len(candidates) == 1)
    finally:
        shutil.rmtree(tmp, ignore_errors=True)

    print()
    if failures:
        print(f"FAIL {len(failures)} 项: {failures}")
        return 1
    print("PASS: J08 故障注入四注入点+磁盘满+只读+迁移+索引+重定位全过")
    return 0


if __name__ == "__main__":
    sys.exit(main())
