# Makefile — Ember Kitchen Agentic AI Voice System
# Usage: make <target> [ENV=demo] [PREFIX=rabindra] [REGION=us-east-1]

ENV    ?= demo
PREFIX ?= rabindra
REGION ?= us-east-1

SHELL  := /usr/bin/env bash

# Resolve Python without going through pyenv-win shims.
# Tries pyenv-win's real executable first, then common install locations.
PYENV_VERSIONS := $(HOME)/.pyenv/pyenv-win/versions
PYENV_PYTHON   := $(shell ls "$(PYENV_VERSIONS)" 2>/dev/null | grep -E '^[0-9]' | sort -V | tail -1)
ifneq ($(PYENV_PYTHON),)
  PYTHON := $(PYENV_VERSIONS)/$(PYENV_PYTHON)/python.exe
else
  PYTHON := python
endif

.DEFAULT_GOAL := help

# ── Help ──────────────────────────────────────────────────────────────────────

.PHONY: help
help:
	@echo "Ember Kitchen — available targets:"
	@echo ""
	@echo "  Terraform"
	@echo "    make tf-backend       Create S3 bucket for Terraform state (run once)"
	@echo "    make tf-init          terraform init"
	@echo "    make tf-validate      terraform fmt + validate"
	@echo "    make tf-plan          terraform plan"
	@echo "    make tf-apply         terraform apply"
	@echo "    make tf-destroy       terraform destroy (confirms first)"
	@echo "    make tf-output        terraform output"
	@echo "    make tf-clean         Remove .terraform/ and lock file"
	@echo ""
	@echo "  Docker / ECR"
	@echo "    make build            Build the agent Docker image locally"
	@echo "    make push             Build + push agent image to ECR"
	@echo "    make build-layer      Build qdrant-client Lambda layer (run before tf-apply)"
	@echo ""
	@echo "  Qdrant"
	@echo "    make qdrant-start     Start Qdrant locally via docker-compose"
	@echo "    make qdrant-stop      Stop local Qdrant"
	@echo "    make qdrant-restart   Restart local Qdrant"
	@echo "    make qdrant-status    Show local Qdrant status"
	@echo "    make qdrant-logs      Follow local Qdrant logs"
	@echo ""
	@echo "  Data / Indexing"
	@echo "    make seed             Seed DynamoDB with sample reservations and call logs"
	@echo "    make seed-clear       Clear and re-seed DynamoDB tables"
	@echo "    make index            Index policy documents into Qdrant via Lambda"
	@echo ""
	@echo "  Evaluation"
	@echo "    make eval             Run evaluation test scenarios"
	@echo ""
	@echo "  Options (override with ENV=, PREFIX=, REGION=):"
	@echo "    ENV=$(ENV)  PREFIX=$(PREFIX)  REGION=$(REGION)"

# ── Terraform ─────────────────────────────────────────────────────────────────

.PHONY: tf-backend
tf-backend:
	bash scripts/create_tf_backend.sh $(ENV) $(REGION)

.PHONY: tf-init
tf-init:
	bash run.sh init $(ENV)

.PHONY: tf-validate
tf-validate:
	bash run.sh validate $(ENV)

.PHONY: tf-plan
tf-plan:
	bash run.sh plan $(ENV)

.PHONY: tf-apply
tf-apply: _check-layer
	bash run.sh apply $(ENV)

.PHONY: _check-layer
_check-layer:
	@test -n "$$(ls -A terraform/modules/lambda/qdrant_layer/python 2>/dev/null)" || \
		(echo "ERROR: Lambda layer not built. Run 'make build-layer' first." && exit 1)

.PHONY: tf-destroy
tf-destroy:
	bash run.sh destroy $(ENV)

.PHONY: tf-output
tf-output:
	bash run.sh output $(ENV)

.PHONY: tf-clean
tf-clean:
	bash run.sh clean

# ── Docker / ECR ──────────────────────────────────────────────────────────────

.PHONY: build
build:
	docker build -t ember-agent:latest docker/agent/

.PHONY: build-layer
build-layer:
	bash scripts/build_embedding_layer.sh

.PHONY: push
push:
	bash scripts/build_and_push.sh $(PREFIX) $(ENV) $(REGION)

# ── Qdrant ────────────────────────────────────────────────────────────────────

.PHONY: qdrant-start
qdrant-start:
	bash scripts/deploy_qdrant.sh local start

.PHONY: qdrant-stop
qdrant-stop:
	bash scripts/deploy_qdrant.sh local stop

.PHONY: qdrant-restart
qdrant-restart:
	bash scripts/deploy_qdrant.sh local restart

.PHONY: qdrant-status
qdrant-status:
	bash scripts/deploy_qdrant.sh local status

.PHONY: qdrant-logs
qdrant-logs:
	bash scripts/deploy_qdrant.sh local logs

# ── Data / Indexing ───────────────────────────────────────────────────────────

.PHONY: seed
seed:
	"$(PYTHON)" scripts/seed_dynamodb.py \
		--reservations-table $(PREFIX)-EmberKitchen-$(ENV)-Reservations \
		--call-log-table     $(PREFIX)-EmberKitchen-$(ENV)-CallLog \
		--region $(REGION)

.PHONY: seed-clear
seed-clear:
	"$(PYTHON)" scripts/seed_dynamodb.py \
		--reservations-table $(PREFIX)-EmberKitchen-$(ENV)-Reservations \
		--call-log-table     $(PREFIX)-EmberKitchen-$(ENV)-CallLog \
		--region $(REGION) --clear

.PHONY: index
index:
	"$(PYTHON)" scripts/index_policies.py \
		--function-name $(PREFIX)-EmberKitchen-embedding

# ── Evaluation ────────────────────────────────────────────────────────────────

.PHONY: eval
eval:
	"$(PYTHON)" scripts/evaluation/run_eval.py \
		--scenarios scripts/evaluation/test_scenarios.json
