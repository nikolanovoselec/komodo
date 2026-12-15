import subprocess
import tomllib
import unittest
from pathlib import Path


class PilotClient(unittest.TestCase):
    def test_client_arguments(self):
        cfg = Path(__file__).resolve().parents[1] / 'komodo_core/main.toml'
        actions = {a['name']: a['config'] for a in tomllib.loads(cfg.read_text())['action']}
        self.assertIn('Pilot iperf3 Client', list(actions))
        client = actions['Pilot iperf3 Client']
        for opt in ['schedule_enabled', 'run_at_startup', 'webhook_enabled']:
            self.assertFalse(client[opt])
        body = client['file_contents'].split("<<'CLIENT'\n", 1)[1].split('\nCLIENT\n', 1)[0]
        body = body.replace('exec /usr/bin/iperf3', "printf '%s\\n'")
        for args, expected in [
            (['docker-v.lan'], ['-c', 'docker-v.lan']),
            (['docker-vi.lan', '-R', '-t', '20'], ['-c', 'docker-vi.lan', '-R', '-t', '20']),
            (['-c', 'docker-i.lan'], ['-c', 'docker-i.lan']),
            (['--version'], ['--version']),
            (['docker-ii.lan', '-T', 'test 1'], ['-c', 'docker-ii.lan', '-T', 'test 1']),
        ]:
            with self.subTest(args=args):
                out = subprocess.check_output(['sh', '-c', body, 'iperf3', *args], text=True)
                self.assertEqual(out.splitlines(), expected)
