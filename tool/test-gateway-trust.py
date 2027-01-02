"""Offline tests. Generate a disposable authority and never use the live issuer."""
import base64
import hashlib
import json
import importlib.util
from pathlib import Path
import subprocess
import tempfile
import unittest
import zipfile

spec = importlib.util.spec_from_file_location('trust', Path(__file__).with_name('check-gateway-trust.py'))
trust = importlib.util.module_from_spec(spec)
spec.loader.exec_module(trust)


class GatewayTrust(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)
        self.ca = self.root / 'ca.pem'
        self.issue_ca(365)
        self.issue_leaf(45)

    def run_ssl(self, *args):
        return subprocess.run(['openssl', *args], check=True, cwd=self.root,
                              capture_output=True).stdout

    def issue_ca(self, days):
        self.run_ssl('req', '-new', '-x509', '-nodes', '-newkey', 'ec', '-pkeyopt',
                     'ec_paramgen_curve:P-256', '-subj', '/CN=OfflineTest', '-days', str(days),
                     '-addext', 'basicConstraints=critical,CA:TRUE', '-out', 'ca.pem', '-keyout', 'ca.key')
        self.pin = hashlib.sha256(self.run_ssl('x509', '-in', 'ca.pem', '-outform', 'DER')).hexdigest()

    def issue_leaf(self, days):
        self.run_ssl('req', '-new', '-nodes', '-newkey', 'ec', '-pkeyopt', 'ec_paramgen_curve:P-256',
                     '-subj', '/CN=gateway', '-out', 'server.csr', '-keyout', 'server.key')
        cert = self.run_ssl('x509', '-req', '-in', 'server.csr', '-CA', 'ca.pem', '-CAkey',
                            'ca.key', '-set_serial', '2', '-days', str(days), '-outform', 'DER')
        self.group = {'version': 1, 'servers': {'8.8.8.8': base64.b64encode(cert).decode()}}

    def test_empty_directory(self):
        with self.assertRaisesRegex(ValueError, "empty"):
            trust.check(self.ca, self.pin, self.read, addresses=[])

    def test_missing_region(self):
        with self.assertRaisesRegex(ValueError, "inconsistent"):
            trust.check(self.ca, self.pin, self.read, addresses=["8.8.8.8","1.1.1.1"])

    def read(self, name):
        return self.group

    def test_signed_release_catalogue(self):
        source = Path(__file__).parents[1] / 'test/fixtures/london-trust.json'
        data = json.loads(source.read_text())
        ca = base64.b64decode(data['ca'])
        trust.verify_catalogue(data, ca, data['revision'])
        with self.assertRaises(ValueError):
            trust.verify_catalogue(data, ca, data['until'])
        with self.assertRaises(subprocess.CalledProcessError):
            trust.verify_catalogue(dict(data, servers={}), ca, data['revision'])

    def test_valid(self):
        trust.check(self.ca, self.pin, self.read, addresses=["8.8.8.8"])

    def test_export(self):
        ipa = self.root / 'fixture.ipa'
        der = self.run_ssl('x509', '-in', 'ca.pem', '-outform', 'DER')
        with zipfile.ZipFile(ipa, 'w') as bundle:
            bundle.writestr('Payload/Runner.app/Frameworks/App.framework/App', trust.APPROVER.encode() + base64.b64encode(der))
        trust.check(self.ca, self.pin, self.read, addresses=["8.8.8.8"], ipa=ipa)
        self.issue_ca(365)
        with self.assertRaisesRegex(ValueError, 'missing from exported'):
            trust.check(self.ca, self.pin, self.read, addresses=["8.8.8.8"], ipa=ipa)

    def test_mismatch(self):
        with self.assertRaisesRegex(ValueError, 'fingerprint'):
            trust.check(self.ca, '0'*64, self.read)

    def test_short_ca(self):
        self.issue_ca(15)
        self.issue_leaf(40)
        with self.assertRaisesRegex(ValueError, '180 days'):
            trust.check(self.ca, self.pin, self.read, addresses=["8.8.8.8"])
        trust.check(self.ca, self.pin, self.read, release=False)

    def test_short_leaf(self):
        self.issue_leaf(10)
        with self.assertRaisesRegex(ValueError, '30 days'):
            trust.check(self.ca, self.pin, self.read, addresses=["8.8.8.8"])

    def test_inconsistent(self):
        with self.assertRaisesRegex(ValueError, 'inconsistent'):
            trust.check(self.ca, self.pin, lambda name: {}, addresses=["8.8.8.8"])

    def test_wrong_signer(self):
        self.issue_ca(360)
        with self.assertRaises(subprocess.CalledProcessError):
            trust.check(self.ca, self.pin, self.read, addresses=["8.8.8.8"])


if __name__ == '__main__':
    unittest.main()
