"""Verify the final device artifact without installing or signing it."""
import hashlib
import io
import plistlib
import struct
import sys
import zipfile

expected = {
    "Payload/OwlLuna.app/": "org.owlluna.community.legacy16full.OwlLuna",
    "Payload/OwlLuna.app/PlugIns/OwlLunaWidgets.appex/": "org.owlluna.community.legacy16full.OwlLuna.OwlLunaWidgets",
}
ipa, version = sys.argv[1:]
raw = open(ipa, "rb").read()


def minimum_ios(binary):
    # Build-Legacy builds a single ARM64 slice with LC_BUILD_VERSION.
    assert struct.unpack_from("<II", binary) == (0xFEEDFACF, 0x0100000C)
    commands, size = struct.unpack_from("<II", binary, 16)
    end = 32 + size
    assert end <= len(binary)
    offset = 32
    for _ in range(commands):
        assert offset + 8 <= end
        opcode, length = struct.unpack_from("<II", binary, offset)
        assert length >= 8 and offset + length <= end
        if opcode == 0x32:
            assert length >= 24
            platform, minimum = struct.unpack_from("<II", binary, offset + 8)
            assert platform == 2, platform
            return minimum >> 16, minimum >> 8 & 255, minimum & 255
        offset += length
    raise AssertionError("Missing LC_BUILD_VERSION")


with zipfile.ZipFile(io.BytesIO(raw)) as archive:
    assert archive.testzip() is None
    for path, identifier in expected.items():
        info = plistlib.loads(archive.read(path + "Info.plist"))
        assert info["CFBundleIdentifier"] == identifier, info["CFBundleIdentifier"]
        assert info["MinimumOSVersion"] in {"16.6", "16.6.0"}, info["MinimumOSVersion"]
        assert info["CFBundleVersion"] == version, info["CFBundleVersion"]
        assert minimum_ios(archive.read(path + info["CFBundleExecutable"])) == (16, 6, 0)
        assert "iPhoneOS" in info["CFBundleSupportedPlatforms"]
        print(f"{path}: iOS 16.6 / ARM64 / build {version}")
    assert any(name.startswith("Payload/OwlLuna.app/zh-Hans.lproj/")
               and not name.endswith("/") for name in archive.namelist())
print(f"{len(raw)} bytes, SHA-256 {hashlib.sha256(raw).hexdigest()}")
