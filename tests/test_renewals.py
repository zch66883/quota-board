"""Local fakes only, including the GitHub endpoint and the opted-in helper."""
import base64
from copy import deepcopy
import hashlib
import json
import os
from pathlib import Path
import re
import sys
import tempfile
import unittest
from unittest.mock import patch

REPO = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(REPO/'scripts'))
import monitor
import setup_mac
import updater


def encoded(data):
    return base64.b64encode(data).decode('ascii')


class RenewalPrivacy(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        self.folder = self.root/'Renewals'
        self.folder.mkdir(mode=0o700)
        self.binding = {'repo':updater.REPO, 'issue':21, 'login':'same-user'}
        self.path = self.root/'public.json'
        self.path.write_text(json.dumps(self.binding))
        self.config = self.folder/'share.json'
        self.helper = self.folder/'board'
        self.envelope = {'v':1, 'kid':monitor.RECIPIENT, 'sender':encoded(b'\x04'+os.urandom(64)),
                         'enc':encoded(b'\x04'+os.urandom(64)), 'ct':encoded(os.urandom(272))}
        self.consent = {'version':1, 'sender':self.envelope['sender'], 'recipient':monitor.RECIPIENT,
                        'binding':self.binding}
        self.quota = monitor.public_data('Sample', [{'minutes':300,'remaining':50,'resetsAt':None,
            'reading':'DO_NOT_SEND'}], 'plus', {'count':2,'secret':'DO_NOT_SEND'})
        self.enable(self.consent)
        self.fake(self.envelope)

    def enable(self, config):
        self.config.write_text(json.dumps(config))
        self.config.chmod(0o600)

    def fake(self, box):
        self.helper.write_text('#!'+sys.executable+'\nimport sys\nassert sys.argv[1:]==["report","21"]\n'
                               +'print('+repr(json.dumps(box))+')\n')
        self.helper.chmod(0o700)

    def report(self):
        return monitor.encrypted_renewal(self.root, self.binding)

    def test_pin_matches_native_release_and_repo(self):
        key = (REPO/'macos/shared/Recipient.swift').read_text()
        public = re.search('let boardRecipient = "([^"]+)"', key).group(1)
        raw = base64.b64decode(public, validate=True)
        self.assertEqual((len(raw),raw[0]), (65,4))
        self.assertEqual(hashlib.sha256(raw).hexdigest(), monitor.RECIPIENT)
        self.assertEqual(updater.REPO, monitor.REPOSITORY)
        self.assertEqual(setup_mac.VERSION, monitor.VERSION)

    def test_default_no_helper_no_data(self):
        self.config.unlink()
        (self.root/'apple-monitor.json').write_text('DO_NOT_SEND')
        with patch.object(monitor.subprocess, 'run') as call:
            self.assertIsNone(self.report())
            call.assert_not_called()
        with patch.object(monitor, 'api') as api:
            monitor.publish(self.quota, self.root)
            payload = api.call_args.args[3]['body']
            self.assertNotIn('renewalBox', json.loads(payload))
            self.assertNotIn('DO_NOT_SEND', payload)

    def test_opt_in_sends_only_envelope_and_withdraws_immediately(self):
        with patch.object(monitor, 'api') as api:
            monitor.publish(self.quota, self.root)
            call = api.call_args.args
            self.assertEqual(call[1], 'repos/zch66883/quota-board/issues/21')
            body = json.loads(call[3]['body'])
            self.assertEqual(body.pop('renewalBox'), self.envelope)
            self.assertNotIn('DO_NOT_SEND', str(body))
            self.assertEqual(body, {**self.quota,'reportedAt':body['reportedAt']})
            self.assertNotIn('renewalBox', self.path.read_text())
            self.assertEqual(monitor.publish(self.quota, self.root)[0], 'local')
            self.config.unlink()
            self.assertEqual(monitor.publish(self.quota, self.root)[0], 'updated')
            self.assertEqual(api.call_count, 2)
            self.assertNotIn('renewalBox', json.loads(api.call_args.args[3]['body']))

    def test_changed_consent_never_calls_program(self):
        for change in [{'version':2}, {'binding':{**self.binding,'issue':22}},
                       {'binding':{**self.binding,'login':'other'}}, {'recipient':'different'},
                       {'binding':{**self.binding,'repo':'example/test'}}, {'sender':None}]:
            with self.subTest(change=change), patch.object(monitor.subprocess,'run') as call:
                self.enable({**deepcopy(self.consent), **change})
                self.assertIsNone(self.report())
                call.assert_not_called()

    def test_malformed_data_never_enters_public_body(self):
        for value in [{**self.envelope, 'price':5}, {'reading': 'secret'}, None, [],
                      {**self.envelope, 'sender': self.envelope['enc']},
                      {**self.envelope, 'ct':'!'*364}, {**self.envelope, 'enc':encoded(b'\0'*65)},
                      {**self.envelope, 'kid':'wrong'}, {**self.envelope, 'v':True},
                      {**self.envelope, 'ct':encoded(b'x'*265)}]:
            self.fake(value)
            self.assertIsNone(self.report())

    def test_unsafe_files_and_missing_helper_fail_closed(self):
        self.config.chmod(0o644)
        self.assertIsNone(self.report())
        self.config.chmod(0o600)
        self.helper.chmod(0o755)
        self.assertIsNone(self.report())
        self.helper.chmod(0o700)
        other = self.folder/'unexpected'
        self.helper.rename(other)
        self.assertIsNone(self.report())
        self.helper.symlink_to(other)
        self.assertIsNone(self.report())
        with patch.object(monitor, 'api') as api:
            self.assertEqual(monitor.publish(self.quota,self.root)[0], 'updated')
            self.assertNotIn('renewalBox', api.call_args.args[3]['body'])

    def test_revocation_while_reading_drops_payload(self):
        def revoke(*args, **kwargs):
            self.config.unlink()
            return monitor.subprocess.CompletedProcess([],0,json.dumps(self.envelope).encode())
        with patch.object(monitor.subprocess, 'run', side_effect=revoke):
            self.assertIsNone(self.report())

    def test_only_quota_scripts_auto_update(self):
        self.assertEqual(updater.FILES, ('VERSION','scripts/collector.py','scripts/monitor.py','scripts/updater.py'))
        self.assertNotIn('apple-monitor.json', (REPO/'scripts/monitor.py').read_text())


if __name__ == '__main__':
    unittest.main()
