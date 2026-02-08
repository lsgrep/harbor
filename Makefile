.PHONY: init plan apply destroy fmt validate list-blueprints list-bundles ssh

REGION ?= ap-southeast-1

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
# Usage: make ssh INSTANCE=app-1
INSTANCE ?= app-1
ssh:
	@terraform output -json ssh_commands | jq -r '.["$(INSTANCE)"]' | sh
