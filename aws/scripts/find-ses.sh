#!/bin/bash
# Find Amazon SES email identities across all regions for the active account.
# SES is region-scoped, so an identity only shows up in the region it was created in.
#
# Usage:
#   ./find-ses.sh                 # use default credentials (e.g. CloudShell)
#   ./find-ses.sh --profile NAME  # use a named AWS CLI profile
#   AWS_PROFILE=NAME ./find-ses.sh

set -uo pipefail

PROFILE_ARGS=()
if [ "${1:-}" = "--profile" ] && [ -n "${2:-}" ]; then
  PROFILE_ARGS=(--profile "$2")
fi

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m'

pass() { echo -e "  ${GREEN}✓${NC} $1"; }
fail() { echo -e "  ${RED}✗${NC} $1"; }
info() { echo -e "  ${YELLOW}→${NC} $1"; }

aws_cli() { aws ${PROFILE_ARGS[@]+"${PROFILE_ARGS[@]}"} "$@"; }

echo ""
echo "── Account ───────────────────────────────────────────────────────────────"
if ! ID=$(aws_cli sts get-caller-identity --query '[Account,Arn]' --output text 2>&1); then
  fail "Could not resolve credentials:"
  echo "    $ID"
  exit 1
fi
info "Account: $(echo "$ID" | cut -f1)"
info "Caller:  $(echo "$ID" | cut -f2)"

echo ""
echo "── Enabled regions ───────────────────────────────────────────────────────"
REGIONS=$(aws_cli ec2 describe-regions --query 'Regions[].RegionName' --output text 2>/dev/null)
if [ -z "$REGIONS" ]; then
  info "describe-regions unavailable — falling back to a common region list"
  REGIONS="us-east-1 us-east-2 us-west-1 us-west-2 eu-west-1 eu-west-2 eu-central-1 ap-northeast-1 ap-northeast-2 ap-southeast-1 ap-southeast-2 ap-south-1 ca-central-1 sa-east-1"
fi
info "Scanning $(echo "$REGIONS" | wc -w | tr -d ' ') regions..."

echo ""
echo "── SES identities ────────────────────────────────────────────────────────"
FOUND=0
DENIED=()
for r in $REGIONS; do
  v1=$(aws_cli ses list-identities --region "$r" --query 'Identities' --output text 2>/dev/null)
  v2=$(aws_cli sesv2 list-email-identities --region "$r" \
        --query 'EmailIdentities[].IdentityName' --output text 2>/dev/null)

  # Detect access-denied on the v2 call so empty != silently blocked
  if [ -z "$v1" ] && [ -z "$v2" ]; then
    err=$(aws_cli ses list-identities --region "$r" --output text 2>&1 >/dev/null)
    echo "$err" | grep -qi "denied\|exception\|error" && DENIED+=("$r")
    continue
  fi

  FOUND=1
  pass "${r}"
  [ -n "$v1" ] && echo "      v1: $v1"
  [ -n "$v2" ] && echo "      v2: $v2"
done

if [ "$FOUND" -eq 0 ]; then
  fail "No SES identities found in any scanned region."
fi

if [ "${#DENIED[@]}" -gt 0 ]; then
  echo ""
  info "Access denied in: ${DENIED[*]}"
  info "Add ses:ListIdentities / ses:ListEmailIdentities to see these regions."
fi

echo ""
echo "Next: inspect a region with"
echo "  aws ${PROFILE_ARGS[*]+"${PROFILE_ARGS[*]}"} sesv2 list-email-identities --region <REGION> \\"
echo "    --query 'EmailIdentities[].{Name:IdentityName,Type:IdentityType,Verified:VerifiedForSendingStatus}' --output table"
echo ""
