.PHONY: lxc deploy

lxc:
	@test -n "$(NAME)" || (echo "usage: make lxc NAME=<inventory-name>"; exit 1)
	bash proxmox/lxc/create-lxc.sh inventory/$(NAME).env

deploy:
	@test -n "$(NAME)" -a -n "$(SERVICE)" || (echo "usage: make deploy NAME=<inventory-name> SERVICE=<service>"; exit 1)
	. inventory/$(NAME).env && \
	pct push $$CTID services/$(SERVICE)/install.sh /root/install.sh --perms 0755 && \
	pct exec $$CTID -- bash /root/install.sh
