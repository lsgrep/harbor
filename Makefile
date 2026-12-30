.PHONY: fmt validate test lint aws-init aws-plan aws-apply aws-destroy gcp-init gcp-plan gcp-apply gcp-destroy list-blueprints list-bundles list-instances list-static-ips ssh

REGION ?= ap-northeast-1

ifneq (,$(wildcard .env))
  include .env
  export
endif

# --- AWS (aws/) ---

aws-init:
	terraform -chdir=aws init

aws-plan:
	terraform -chdir=aws plan

aws-apply:
	terraform -chdir=aws apply

aws-destroy:
	terraform -chdir=aws destroy

# --- GCP (gcp/) ---

gcp-init:
	terraform -chdir=gcp init

gcp-plan:
	terraform -chdir=gcp plan

gcp-apply:
	terraform -chdir=gcp apply

gcp-destroy:
	terraform -chdir=gcp destroy

# --- Both clouds ---

fmt:
	terraform fmt -recursive

validate:
	terraform -chdir=aws validate
	terraform -chdir=gcp validate

# Offline checks: no cloud credentials or Terraform state needed
test:
	node --test aws/scripts/*.test.mjs gcp/scripts/*.test.mjs
	python3 -m unittest discover -s gcp/scripts -p 'test_*.py'
	bash -n gcp/scripts/database-init.sh.tpl

lint:
	terraform fmt -check -recursive
	shellcheck --severity=error aws/scripts/*.sh gcp/scripts/*.sh

# --- AWS Lightsail helpers ---

list-blueprints:
	@echo "=== Available OS Blueprints ($(REGION)) ==="
	@aws lightsail get-blueprints --region $(REGION) \
		--query 'blueprints[?type==`os`].[blueprintId,name]' \
		--output table

list-bundles:
	@echo "=== Available Bundles ($(REGION)) ==="
	@aws lightsail get-bundles --region $(REGION) \
		--query 'bundles[*].[bundleId,cpuCount,ramSizeInGb,diskSizeInGb,price]' \
		--output table

list-instances:
	@aws lightsail get-instances --region $(REGION) \
		--query 'instances[*].[name,state.name,publicIpAddress,blueprintId,bundleId]' \
		--output table

list-static-ips:
	@aws lightsail get-static-ips --region $(REGION) \
		--query 'staticIps[*].[name,ipAddress,isAttached,attachedTo]' \
		--output table

# --- SSH shortcut ---
# Usage: make ssh <instance>, e.g. make ssh gcp-db / make ssh sandbox
# Merges ssh_commands from both clouds (GCP keys are namespaced, e.g. gcp-overlay)
ssh:
	@instance="$(filter-out $@,$(MAKECMDGOALS))"; \
	aws_cmds=$$(terraform -chdir=aws output -json ssh_commands 2>/dev/null || echo '{}'); \
	gcp_cmds=$$(terraform -chdir=gcp output -json ssh_commands 2>/dev/null || echo '{}'); \
	all=$$(jq -n --argjson a "$$aws_cmds" --argjson g "$$gcp_cmds" '$$a + $$g'); \
	if [ -z "$$instance" ]; then \
		echo "Usage: make ssh <instance>"; \
		echo "Available instances:"; \
		echo "$$all" | jq -r 'keys[]'; \
	else \
		cmd=$$(echo "$$all" | jq -r ".[\"$$instance\"] // empty"); \
		if [ -z "$$cmd" ]; then \
			echo "Unknown instance: $$instance"; \
			echo "Available instances:"; \
			echo "$$all" | jq -r 'keys[]'; \
			exit 1; \
		fi; \
		echo "$$cmd"; \
		exec $$cmd; \
	fi

# Accept the instance name as an extra goal, but only for `make ssh`.
# Other unknown targets must fail.
ifeq (ssh,$(firstword $(MAKECMDGOALS)))
%:
	@:
endif
