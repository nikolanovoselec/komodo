#!/usr/bin/env python3
"""One-off cache cleanup via the matching Komodo Server terminal.

Plan first, then supply the reported digest to apply. No service lifecycle
operations, no directories removed, no live application cache, no log pruning.
Send the script to the remote Python interpreter, not to a globally deployed job.
"""
import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import socket
import stat
import subprocess
import time


HOSTS = {"middleware": "192.168.5.148", "mediaservers": "192.168.2.205"}
MEDIA = "/docker/configs/jellyfin/cache"
VSIX = "/root/.vscode-server/data/CachedExtensionVSIXs"
NPM = "/root/.npm/_cacache"
APT = "/var/cache/apt"
AGE = 30 * 86400


def run(*cmd):
    return subprocess.check_output(cmd, text=True, timeout=25)


def fail(message):
    raise RuntimeError(message)


def scope(host):
    if host == "middleware":
        return [(VSIX, ("old", 0, 0, False))]
    return [(f"{MEDIA}/{sub}", ("jellyfin", 977, 988, True)) for sub in
            ("images", "omdb", "fanart-movies", "extracted-audio-images")] + [
                (NPM, ("old", 0, 0, True)), (APT, ("apt", 0, 0, False))]


def assert_host(host):
    actual = socket.gethostname().split('.')[0]
    addresses = {a['local'] for link in json.loads(run('ip', '-j', '-4', 'address', 'show'))
                 for a in link.get('addr_info', [])}
    if os.geteuid() != 0 or actual != host or HOSTS[host] not in addresses:
        fail('host identity guard')


def assert_idle_media():
    state = json.loads(run('docker', 'inspect', '--format', '{{json .State}}', 'media_servers_jellyfin'))
    if state.get('Status') != 'exited' or any(state.get(x) for x in ('Running', 'Restarting', 'Paused')):
        fail('Jellyfin is not safely stopped')
    path = str(Path(MEDIA).parent)
    active = run('docker', 'ps', '-q').split()
    if active:
        idle_agents = {
            ('/media_servers_backrest', '/docker/configs', '/userdata'): {'tini', 'docker-entrypoi', 'backrest'},
            ('/media_servers_portainer_agent', '/', '/host'): {'agent'},
        }
        entries = run('docker', 'inspect', '--format', '{{.Name}}|{{json .Mounts}}', *active).splitlines()
        for line in entries:
            name, mounts = line.split('|', 1)
            for m in json.loads(mounts):
                src = os.path.realpath(m.get('Source') or '/nonexistent-placeholder')
                if src == path or src.startswith(path + '/') or path.startswith(src.rstrip('/') + '/'):
                    allowed = idle_agents.get((name, src, m.get('Destination')))
                    if not allowed:
                        fail('An unexpected live container can access Jellyfin storage')
                    ps = run('docker', 'top', name.lstrip('/'), '-eo', 'pid,comm').splitlines()[1:]
                    commands = {line.split(None, 1)[1] for line in ps}
                    if commands != allowed or len(ps) != len(allowed):
                        fail('A management or backup agent is not idle')


def check_root(path):
    if not os.path.isdir(path) or os.path.realpath(path) != path or os.stat('/').st_dev != os.stat(path).st_dev:
        fail('cache path or filesystem guard')
    for line in Path('/proc/self/mountinfo').read_text().splitlines():
        target = re.sub(r'\\([0-7]{3})', lambda m: chr(int(m[1], 8)), line.split()[4])
        # Reject mounts under the cache, and ancestor mounts other than root.
        if target != '/' and (target == path or target.startswith(path + '/') or path.startswith(target + '/')):
            fail('mounted path guard')


def assert_closed(path, mode):
    if mode == 'apt':
        p = subprocess.run(['lsof', '-nP', '--', f'{path}/pkgcache.bin', f'{path}/srcpkgcache.bin'],
                           text=True, capture_output=True, timeout=15)
    else:
        p = subprocess.run(['lsof', '-nP', '+D', path], text=True, capture_output=True, timeout=25)
    if p.returncode != 1 or p.stdout.strip() or p.stderr.strip():
        fail('one or more cache paths are open or lsof could not establish inactivity')


def metadata(st):
    return [st.st_dev, st.st_ino, st.st_mode, st.st_nlink, st.st_uid, st.st_gid,
            st.st_size, st.st_blocks, st.st_mtime_ns, st.st_atime_ns, st.st_ctime_ns]


def collect(root, rule):
    mode, uid, gid, recurse = rule
    now = time.time()
    dev = os.stat(root).st_dev
    sample = {}
    def onerror(_):
        fail('cache directory traversal failed')
    for parent, dirs, files, fd in os.fwalk(root, topdown=True, follow_symlinks=False, onerror=onerror):
        if not recurse:
            dirs.clear()
        for name in files:
            if mode == 'apt' and name not in {'pkgcache.bin', 'srcpkgcache.bin'}:
                continue
            if mode == 'old' and root == VSIX and not re.fullmatch(r'[a-zA-Z0-9._+-]+', name):
                continue
            st = os.stat(name, dir_fd=fd, follow_symlinks=False)
            if not stat.S_ISREG(st.st_mode) or st.st_nlink != 1 or st.st_dev != dev:
                continue
            if (st.st_uid, st.st_gid) != (uid, gid):
                continue
            if mode != 'jellyfin' and max(st.st_mtime, st.st_atime) > now - AGE:
                continue
            sample[os.path.join(parent, name)] = metadata(st)
    return sample


def digest(samples):
    return hashlib.sha256(json.dumps(samples, sort_keys=True, separators=(',', ':')).encode()).hexdigest()


def summarize(samples):
    return {os.path.basename(root): {'files': len(data), 'allocated_bytes': sum(m[7]*512 for m in data.values())}
            for root, data in samples.items()}


def unlink_exact(path, expected):
    # Walk components without following substituted symlinks, and recheck the inode.
    parts = Path(path).parts[1:]
    flags = os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW
    fd = os.open('/', flags)
    try:
        for part in parts[:-1]:
            child = os.open(part, flags, dir_fd=fd)
            os.close(fd)
            fd = child
        if metadata(os.stat(parts[-1], dir_fd=fd, follow_symlinks=False)) != expected:
            fail('cache file changed since plan')
        os.unlink(parts[-1], dir_fd=fd)
    finally:
        os.close(fd)


def main():
    p = argparse.ArgumentParser()
    p.add_argument('host', choices=tuple(HOSTS))
    p.add_argument('--apply-digest')
    args = p.parse_args()
    assert_host(args.host)
    if args.host == 'mediaservers':
        assert_idle_media()
    roots = scope(args.host)
    samples = {}
    before = os.statvfs('/')
    for path, rule in roots:
        check_root(path)
        candidates = collect(path, rule)
        if candidates:
            assert_closed(path, rule[0])
        samples[path] = candidates
    fingerprint = digest(samples)
    result = {'host': args.host, 'mode': 'plan', 'digest': fingerprint, 'scopes': summarize(samples)}
    if args.apply_digest:
        if args.apply_digest != fingerprint:
            fail('plan changed; nothing removed')
        if args.host == 'mediaservers':
            assert_idle_media()
        for root, data in samples.items():
            check_root(root)
            for path, expected in sorted(data.items()):
                unlink_exact(path, expected)
        if args.host == 'mediaservers':
            assert_idle_media()
        after = os.statvfs('/')
        result.update(mode='applied', free_before=before.f_bavail*before.f_frsize,
                      free_after=after.f_bavail*after.f_frsize)
    print('CACHE_CLEANUP ' + json.dumps(result, sort_keys=True, separators=(',', ':')))


if __name__ == '__main__':
    main()
