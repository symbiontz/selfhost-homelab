.PHONY: lxc deploy

lxc:
	@test -n "$(NAME)" || (echo "usage: make lxc NAME=<inventory-name>"; exit 1)
	bash proxmox/lxc/create-lxc.sh inventory/$(NAME).env

deploy:
	@test -n "$(NAME)" -a -n "$(SERVICE)" || (echo "usage: make deploy NAME=<inventory-name> SERVICE=<service>"; exit 1)
	bash scripts/deploy.sh $(NAME) $(SERVICE)

lint:
	shellcheck scripts/*.sh proxmox/lxc/*.sh services/*/install.sh
