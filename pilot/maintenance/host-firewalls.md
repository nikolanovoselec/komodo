# Pilot: two on-host firewalls

Scope: native NetFoundry zLAN on `docker-viii` (canary), then `docker-vii`.
This is a one-off host change via a dedicated Komodo Server terminal, not a
Compose service or an AER replacement. No deployment on other pilot hosts.

1. Preserve the old demo snapshot and take a powered-off checkpoint. Match each
   VM name, NIC, DHCP reservation, DNS, Periphery address and both existing
   source-restricted backend binds. Verify Docker, HTTP and speed baselines.
2. Require Debian 13, kernel 6.1 or newer with BTF, 2 vCPU, 4 GB provisioned,
   at least 20 GB available, free edge port, and no existing enrollment.
   Check signed APT metadata and simulate first. Use the stable vendor packages
   and Debian trixie-backports for the Suricata dependency if necessary. Refuse
   removals, unrelated upgrades, or replacement of network and Docker packages.
3. Protect each single-use enrollment separately. No credentials in this repo,
   terminal text, output or shell history. Use a per-guest encrypted handoff to
   root-only volatile storage. Remove staging material and the temporary terminal.
   Do not force enrollment. Preserve upstream DNS and the existing demo route.
4. Enroll on the guest interface only. Do not enable DHCP, NAT, discovery,
   inspection or routing for other systems. Do not touch other firewalls. Verify
   the service and console independently. Before enforcing policy verify the
   management and return paths; never treat enrollment as proof of isolation.
5. Compare interfaces, resolver, routes, agents, loopback HTTP and speed sockets,
   source-limited backends, and all three Komodo stacks per host. Test from the
   correct source. A stopped peer is not proof of a deny. Traffic remaining on
   a Docker bridge or loopback is not covered by a physical-NIC test.

On regression stop rollout, retain console access through the hypervisor and
restore the affected guest from its own pre-change checkpoint when safe. A VM
rollback does not revoke controller identities: reconcile only the pilot entry
and use a fresh enrollment if necessary. Leave the six AER VMs untouched.
