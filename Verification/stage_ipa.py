"""Stage a validated, versioned device build for delivery on the macOS builder."""
import hashlib
import json
import os
from pathlib import Path
import re
import subprocess
import sys


def revision():
    def git(*args):
        return subprocess.check_output(["git", *args], text=True).strip()

    sha = git("rev-parse", "--verify", "HEAD")
    if not re.fullmatch("[0-9a-f]{40}", sha):
        raise ValueError("Invalid checkout revision")
    for key in ("GITHUB_SHA", "CM_COMMIT"):
        expected = os.environ.get(key)
        if expected and expected != sha:
            raise ValueError(f"{key} disagrees with checked-out commit")
    if git("status", "--porcelain", "--untracked-files=no"):
        raise ValueError("Tracked files changed during build")
    return sha


def stage(ipa, build, sha, directory):
    if not re.fullmatch(r"[1-9][0-9]*", build) or not re.fullmatch("[0-9a-f]{40}", sha):
        raise ValueError("Expected build number and full source revision")
    # Validate both binaries before making either artifact available.
    verifier = Path(__file__).with_name("verify_release_ipa.py")
    subprocess.run([sys.executable, "-I", str(verifier), str(ipa), build], check=True)
    raw = ipa.read_bytes()
    digest = hashlib.sha256(raw).hexdigest()
    directory.mkdir(parents=True, exist_ok=True)
    name = f"OwlLuna-Build{build}-iPadOS16.6-{sha[:12]}-unsigned"
    target = directory / (name + ".ipa")
    record = dict(file=target.name, build=build, commit=sha, platform="iphoneos",
                  minimum_ios="16.6", arch="arm64", signing="disabled",
                  sha256=digest, bytes=len(raw))
    with target.open("xb") as stream:
        stream.write(raw)
    with (directory / (name + ".json")).open("x", encoding="utf-8") as stream:
        json.dump(record, stream, indent=2)
        stream.write("\n")
    print(f"STAGED {target.name} ({sha})")
    return record


if __name__ == "__main__":
    stage(Path(sys.argv[1]), sys.argv[2], revision(), Path("release"))
