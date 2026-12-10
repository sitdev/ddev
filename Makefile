# Situation DDEV
# Version: 0.1.0

UPDATE_BRANCH="sitchco"

# Long pulls die if the machine idles into sleep and drops the VPN; hold an
# idle-sleep assertion for their duration where caffeinate exists (macOS).
ifeq ($(shell command -v caffeinate >/dev/null 2>&1 && echo yes),yes)
KEEPAWAKE = caffeinate -i
else
KEEPAWAKE =
endif

# Extra arguments passed through verbatim to `ddev run-migration` by the pull
# targets, e.g. make pull-staging MIGRATION_ARGS="--subsites=boston,miami --skip-media".
# When set, the rsync media fast path is skipped — run-migration owns media.
MIGRATION_ARGS ?=

# pull-media/push-media exit with this when a stripped branch's deploy-reader
# key or the store fails: that needs a person, so the target stops instead of
# falling back to the slow one. They run without ddev, which turns every
# failure into 1.
MEDIA_STOP = 75

.PHONY: *

all: start install build container-sync
	@ddev wp core is-installed >/dev/null 2>&1 || make local-init
	@printf "\nEnter \033[36mmake help\033[0m for more info\n\n"

dev: start install container-sync dev-server 

production: start install-production build container-sync ## Create the production build

install: ## Install all dev dependencies
	@ddev composer-install
	@ddev node-install
	@make setup-hooks

install-production:
	@ddev composer install -o --no-dev
	@ddev node-install
	@make setup-hooks

build: ## Run front-end dev build
	@ddev node-build

setup-hooks: ## Install universal git hooks for platform themes
	@ddev setup-git-hooks

start: ## Turn on ddev
	@if ! docker info >/dev/null 2>&1; then \
		if command -v orbctl >/dev/null 2>&1; then \
		  orbctl app start >/dev/null 2>&1 || orbctl start >/dev/null 2>&1 || true; \
		elif command -v open >/dev/null 2>&1; then \
		  open -ga OrbStack >/dev/null 2>&1; \
		else \
			echo "Docker doesn't appear to be running (tried to launch OrbStack)"; \
			exit 1; \
		fi; \
	fi

	@if ! make running 2>/dev/null; then \
		make self-update; \
		ddev start || exit 1; \
		ddev auth ssh || echo "ssh agent unavailable; using locally provided credentials" >&2; \
		ddev composer-auth; \
		ddev org-env; \
		make status; \
		ddev secrets-check; \
		ddev post-start; \
	fi

stop: ## Shut down ddev
	-@ddev stop

poweroff: ## Shut down all ddev sites
	-@ddev poweroff

restart: stop start ## Restart ddev

container-sync:
	@echo "Syncing mutagen container..."
	@make running 2>/dev/null && ddev mutagen sync || ddev mutagen reset

dev-server: ## Start the vite dev server
	@ddev node-dev

watch: dev-server # Backwards compatibility

lint: ## Lint source files
	@ddev node-lint

format: ## Format source files
	@ddev node-format

logging: ## Tail the ddev log
	@ddev log-tail

clean: ## Clean build
	@ddev clean-build

reset: ## Clean build and git hard reset/pull
	-@ddev stop
	@make self-update
	@ddev hard-reset

update: clean start ## Composer update
	@ddev platform-update
	@make
	@ddev node-upgrade
	@make container-sync

update-review: ## Full reset and update process with manual comparison against a remote install for code changes and visual regression.
	@ddev update-review

self-update: ## Update Situation ddev config from remote repository. Branch is defined by $UPDATE_BRANCH.
	@[ -z ${UPDATE_BRANCH} ] || /bin/bash -c "$$(curl -fsSL https://raw.githubusercontent.com/sitdev/ddev/main/install.sh)" -- "${UPDATE_BRANCH}"

node20-upgrade:
	@/bin/bash -c "$$(curl -fsSL https://raw.githubusercontent.com/sitdev/ddev/main/bin/node20-upgrade.sh)"

local-init: start ## Initialize local WP database using basic defaults
	@ddev composer-install
	@ddev local-config
	@make container-sync
	@ddev local-init
	@$(KEEPAWAKE) ddev migration

migration: ## Start Migration dialog to create new or run existing migrations
	@$(KEEPAWAKE) ddev migration

pull-staging: ## Pull staging environment using WP Migrate Pro (MIGRATION_ARGS="--subsites=a,b ...")
	@if [ -n "$(MIGRATION_ARGS)" ]; then \
		$(KEEPAWAKE) ddev run-migration develop $(MIGRATION_ARGS); \
	else \
		$(KEEPAWAKE) /bin/bash .ddev/commands/host/pull-media develop 2>/dev/null; pulled=$$?; \
		if [ $$pulled -eq 0 ]; then \
			echo "✓ Media synced via rsync"; \
			$(KEEPAWAKE) ddev run-migration develop --skip-media; \
		elif [ $$pulled -eq $(MEDIA_STOP) ]; then \
			exit $$pulled; \
		else \
			echo "✗ Rsync failed, will sync media via WP Migrate Pro"; \
			$(KEEPAWAKE) ddev run-migration develop; \
		fi; \
	fi

pull-production: ## Pull production environment using WP Migrate Pro (MIGRATION_ARGS="--subsites=a,b ...")
	@if [ -n "$(MIGRATION_ARGS)" ]; then \
		$(KEEPAWAKE) ddev run-migration master $(MIGRATION_ARGS); \
	else \
		$(KEEPAWAKE) /bin/bash .ddev/commands/host/pull-media master 2>/dev/null; pulled=$$?; \
		if [ $$pulled -eq 0 ]; then \
			echo "✓ Media synced via rsync"; \
			$(KEEPAWAKE) ddev run-migration master --skip-media; \
		elif [ $$pulled -eq $(MEDIA_STOP) ]; then \
			exit $$pulled; \
		else \
			echo "✗ Rsync failed, will sync media via WP Migrate Pro"; \
			$(KEEPAWAKE) ddev run-migration master; \
		fi; \
	fi

# Confirms before rsync touches staging, since the database push comes after it.
push-staging: ## Push local database and media to staging (rsync for media, WP Migrate Pro fallback)
	@ddev run-push develop --confirm-only; confirmed=$$?; \
	if [ $$confirmed -eq 3 ]; then exit 0; elif [ $$confirmed -ne 0 ]; then exit $$confirmed; fi; \
	$(KEEPAWAKE) /bin/bash .ddev/commands/host/push-media develop 2>/dev/null; pushed=$$?; \
	if [ $$pushed -eq 0 ]; then \
		echo "✓ Media synced via rsync"; \
		$(KEEPAWAKE) ddev run-push develop --yes --skip-media; \
	elif [ $$pushed -eq $(MEDIA_STOP) ]; then \
		exit $$pushed; \
	else \
		echo "✗ Rsync failed, will sync media via WP Migrate Pro"; \
		$(KEEPAWAKE) ddev run-push develop --yes; \
	fi

test: 
	@ddev test-phpunit

plugin-dev-mode: ## Toggles an alternate build process which clears and re-installs all Situation node_modules content before each build.
	@/bin/bash .ddev/commands/host/toggle-plugin-dev-mode

toggle-build-tools: start ## Toggles the front-end build tooling packages
	@ddev toggle-build-tools
	@make container-sync

status: ## Show project status and tools
	@ddev status

mailhog: ## Launch mailhog in browser
	@ddev launch -m

sequelpro: ## Open current project database in Sequel Pro
	@ddev sequelpro || ddev sequelace 

xdebug: ## Toggle Xdebug (off by default)
	@ddev toggle-xdebug

running:
	@ddev describe 2>/dev/null | grep -qE 'web .*OK'

remove-project: ## Remove project from DDEV project list. Local db is deleted, files are not
	-@ddev delete -O

system-reset-ddev: # Remove all projects from DDEV project list, remove ddev docker images from cache
	-@ddev delete --all -O
	-@ddev clean --all

system-reset-docker: # Remove all docker images from system
	-@docker system prune -a --volumes

system-factory-reset: system-reset-ddev system-reset-docker # Full project clean and global reset of ddev and docker. Mainly useful for testing or freeing up disk space.

help: ## Show this dialog
	@printf "\nMakefile help documentation:\n\n"
	@grep -E '^[a-zA-Z_-]+:.*?## .*$$' $(MAKEFILE_LIST) | awk 'BEGIN {FS = ":.*?## "}; {printf "\033[36m%-30s\033[0m %s\n", $$1, $$2}'
	@printf "\nAdditional commands:\n\n  ddev composer *\n  ddev yarn *\n\nMore: https://ddev.readthedocs.io/en/latest/users/basics/cli-usage/\n\n"
