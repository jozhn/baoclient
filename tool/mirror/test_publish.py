import io
import unittest
from unittest.mock import Mock, patch

import publish


class RetentionTest(unittest.TestCase):
    def setUp(self):
        self.current = 'releases/v0.2.0/BaoClient-0.2.0-windows-x64-setup.exe'
        self.old = 'releases/v0.1.0/BaoClient-0.1.0-windows-x64-setup.exe'
        self.assets = [{'path': self.current, 'size': 32}]
        self.objects = {self.current: 32, self.old: 30, 'releases/v0.1.0/notes.txt': 9, 'other': 5}
        self.enterContext(patch.object(publish, 'inventory', return_value=self.objects))
        self.enterContext(patch.object(publish, 'STATIC', Mock(read_bytes=lambda: b'signed')))
        self.live = self.enterContext(patch.object(publish, 'urlopen', side_effect=lambda *a, **kw: io.BytesIO(b'signed')))
        self.r2 = self.enterContext(patch.object(publish, 'r2'))
        self.r2.return_value.__enter__.return_value.status = 204

    def test_prunes_only_superseded_release_files(self):
        publish.prune(self.assets)
        request = self.live.call_args.args[0]
        self.assertEqual(request.full_url, publish.FEED)
        self.assertEqual(request.get_header('User-agent'), 'BaoClient-Mirror/1.0')
        self.r2.assert_called_once_with('/' + self.old, 'DELETE')

    def test_stale_public_feed_preserves_old_version(self):
        self.live.side_effect = lambda *a, **kw: io.BytesIO(b'old')
        with patch.object(publish.time, 'sleep'), self.assertRaises(ValueError):
            publish.prune(self.assets)
        self.r2.assert_not_called()

    def test_incomplete_release_preserves_old_version(self):
        del self.objects[self.current]
        with self.assertRaises(ValueError):
            publish.prune(self.assets)
        self.r2.assert_not_called()

    def test_bucket_budget_is_checked_before_upload(self):
        self.objects['other'] = 8_000_000_000
        with self.assertRaises(ValueError):
            publish.stage(self.assets, None)
        self.r2.assert_not_called()
