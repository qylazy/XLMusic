"""Offline smoke tests. All keys, configuration and archives are temporary."""
import base64
import json
import os
from pathlib import Path
import runpy
import stat
import subprocess
import tempfile
import unittest


SCRIPT = Path(__file__).resolve().parents[3] / "scripts/xl-release"
REPO = "QingyChen/XLMusic"


class LocalRelease(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.signer = runpy.run_path(str(SCRIPT))["build_signer"]()

    def test_rejects_misconfigured_flutter_binary(self):
        check = runpy.run_path(str(SCRIPT))["verify_player_config"]
        public = "test-only-public-key"
        image = self.work / "App"
        for text in ["plain", REPO, public]:
            image.write_text(text)
            with self.assertRaises(ValueError):
                check(image, public)
        image.write_text(REPO + "\0" + public)
        check(image, public)

    def setUp(self):
        temp = tempfile.TemporaryDirectory(prefix="xlrelease test ")
        self.addCleanup(temp.cleanup)
        self.work = Path(temp.name)
        self.home = self.work / "keys"
        self.seed = self.home / "ed25519.seed"
        self.config = self.home / "defines.json"
        self.xcconfig = self.work / "XLUpdates.xcconfig"
        self.cli = [SCRIPT, "--home", self.home, "--xcconfig", self.xcconfig]

    def invoke(self, *cmd, data=b"", success=True, **variables):
        env = os.environ.copy()
        for name in ("XL_RELEASE_PUBLIC_KEY", "XL_RELEASE_SEED", "XL_RELEASE_BUILD"):
            env.pop(name, None)
        result = subprocess.run(cmd, cwd=self.work, env={**env, **variables},
                                input=data, capture_output=True)
        self.assertEqual(result.returncode == 0, success, result.stderr.decode())
        return result.stdout

    def test_setup_never_replaces_or_exposes_private_material(self):
        output = self.invoke(*self.cli, "setup")
        seed = self.seed.read_bytes().strip()
        self.assertEqual(len(base64.b64decode(seed, validate=True)), 32)
        self.assertEqual(stat.S_IMODE(self.home.stat().st_mode), 0o700)
        self.assertEqual(stat.S_IMODE(self.seed.stat().st_mode), 0o600)
        self.assertNotIn(seed, output + self.config.read_bytes() + self.xcconfig.read_bytes())
        self.invoke(*self.cli, "setup", success=False)
        self.assertEqual(self.seed.read_bytes().strip(), seed)
        self.seed.chmod(0o644)
        self.invoke(*self.cli, "configure", success=False)
        self.seed.chmod(0o600)
        self.seed.rename(self.work / "link-target")
        self.seed.symlink_to(self.work / "link-target")
        self.invoke(*self.cli, "configure", success=False)

    def test_configuration_preserves_padding_and_escapes_each_slash(self):
        # Public fixture chosen for the double slash in the derived public key.
        self.home.mkdir(mode=0o700)
        self.seed.write_bytes(base64.b64encode(b"\x00\x0b" + bytes(30)))
        self.seed.chmod(0o600)
        self.invoke(*self.cli, "configure")
        public = "+7sb8VYG9Vrf//Bw5Kv/j10mMZEst3wiReFyaErJmgA="
        self.assertEqual(json.loads(self.config.read_bytes()), {
            "XL_GITHUB_REPO": REPO,
            "XL_GITHUB_PRIVATE": True,
            "XL_UPDATE_PUBLIC_KEY": public,
        })
        self.assertEqual(self.xcconfig.read_text(),
                         "XLMUSIC_UPDATE_PUBLIC_KEY = " + public.replace("/", "/$()") + "\n")

    def test_sign_and_verify_without_private_key(self):
        self.invoke(*self.cli, "setup")
        seed = self.seed.read_bytes()
        public = json.loads(self.config.read_bytes())["XL_UPDATE_PUBLIC_KEY"]
        key = dict(XL_RELEASE_PUBLIC_KEY=public)
        archive = self.work / "fixture.zip"
        archive.write_bytes(b"fixture")
        notes = self.work / "notes.txt"
        notes.write_text("更新公告", encoding="utf-8")
        manifest = self.work / "xlmusic-update.json"
        sign = [self.signer, REPO, "1.2.3", notes, f"macos-arm64={archive}"]
        verify = [self.signer, "--verify", REPO, manifest]
        self.seed.unlink()
        manifest.write_bytes(self.invoke(*sign, data=seed, **key))
        old = json.loads(self.invoke(*verify, **key))
        self.assertNotIn("sparkle", old["assets"][0])
        self.invoke(*sign, data=seed, XL_RELEASE_BUILD="0", success=False, **key)
        manifest.write_bytes(self.invoke(*sign, f"macos-x64={archive}", data=seed,
                                         XL_RELEASE_BUILD="12", **key))
        result = json.loads(self.invoke(*verify, **key))
        self.assertEqual(result["notes"], "更新公告")
        first, second = result["assets"]
        self.assertEqual(first["sparkle"], second["sparkle"])
        self.assertEqual(first["sparkle"]["build"], 12)
        self.assertEqual(first["sparkle"]["length"], len(archive.read_bytes()))
        archive.write_bytes(b"changed")
        self.invoke(*verify, success=False, **key)


if __name__ == "__main__":
    unittest.main()
