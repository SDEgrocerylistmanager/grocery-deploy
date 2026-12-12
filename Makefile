.PHONY: init clean

INIT_IMAGE ?= grocery-deploy-init
INIT_CONTAINER ?= grocery-deploy-init-container

init:
	docker build --pull -f Dockerfile.init -t $(INIT_IMAGE) .
	-docker rm -f $(INIT_CONTAINER)
	docker run --name $(INIT_CONTAINER) $(INIT_IMAGE)
	docker cp $(INIT_CONTAINER):/app/.env .env
	docker cp $(INIT_CONTAINER):/app/nginx/certs/. nginx/certs
	docker rm $(INIT_CONTAINER)
	git config core.hooksPath .githooks
