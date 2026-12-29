# Usage: make test VARIANTS=2404
include versions.env
# versions.env quotes the list for shells; make needs it bare.
VARIANTS := $(subst ",,$(VARIANTS))

ARCH := $(shell uname -m | sed -e 's/x86_64/amd64/' -e 's/aarch64/arm64/')
export DOCKER_DEFAULT_PLATFORM ?= linux/$(ARCH)
export TEST_COMPOSE_PROJECT ?= docker-lamp-dev

.PHONY: help static test test-full clean

help:
	@echo "make static               Fast checks that need no Docker"
	@echo "make test VARIANTS=2404   Build and test one variant (default: all)"
	@echo "make test-full            Also run the rootless runtime suite"
	@echo "make clean                Remove test containers and their data"

static:
	./tests/test-static.sh
	python3 tests/test-promote-release.py
	python3 tests/test-check-updates.py

test:
	TEST_VARIANTS="$(VARIANTS)" ./tests/test.sh

test-full:
	RUN_ROOTLESS_RUNTIME_TESTS=1 TEST_VARIANTS="$(VARIANTS)" ./tests/test.sh

clean:
	docker compose -f docker-compose.test.yml -p $(TEST_COMPOSE_PROJECT) down --volumes --remove-orphans
	docker compose -f docker-compose.test.yml -p $(TEST_COMPOSE_PROJECT)-rootless down --volumes --remove-orphans
