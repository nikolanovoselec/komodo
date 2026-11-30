import pathlib
import unittest

import yaml


class UnpackerrConfigTest(unittest.TestCase):
    def test_upgrade_preserves_integrations_and_nfs_polling(self):
        config = yaml.safe_load((pathlib.Path(__file__).parents[1] / 'servarr/unpackerr/compose.yaml').read_text())
        service = config['services']['unpackerr']
        env = dict(item.split('=', 1) for item in service['environment'])
        self.assertEqual(service['image'], 'golift/unpackerr:v1.1.0')
        self.assertEqual(env['UN_SONARR_0_URL'], 'http://servarr.lan:8988')
        self.assertEqual(env['UN_RADARR_0_URL'], 'http://servarr.lan:8309')
        self.assertEqual(env['UN_SONARR_0_API_KEY'], '${SONARR_API_KEY}')
        self.assertEqual(env['UN_RADARR_0_API_KEY'], '${RADARR_API_KEY}')
        self.assertEqual(env['UN_FOLDER_0_PATH'], '/data/Downloads/Unpackerr')
        self.assertEqual(env.get('UN_FOLDER_0_INTERVAL'), '1s')
        self.assertIn('UN_WEBSERVER_LISTEN_ADDR', env)
        self.assertEqual(env['UN_WEBSERVER_LISTEN_ADDR'], '')
        self.assertEqual(env['UN_FOLDER_0_DISABLE_RECURSION'], 'true')
        self.assertEqual(env['UN_FOLDER_0_MOVE_BACK'], 'true')
        self.assertNotIn('UN_FOLDER_MOVE_BACK', env)
        self.assertNotIn('UN_FOLDER_EXTRACT_PATH', env)
        self.assertEqual(service['network_mode'], 'host')
        self.assertEqual(str(service['user']), '977:988')
        self.assertEqual(service['volumes'], ['/mnt/unas:/data'])


if __name__ == '__main__':
    unittest.main()
