import copy
import unittest

from check_release_assets import required_assets, validate


class ReleaseAssetsTests(unittest.TestCase):
    def setUp(self):
        self.release = {
            "tagName": "v2.0.0-rc.1",
            "isPrerelease": True,
            "assets": [{"name": name, "size": 123, "state": "uploaded"}
                       for name in required_assets("2.0.0")],
        }

    def test_accepts_complete_prerelease_and_stable_release(self):
        validate(self.release, "v2.0.0-rc.1")
        self.release.update(tagName="v2.0.0", isPrerelease=False)
        validate(self.release, "v2.0.0")

    def test_contract_covers_requested_downloads(self):
        self.assertEqual({
            "subnetdesk-2.0.0-x86_64-portable.zip",
            "subnetdesk-2.0.0-x86_64.exe",
            "subnetdesk-2.0.0-x86_64.msi",
            "subnetdesk-2.0.0-aarch64.dmg",
            "subnetdesk-controller-2.0.0-x86_64.exe",
            "subnetdesk-controller-2.0.0-aarch64.dmg",
        }, required_assets("2.0.0"))

    def test_requires_every_platform_and_architecture(self):
        for asset in self.release["assets"]:
            with self.subTest(asset=asset["name"]):
                release = copy.deepcopy(self.release)
                release["assets"].remove(asset)
                with self.assertRaisesRegex(ValueError, "Missing release downloads"):
                    validate(release, "v2.0.0-rc.1")

    def test_rejects_empty_or_unfinished_uploads(self):
        for change in ({"size": 0}, {"state": "new"}):
            release = copy.deepcopy(self.release)
            release["assets"][0].update(change)
            with self.assertRaisesRegex(ValueError, "Incomplete release downloads"):
                validate(release, "v2.0.0-rc.1")

    def test_rejects_wrong_release_and_prerelease_flags(self):
        with self.assertRaisesRegex(ValueError, "published tag"):
            validate(self.release, "v2.0.0-rc.2")
        self.release["isPrerelease"] = False
        with self.assertRaisesRegex(ValueError, "prerelease flag"):
            validate(self.release, "v2.0.0-rc.1")


if __name__ == "__main__":
    unittest.main()
