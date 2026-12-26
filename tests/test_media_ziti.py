import json, subprocess, tomllib, unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


class LocalMedia(unittest.TestCase):
    def test_retired_tcp_proxy_cannot_be_deployed_from_this_branch(self):
        stacks = tomllib.loads((ROOT / 'komodo_core/main.toml').read_text())['stack']
        self.assertNotIn('middleware_media_switch', {s['name'] for s in stacks})
        self.assertFalse((ROOT / 'middleware/media_switch/compose.yaml').exists())
        self.assertFalse((ROOT / 'middleware/media_switch/haproxy.cfg').exists())

    def test_isolation(self):
        stacks = {s['name']: s['config'] for s in tomllib.loads((ROOT / 'komodo_core/main.toml').read_text())['stack']}
        for name in ['middleware_media_dial', 'media_servers_media_bind']:
            self.assertIn(name, stacks)
            c = stacks[name]
            self.assertFalse(c['webhook_enabled'] or c['auto_update'])
            path = ROOT / c['run_directory']
            result = subprocess.check_output(['docker','compose','config','--format','json'], cwd=path)
            services = json.loads(result)['services']
            self.assertEqual(len(services), 1)
            service = next(iter(services.values()))
            self.assertIn('@sha256:', service['image'])
            self.assertEqual(service['container_name'], name)
            self.assertNotEqual(service.get('network_mode'), 'host')
            self.assertFalse(any(service.get(k) for k in ['privileged','devices','ports','cap_add']))
            self.assertEqual(service['cap_drop'], ['ALL'])
            self.assertTrue(service['read_only'])
            self.assertNotIn('docker.sock', str(service))
            self.assertNotIn('mediaservers.lan', str(service))
            self.assertNotIn('eyJ', str(service))
