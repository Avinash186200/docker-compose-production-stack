.DEFAULT_GOAL := help
SHELL := bash
COMPOSE := docker compose

.PHONY: help env certs up down down-volumes ps logs test lint config smoke backup restore

help: ## Show this help
	@grep -E '^[a-z-]+:.*## ' $(MAKEFILE_LIST) | awk -F':.*## ' '{printf "  %-13s %s\n", $$1, $$2}'

env: ## Create .env from .env.example if it does not exist
	@test -f .env || { cp .env.example .env; echo "created .env from .env.example; change POSTGRES_PASSWORD"; }

certs: ## Generate a self-signed TLS cert (gitignored)
	bash scripts/gen-certs.sh

up: env certs ## Build and start the stack, wait until every service is healthy
	$(COMPOSE) up -d --build --wait --wait-timeout 120
	@echo "open https://localhost:8443/ (self-signed cert)"

down: ## Stop the stack (keeps the database volume)
	$(COMPOSE) down

down-volumes: ## Stop the stack and DELETE the database volume
	$(COMPOSE) down -v

ps: ## Show service state and health
	$(COMPOSE) ps

logs: ## Follow logs from all services
	$(COMPOSE) logs -f --tail 100

test: ## Run the app unit tests
	cd app && python -m pytest -q

lint: ## Lint Python and shell scripts
	cd app && python -m ruff check . && python -m ruff format --check .
	shellcheck scripts/*.sh

config: env ## Validate compose.yaml
	$(COMPOSE) config --quiet && echo "compose.yaml is valid"

smoke: env ## Bring the stack up and test it end to end over HTTPS
	bash scripts/smoke-test.sh

backup: ## pg_dump the database into backups/
	bash scripts/backup.sh

restore: ## Restore from FILE=backups/x.dump (default: newest)
	bash scripts/restore.sh $(FILE)
