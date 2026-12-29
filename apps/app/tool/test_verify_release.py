"""Check version gating with simulated build-tools output."""
import re
import unittest
from pathlib import Path
from unittest.mock import patch

import verify_release


class ReleaseVersionTest(unittest.TestCase):
    def test_manifest_must_match_both_parts_of_the_app_version(self):
        spec = (Path(__file__).resolve().parents[1] / "pubspec.yaml").read_text()
        version, code = re.search(r"^version: (\S+)\+(\d+)$", spec, re.M).groups()
        manifest = (
            'com.google.mlkit.vision.DEPENDENCIES barcode_ui '
            '"org.mozufu.pirc.IconDark" "org.mozufu.pirc.IconLight"'
        )

        def check(name, number):
            badge = (
                f"package: name='org.mozufu.pirc' versionCode='{number}' "
                f"versionName='{name}'"
            )
            with patch.object(verify_release, "run", side_effect=[badge, manifest]):
                verify_release.verify_manifest(Path("aapt2"), Path("app.apk"), "standard")

        check(version, code)
        for name, number in [(version + "-other", code), (version, str(int(code) + 1))]:
            with self.subTest(name=name, number=number), self.assertRaisesRegex(SystemExit, "version"):
                check(name, number)
