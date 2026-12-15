# Retire the native connector on docker-i

One-time change via a dedicated Komodo server terminal before the eight-VM
agentless demo baseline. Only VM 104, docker-i, 192.168.9.167/24.

- Guard hostname, address, native package version 2026.12.0, service path,
  symlink, dedicated APT source and both unshared Cloudflare keyrings.
- Disable and stop the connector and updater timer, stop the updater, remove
  the units, override and local token. Redact only connector credential values
  in saved service-install commands, preserving the commands and other history.
- Purge cloudflared only. Remove its dedicated source, both identical signing
  keys, package indexes, cached archives and remaining local configuration.
- Check package, process, files, listeners, updater and container inventory.
  Keep Docker, Periphery and existing container IDs unchanged. Exclude Git
  checkouts, other systems, existing snapshots, audit logs and remote resources.

The public HTTP and SSH routes lose this connector. The Cloudflare account,
DNS and NetFoundry services are not part of this host cleanup.
