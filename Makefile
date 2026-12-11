.PHONY: lxc
lxc:
	@test -n "$(NAME)" || (echo "uso: make lxc NAME=adguard-test"; exit 1)
	bash proxmox/lxc/create-lxc.sh inventory/$(NAME).env
