#!/usr/bin/env bash
#
# Copyright (c) 2025 Donato Corbacio. All rights reserved.
# Licensed under the terms of the LICENSE file at the repository root.
#
# Nightly reset of the public demo organization (Nortiva Solutions S.r.l.,
# org id 3, used by visitors through the "demo" account). Undoes anything a
# visitor created, edited or deleted:
#   1. reseeds org 3 from bcm-v2-backend/sql/DML/seed-demo-org.sql
#      (contracts, costs and revenues, budgets, suppliers, Nortiva's IBAN)
#   2. resets the "demo" user's password and turns off any 2FA a visitor
#      enabled on it; setting another account's password asks for the
#      admin's own password again (POST /auth/reauth, X-Reauth-Token)
#   2b. creates "demo-admin" the first time: the public administrator who
#      only looks (the backend refuses it every change,
#      BCM_DEMO_READ_ONLY_USERNAME)
#   3. attaches the purchase invoices (scripts/seed_demo_purchase_invoices.py):
#      one paid by SEPA, one waiting for confirmation, one with a changed IBAN
#      that the anti-fraud check blocks
#
# Runs on the production VM from cron:
#   15 4 * * * /home/ubuntu/bcm-v2/bcm-v2-docker/ops/demo/demo-reset.sh
#
# Secrets never live in this file or in its log:
#   - MySQL: the root password is read inside the container from its own
#     environment (same as ops/backup/backup.sh)
#   - "demo_admin", an internal ADMIN account used only by this script and
#     never published: its password is read from ~/.bcm_demo_admin_pw (chmod 600)
#   - "demo" and "demo-admin" are the public accounts; their passwords are
#     printed on the login page on purpose, so they are not secrets
#
# Idempotent and safe to re-run by hand. Scoped to the demo organization only
# (slug nortiva-solutions; numeric id 3 before ids became UUIDs, ADR-0009).
set -euo pipefail

DEMO_USERNAME="demo"
DEMO_PASSWORD="BcmDemo#2026"
DEMO_ADMIN_USERNAME="demo-admin"
DEMO_ADMIN_PASSWORD="Guarda#SenzaToccare26"
ADMIN_USERNAME="demo_admin"
ADMIN_PW_FILE="${ADMIN_PW_FILE:-$HOME/.bcm_demo_admin_pw}"

BCM_DIR="${BCM_DIR:-$HOME/bcm-v2}"
BACKEND_DIR="$BCM_DIR/bcm-v2-backend"
MYSQL_CONTAINER="${MYSQL_CONTAINER:-bcm-mysql}"
BACKEND_CONTAINER="${BACKEND_CONTAINER:-bcm-backend}"
BASE_URL="${BASE_URL:-http://127.0.0.1:8090/api/v1}"
LOG_FILE="${LOG_FILE:-$HOME/demo-reset.log}"

log() { echo "[$(date -u +%FT%TZ)] $*"; }

# SQL as root, authenticated inside the container (its Docker secret): no
# password on this host.
mysql_root() {
  docker exec -i "$MYSQL_CONTAINER" sh -c \
    'MYSQL_PWD="$(cat /run/secrets/DB_ROOT_PASSWORD 2>/dev/null || printf %s "$MYSQL_ROOT_PASSWORD")" exec mysql -N --default-character-set=utf8mb4 -u root bcm'
}

login() { # username password -> JWT on stdout
  curl -sS --fail -X POST "$BASE_URL/auth/login" -H "Content-Type: application/json" \
    -d "$(python3 -c 'import json,sys; print(json.dumps({"username": sys.argv[1], "password": sys.argv[2]}))' "$1" "$2")" \
    | python3 -c 'import json,sys; print(json.load(sys.stdin)["token"])'
}

{
log "=== demo reset starting ==="
ADMIN_PW=$(cat "$ADMIN_PW_FILE")

# 1) Dataset
log "reseeding the demo organization from seed-demo-org.sql..."
mysql_root < "$BACKEND_DIR/sql/DML/seed-demo-org.sql"

# 1a) The demo organization, found the way the seed finds it: ids are UUIDs
#     (ADR-0009), so not a number written here. It must be a well-formed UUID
#     before anything below uses it: an empty value would turn the rm -rf of
#     step 1b into the upload folders of every organization.
UUID_RE='^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
ORG_ID=$(echo "SELECT id FROM organizations WHERE slug='nortiva-solutions' OR legacy_id=3 ORDER BY (slug='nortiva-solutions') DESC LIMIT 1;" | mysql_root)
if ! [[ "$ORG_ID" =~ $UUID_RE ]]; then
  log "ERROR: demo organization not found (got '${ORG_ID}'): stopping, nothing removed"
  exit 1
fi
# Its numeric id from before V55, if any: files uploaded back then live under it.
LEGACY_ORG_ID=$(echo "SELECT COALESCE(legacy_id, '') FROM organizations WHERE id='${ORG_ID}';" | mysql_root)
if [[ -n "$LEGACY_ORG_ID" && ! "$LEGACY_ORG_ID" =~ ^[1-9][0-9]*$ ]]; then
  log "ERROR: unexpected legacy id '${LEGACY_ORG_ID}': stopping, nothing removed"
  exit 1
fi
log "demo organization: ${ORG_ID}${LEGACY_ORG_ID:+ (legacy id ${LEGACY_ORG_ID})}"

# 1b) Stored files of the demo org. The seed just deleted every contract of
#     org $ORG_ID, and with them (ON DELETE CASCADE) their document, invoice
#     and SEPA rows, but not the files on disk: they piled up night after
#     night (702 invoice files for 17 invoices by 2026-11-05). Nothing points
#     at them any more, and tonight's files are uploaded below. Same roots as
#     LocalStorageService.deleteOrganizationFiles, under the organization's
#     UUID and under its pre-V55 numeric id (both validated in step 1a).
log "removing the demo organization's stored files (orphans of the reseed)..."
DIRS=""
for name in "$ORG_ID" $LEGACY_ORG_ID; do
  DIRS="$DIRS /app/uploads/contracts/${name} /app/uploads/invoices/${name} /app/uploads/sepa/${name}"
done
docker exec "$BACKEND_CONTAINER" sh -c "rm -rf ${DIRS}"

# 2) Demo user: 2FA off by SQL (there's no admin API to turn off someone
#    else's 2FA), password through the real API so it is hashed like any other.
echo "UPDATE users SET totp_enabled=0, totp_secret_encrypted=NULL WHERE username='${DEMO_USERNAME}' AND organization_id='${ORG_ID}';" | mysql_root
ADMIN_TOKEN=$(login "$ADMIN_USERNAME" "$ADMIN_PW")
DEMO_USER_ID=$(echo "SELECT id FROM users WHERE username='${DEMO_USERNAME}' AND organization_id='${ORG_ID}';" | mysql_root)
# Another account's password: the backend asks the admin's own password again
# (ReauthenticationService, ASVS 7.5.1), or answers 428. demo_admin has no 2FA.
REAUTH_TOKEN=$(curl -sS --fail -X POST "$BASE_URL/auth/reauth" \
  -H "Authorization: Bearer ${ADMIN_TOKEN}" -H "Content-Type: application/json" \
  -d "$(python3 -c 'import json,sys; print(json.dumps({"password": sys.argv[1]}))' "$ADMIN_PW")" \
  | python3 -c 'import json,sys; print(json.load(sys.stdin)["reauthToken"])') || REAUTH_TOKEN=""
STATUS=$(curl -sS -o /dev/null -w "%{http_code}" -X PATCH "$BASE_URL/users/${DEMO_USER_ID}" \
  -H "Authorization: Bearer ${ADMIN_TOKEN}" -H "X-Reauth-Token: ${REAUTH_TOKEN}" -H "Content-Type: application/json" \
  -d "$(python3 -c 'import json,sys; print(json.dumps({"password": sys.argv[1]}))' "$DEMO_PASSWORD")")
if [[ "$STATUS" == 2* ]]; then
  log "reset demo password: HTTP ${STATUS}"
else
  log "ERROR: demo password not reset (HTTP ${STATUS})"
fi

# 2b) The public read-only administrator, created the first time. Nothing
#     resets it afterwards, and nothing needs to: it can't change its own
#     password or turn on 2FA (every change is refused to it), and BCM lets no
#     admin set another admin's password.
DEMO_ADMIN_ID=$(echo "SELECT id FROM users WHERE username='${DEMO_ADMIN_USERNAME}' AND organization_id='${ORG_ID}';" | mysql_root)
if [[ -n "$DEMO_ADMIN_ID" ]]; then
  log "demo-admin present"
else
  ADMIN_ROLE_ID=$(echo "SELECT id FROM roles WHERE role='ADMIN';" | mysql_root)
  # Every user stands for one manager (users.manager_id is NOT NULL, one user
  # per manager): the one a failed earlier run left unlinked, else a new one.
  # Its email is rewritten under nortiva.example every night by the seed.
  DEMO_ADMIN_MANAGER_ID=$(echo "SELECT m.id FROM managers m LEFT JOIN users u ON u.manager_id = m.id WHERE m.organization_id='${ORG_ID}' AND u.id IS NULL AND m.first_name='Giulia' AND m.last_name='Ferraro' LIMIT 1;" | mysql_root)
  if [[ -z "$DEMO_ADMIN_MANAGER_ID" ]]; then
    DEMO_ADMIN_MANAGER_ID=$(curl -sS --fail -X POST "$BASE_URL/managers" -H "Authorization: Bearer ${ADMIN_TOKEN}" -H "Content-Type: application/json" \
      -d '{"firstName": "Giulia", "lastName": "Ferraro", "email": "demo-admin@nortiva.example", "department": "Amministrazione"}' \
      | python3 -c 'import json,sys; print(json.load(sys.stdin)["id"])') || DEMO_ADMIN_MANAGER_ID=""
  fi
  # A new account's password is chosen by its creator: the admin's own password first.
  CREATE_REAUTH=$(curl -sS --fail -X POST "$BASE_URL/auth/reauth"     -H "Authorization: Bearer ${ADMIN_TOKEN}" -H "Content-Type: application/json"     -d "$(python3 -c 'import json,sys; print(json.dumps({"password": sys.argv[1]}))' "$ADMIN_PW")"     | python3 -c 'import json,sys; print(json.load(sys.stdin)["reauthToken"])') || CREATE_REAUTH=""
  STATUS=$(curl -sS -o /dev/null -w "%{http_code}" -X POST "$BASE_URL/users"     -H "Authorization: Bearer ${ADMIN_TOKEN}" -H "X-Reauth-Token: ${CREATE_REAUTH}" -H "Content-Type: application/json"     -d "$(python3 -c 'import json,sys; print(json.dumps({"username": sys.argv[1], "password": sys.argv[2], "roleId": sys.argv[3], "managerId": sys.argv[4], "verified": True}))'       "$DEMO_ADMIN_USERNAME" "$DEMO_ADMIN_PASSWORD" "$ADMIN_ROLE_ID" "$DEMO_ADMIN_MANAGER_ID")")
  if [[ "$STATUS" == 2* ]]; then
    log "demo-admin created: HTTP ${STATUS}"
  else
    log "ERROR: demo-admin not created (HTTP ${STATUS})"
  fi
fi

# 3) Purchase invoices, on the two purchase contracts looked up by number
#    (their ids change every night).
contract_id() { echo "SELECT id FROM contracts WHERE contract_number='$1' AND organization_id='${ORG_ID}';" | mysql_root; }
CLOUD_ID=$(contract_id NRT-117)
ADVISORY_ID=$(contract_id NRT-118)
log "attaching purchase invoices to contracts $CLOUD_ID (cloud) and $ADVISORY_ID (advisory)..."
BCM_DEMO_PASSWORD="$DEMO_PASSWORD" BCM_ADMIN_PASSWORD="$ADMIN_PW" \
  python3 "$BACKEND_DIR/scripts/seed_demo_purchase_invoices.py" --base-url "$BASE_URL" \
    --cloud-contract-id "$CLOUD_ID" --advisory-contract-id "$ADVISORY_ID" \
    --demo-username "$DEMO_USERNAME" --admin-username "$ADMIN_USERNAME" \
  || log "WARN: purchase invoices not attached as expected (see above)"

log "=== demo reset done ==="
} >> "$LOG_FILE" 2>&1
