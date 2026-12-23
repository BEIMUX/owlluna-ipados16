"""Check app and widget versions before invoking Xcode, including on Linux."""
import os
from pathlib import Path
import re


def project_version(project, branch=""):
    versions = []
    for path in ("Config/Info.plist", "Config/OwlLunaWidgets-Info.plist"):
        matches = []
        for settings in re.findall(r"buildSettings\s*=\s*\{(.*?)\n\s*\};", project, re.S):
            if re.search(r'\bINFOPLIST_FILE\s*=\s*"?' + re.escape(path) + r'"?\s*;', settings):
                matches.extend(re.findall(r'\bCURRENT_PROJECT_VERSION\s*=\s*([1-9]\d*)\s*;', settings))
        if len(matches) != 2:
            raise ValueError(f"{path} 需要两个版本配置")
        versions.extend(matches)
    if len(set(versions)) != 1:
        raise ValueError(f"应用和小组件版本不一致 {versions}")
    version = versions[0]
    prefix = "codex/ipad16-build"
    if branch.startswith(prefix) and branch != prefix + version:
        raise ValueError(f"分支 {branch} 与工程版本 {version} 不一致")
    return version


if __name__ == "__main__":
    root = Path(__file__).resolve().parents[1]
    print(project_version((root / "OwlLuna.xcodeproj/project.pbxproj").read_text(),
                          os.getenv("GITHUB_REF_NAME", "")))
