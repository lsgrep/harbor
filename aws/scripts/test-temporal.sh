#!/bin/bash
# Test Temporal accessibility: public (should fail) + private (via overlay instance)

TF_DIR="$(cd "$(dirname "$0")/.." && pwd)"
instances="$(terraform -chdir="$TF_DIR" output -json instances)"
DB_PUBLIC_IP="$(jq -r '.db.public_ip' <<<"$instances")"
DB_PRIVATE_IP="$(jq -r '.db.private_ip' <<<"$instances")"
OVERLAY_PUBLIC_IP="$(jq -r '.overlay.public_ip' <<<"$instances")"
SSH_KEY="${HOME}/.ssh/id_ed25519"
TIMEOUT=3

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m'

pass() { echo -e "  ${GREEN}✓${NC} $1"; }
fail() { echo -e "  ${RED}✗${NC} $1"; }
info() { echo -e "  ${YELLOW}→${NC} $1"; }

check_port() {
  nc -z -w "$TIMEOUT" "$1" "$2" 2>/dev/null
}

echo ""
echo "── Public access (should be BLOCKED) ──────────────────────────────────────"

for port in 7233 8080; do
  if check_port "$DB_PUBLIC_IP" "$port"; then
    fail "Port $port is publicly reachable — expected blocked"
  else
    pass "Port $port is blocked publicly"
  fi
done

echo ""
echo "── Private access via overlay (${OVERLAY_PUBLIC_IP}) ────────────────────────"
info "SSH-ing into overlay to test private connectivity to db (${DB_PRIVATE_IP})..."

ssh -i "$SSH_KEY" \
  -o StrictHostKeyChecking=no \
  -o ConnectTimeout=5 \
  "ubuntu@${OVERLAY_PUBLIC_IP}" bash << EOF
RED='\033[0;31m'; GREEN='\033[0;32m'; NC='\033[0m'
pass() { echo -e "  \${GREEN}✓\${NC} \$1"; }
fail() { echo -e "  \${RED}✗\${NC} \$1"; }

for port in 7233 8080 5432; do
  if nc -z -w 3 "${DB_PRIVATE_IP}" "\$port" 2>/dev/null; then
    pass "Port \$port reachable on private IP ${DB_PRIVATE_IP}"
  else
    fail "Port \$port NOT reachable on private IP ${DB_PRIVATE_IP}"
  fi
done
EOF

echo ""
