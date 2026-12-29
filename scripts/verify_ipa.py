"""Check package structure and device Mach-O architecture; does not certify installability."""
import plistlib
import struct
import sys
import zipfile
from pathlib import PurePosixPath

def verify(path):
    with zipfile.ZipFile(path) as archive:
        assert archive.testzip() is None, "CRC failure"
        names = archive.namelist()
        assert all(not PurePosixPath(n).is_absolute() and ".." not in PurePosixPath(n).parts for n in names)
        root = "Payload/iThermalPro.app/"
        assert all(n == "Payload/" or n.startswith(root) for n in names)
        info = plistlib.loads(archive.read(root + "Info.plist"))
        assert info["CFBundleIdentifier"] == "local.pradeep.ithermalpro"
        assert info["CFBundlePackageType"] == "APPL"
        binary = archive.read(root + info["CFBundleExecutable"])
        magic, cpu, _, filetype, commands, _, _, _ = struct.unpack_from("<8I", binary)
        assert magic == 0xFEEDFACF and cpu == 0x0100000C and filetype == 2, "Expected arm64 executable"
        off = 32
        platforms = set()
        for _ in range(commands):
            cmd, length = struct.unpack_from("<II", binary, off)
            assert length >= 8 and off + length <= len(binary)
            if cmd == 0x32:  # LC_BUILD_VERSION
                platforms.add(struct.unpack_from("<I", binary, off + 8)[0])
            off += length
        assert platforms == {2}, f"Expected iOS device platform, got {platforms}"
        assert not any(n.endswith("embedded.mobileprovision") or "/_CodeSignature/" in n for n in names)
        print("IPA verification passed: iOS arm64 executable, expected bundle, no embedded provisioning profile/signature directory.")

if __name__ == "__main__":
    verify(sys.argv[1])
