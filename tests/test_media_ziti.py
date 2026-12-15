import json, subprocess, tomllib, unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


class LocalMedia(unittest.TestCase):
    def test_isolation(self):
        stacks = {s['name']: s['config'] for s in tomllib.loads((ROOT / 'komodo_core/main.toml').read_text())['stack']}
        for name in ['middleware_media_dial', 'media_servers_media_bind', 'middleware_media_switch']:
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
            if name.endswith('switch'):
                self.assertEqual(service['networks']['proxy']['aliases'], ['mediaservers.lan'])
                cfg = (path / 'haproxy.cfg').read_text()
                self.assertNotIn('192.168.',cfg)
                self.assertEqual(cfg.count('bind :'), 5)
                for port in [32400,8096,8095,8181,3000]:
                    self.assertIn('bind :'+str(port)+'\n',cfg)
                    self.assertIn('middleware_media_dial:'+str(port)+' ',cfg)
            else:
                self.assertNotIn('mediaservers.lan', str(service))
                self.assertNotIn('eyJ', str(service))
