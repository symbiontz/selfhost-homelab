# Ansible inventory transition

`hosts.yml` defines the hosts managed by Ansible. Copy each
`host_vars/<host>.yml.example` to `host_vars/<host>.yml` and fill in the
local values. The actual host and group variable files are ignored because
they may contain private addresses or secrets.

`group_vars/all.yml.example` documents the shared settings that can be moved
from the root `.env` in a later step; the real root `.env` has not been read or
migrated.

The existing `inventory/<host>.env` files remain in place for the current
`make lxc` and `make deploy` scripts. This inventory is additive for now;
those scripts and the services have not yet been migrated to Ansible.

Do not commit plaintext secrets. The local host variable files are temporary
until secret variables are moved to Ansible Vault.
