# Retire the native cloudflared connector on docker-ii

Scope: Komodo server `docker-ii`, VM 105, `192.168.9.166/24`. This is a one-time
host change, not a scheduled action or a Compose deployment. Apply from the
Komodo server terminal only after confirming hostname, address and package.

- Stop and disable `cloudflared.service` and `cloudflared-update.timer`;
  stop `cloudflared-update.service`. Remove those three files from
  `/etc/systemd/system` and reload systemd. The service contains the connector
  credential. Do not log, archive or commit its contents.
- Purge only the Debian `cloudflared` package (2026.3.0). Check that its
  `/usr/local/bin/cloudflared` symlink and package marker were removed.
  Remove its empty `/usr/local/etc/cloudflared` directory.
- Remove `/etc/apt/sources.list.d/cloudflared.list`, the dedicated key
  `/usr/share/keyrings/cloudflare-public-v2.gpg` after ruling out shared use,
  the corresponding `pkg.cloudflare.com_cloudflared` indexes and the cached
  package. No general APT cleanup or autoremove.
- Verify the package, executables, services, timer, running processes and local
  connector configuration are absent. Verify Periphery, the Docker engine and
  the existing containers are still running without replacements.

Do not change other servers, their Git-managed templates, remote tunnel
resources, DNS, or the overlay. No automatic or repeatable removal job.
