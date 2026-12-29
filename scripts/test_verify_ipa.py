"""Synthetic ZIP fixtures exercise the verifier only, never distributed as IPAs."""
import contextlib
import io
import plistlib
import struct
import tempfile
import unittest
import zipfile
from pathlib import Path

from verify_ipa import verify

class VerifyTests(unittest.TestCase):
    def run_fixture(self, platform=2, signature=False, cpu=0x0100000C, unsafe=False):
        with tempfile.TemporaryDirectory() as d:
            p = Path(d) / "fixture.zip"
            prefix = "Payload/iThermalPro.app/"
            info = {"CFBundleIdentifier": "local.pradeep.ithermalpro", "CFBundlePackageType": "APPL", "CFBundleExecutable": "iThermalPro"}
            # Only enough header bytes to exercise validation. Not a runnable app.
            header = struct.pack("<8I", 0xFEEDFACF, cpu, 0, 2, 1, 24, 0, 0)
            cmd = struct.pack("<6I", 0x32, 24, platform, 0, 0, 0)
            with zipfile.ZipFile(p, "w") as z:
                z.writestr(prefix + "Info.plist", plistlib.dumps(info))
                z.writestr(prefix + "iThermalPro", header + cmd)
                if signature: z.writestr(prefix + "embedded.mobileprovision", "fixture")
                if unsafe: z.writestr(prefix + "../bad", "fixture")
            with contextlib.redirect_stdout(io.StringIO()):
                verify(p)

    def test_device_structure(self): self.run_fixture()
    def test_reject_simulator(self):
        with self.assertRaises(AssertionError): self.run_fixture(platform=7)
    def test_reject_wrong_arch(self):
        with self.assertRaises(AssertionError): self.run_fixture(cpu=0x01000007)
    def test_reject_profile(self):
        with self.assertRaises(AssertionError): self.run_fixture(signature=True)
    def test_reject_traversal(self):
        with self.assertRaises(AssertionError): self.run_fixture(unsafe=True)

if __name__ == "__main__":
    unittest.main()
