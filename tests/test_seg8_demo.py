import subprocess
import unittest
from pathlib import Path


class Demo(unittest.TestCase):
    def test_persistent_paths(self):
        script = Path(__file__).resolve().parents[1] / 'pilot/maintenance/seg8.sh'
        subprocess.run(['bash', '-n', str(script)], check=True)
        for host, gateway, target in [('docker-vii', '192.168.9.167', 'docker-viii'),
                                      ('docker-viii', '192.168.11.142', 'docker-vii')]:
            r = subprocess.run(['bash', str(script), 'plan', host], text=True, capture_output=True)
            self.assertEqual(r.returncode, 0)
            self.assertIn('DNS=' + gateway, r.stdout)
            self.assertIn('~' + target + '.lan', r.stdout)
            self.assertIn('Gateway=' + gateway, r.stdout)
            self.assertIn('Destination=100.96.0.0/16', r.stdout)
            self.assertNotIn('0.0.0.0/0', r.stdout)
            self.assertIn('range=' + gateway + '/32', r.stdout)
            self.assertIn('Restart=on-failure', r.stdout)
            self.assertNotIn('RuntimeMaxSec=', r.stdout)
        bad = subprocess.run(['bash', str(script), 'plan', 'docker-i'], capture_output=True)
        self.assertEqual(bad.returncode, 61)
