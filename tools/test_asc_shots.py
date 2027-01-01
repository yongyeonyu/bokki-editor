"""Offline checks for screenshot replacement. No credentials or network."""
import contextlib
import hashlib
import io
import tempfile
import unittest
from pathlib import Path
from unittest.mock import Mock

import asc


class ScreenshotTests(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.files = [Path(directory.name) / f"ipad-{n}.png" for n in range(3)]
        for path in self.files:
            path.write_bytes(path.name.encode())

    def shot(self, path, identifier="old"):
        return {"id": identifier, "attributes": {
            "fileName": path.name,
            "sourceFileChecksum": hashlib.md5(path.read_bytes(), usedforsecurity=False).hexdigest(),
            "assetDeliveryState": {"state": "COMPLETE"}}}

    def test_resume(self):
        before = [self.shot(self.files[2]), self.shot(self.files[0], "new")]
        self.assertEqual(asc.screenshot_plan(before, self.files), (["old"], self.files[1:]))
        self.files[0].write_bytes(b"changed")
        self.assertEqual(asc.screenshot_plan(before, self.files), (["old", "new"], self.files))

    def test_replaying_a_completed_set_needs_no_writes(self):
        self.assertEqual(asc.screenshot_plan([self.shot(f) for f in self.files], self.files), ([], []))

    def test_insufficient_capacity(self):
        with contextlib.redirect_stderr(io.StringIO()), self.assertRaises(SystemExit):
            asc.screenshot_plan([self.shot(self.files[2])] * 8, self.files)

    def test_later_display_failure_preserves_old_screenshots(self):
        client = Mock()
        client.app = {"id": "app"}
        version = {"id": "v", "attributes": {"versionString": "1", "appStoreState": "PREPARE_FOR_SUBMISSION"}}
        locale = {"id": "loc", "attributes": {"locale": "en-US"}}
        kinds = dict(asc.DISPLAY_TYPES)
        sets = [{"id": key, "attributes": {"screenshotDisplayType": kinds[key]}} for key in ("67-", "ipad-")]
        directory = self.files[0].parent
        (directory / "67-1.png").write_bytes(b"phone")
        client.get.side_effect = [{"data": [version]}, {"data": [locale]}, {"data": sets},
                                  {"data": [self.shot(self.files[2])]}, {"data": []}]
        client.request.side_effect = [{"data": {"id": "new", "attributes": {}}}, {}, RuntimeError("upload failed")]
        client.wait_asset.return_value = "COMPLETE"
        with contextlib.redirect_stdout(io.StringIO()), self.assertRaisesRegex(RuntimeError, "upload failed"):
            asc.shots(client, ["--dir", str(directory)])
        client.delete.assert_not_called()

    def test_failed_or_incomplete_listing_aborts(self):
        client = Mock()
        failed = self.shot(self.files[0])
        failed["attributes"]["assetDeliveryState"]["state"] = "FAILED"
        for page in ({"data": [failed]}, {"data": [], "links": {"next": "more"}}):
            client.get.return_value = page
            with contextlib.redirect_stderr(io.StringIO()), self.assertRaises(SystemExit):
                asc.screenshot_snapshot(client, "set")
        client.delete.assert_not_called()


if __name__ == "__main__":
    unittest.main()
