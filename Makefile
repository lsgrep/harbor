.PHONY: init plan apply destroy fmt validate list-blueprints list-bundles ssh

REGION ?= ap-northeast-1

# --- Terraform commands ---

init:
	terraform init

plan:
	terraform plan

apply:
	terraform apply

destroy:
	terraform destroy

fmt:
	terraform fmt -recursive

validate:
	terraform validate

refresh:
	terraform refresh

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
# Usage: make ssh <instance>, e.g. make ssh openclaw
ssh:
	@instance="$(filter-out $@,$(MAKECMDGOALS))"; \
	if [ -z "$$instance" ]; then \
		echo "Usage: make ssh <instance>"; \
		echo "Available instances:"; \
		terraform output -json ssh_commands | jq -r 'keys[]'; \
	else \
		cmd=$$(terraform output -json ssh_commands | jq -r ".[\"$$instance\"]"); \
		exec $$cmd; \
	fi

# Catch instance name argument so make doesn't error
%:
	@:
