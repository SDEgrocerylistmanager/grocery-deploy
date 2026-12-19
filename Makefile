.PHONY: init clean serve remove-project

INIT_IMAGE ?= grolim-deploy-init
INIT_CONTAINER ?= grolim-deploy-init-container
# Host name (or IP) the browsers use, e.g. make init PUBLIC_HOST=myhost.
# Empty: the default from .env.example (grolim-server).
PUBLIC_HOST ?=

ifeq ($(OS),Windows_NT)
MKDIR_CERTS = powershell.exe -NoProfile -Command "New-Item -ItemType Directory -Force -Path 'nginx/certs' | Out-Null"
REMOVE_GENERATED = powershell.exe -NoProfile -Command "if (Test-Path '.env') { Remove-Item -Force -ErrorAction Stop '.env' }; if (Test-Path 'nginx/certs') { Remove-Item -Recurse -Force -ErrorAction Stop 'nginx/certs' }"
CREATE_GITKEEP = powershell.exe -NoProfile -Command "New-Item -ItemType File -Force -Path 'nginx/certs/.gitkeep' | Out-Null"
else
MKDIR_CERTS = mkdir -p nginx/certs
REMOVE_GENERATED = rm -rf .env nginx/certs
CREATE_GITKEEP = touch nginx/certs/.gitkeep
endif

init:
	git config core.hooksPath .githooks
	docker build --pull -f Dockerfile.init -t $(INIT_IMAGE) .
	-docker rm -f $(INIT_CONTAINER)
	docker run --name $(INIT_CONTAINER) -e PUBLIC_HOST=$(PUBLIC_HOST) $(INIT_IMAGE)
	docker cp $(INIT_CONTAINER):/app/.env .env
	$(MKDIR_CERTS)
	docker cp $(INIT_CONTAINER):/app/nginx/certs/. nginx/certs
	docker rm $(INIT_CONTAINER)
	$(CREATE_GITKEEP)

clean:
	$(REMOVE_GENERATED)
	$(MKDIR_CERTS)
	$(CREATE_GITKEEP)
	docker rmi $(INIT_IMAGE)

serve: init
	docker compose down --remove-orphans
	docker compose up -d --build --remove-orphans

remove-project:
	docker compose down --remove-orphans
	# Remove only the containers which are part of the project
	docker ps -a --filter "name=grolim-deploy" --format "{{.ID}}" | xargs -r docker rm -f
	# Remove all the images which are part of the project
	docker images --filter "reference=grolim-deploy-*" --format "{{.ID}}" | xargs -r docker rmi -f
	# Remove all the volumes which are part of the project
	docker volume ls --filter "name=grolim-deploy-*" --format "{{.Name}}" | xargs -r docker volume rm -f
