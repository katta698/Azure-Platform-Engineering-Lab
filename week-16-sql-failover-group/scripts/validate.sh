#!/usr/bin/env bash
# Verify week 16 against Azure, not against Terraform state.
#
#   bash scripts/validate.sh
#
# The guardrail checks at the end are a PAIR, and the pair is the point: week
# 14's PostgreSQL guardrail was "proved" by a single refusal, which is
# indistinguishable from a policy that denies everything -- and it was denying
# everything, including the week's own server. A deny needs something it
# refuses AND something it lets through.
set -uo pipefail
export MSYS_NO_PATHCONV=1

cd "$(dirname "$0")/.."

RG_P="rg-sql-wk16-dev-scus-001"
RG_S="rg-sql-wk16-dev-cus-001"
SRV_P="sql-wk16-dev-scus-001"
SRV_S="sql-wk16-dev-cus-001"
DB="orders"
FOG="fog-orders-wk16-dev-scus-001"
CR=$(printf '\r')

pass=0; fail=0
check() { # check <label> <expected> <actual>
  if [ "$2" = "$3" ]; then
    printf '  PASS  %-52s %s\n' "$1" "$3"; pass=$((pass+1))
  else
    printf '  FAIL  %-52s want %s, got %s\n' "$1" "$2" "$3"; fail=$((fail+1))
  fi
}

echo "== authentication: the login exists, and cannot be used"
# MEASURED 2026-12-06, and it corrects what this script first asserted. Azure
# ALWAYS generates an administrator login on a logical server -- CloudSA
# followed by hex -- even with administrator_login omitted and Entra-only
# authentication on. administratorLogin is never empty, so "no login exists"
# is the wrong claim to make about Azure SQL. Week 14's PostgreSQL server
# genuinely had none; the two services differ here.
#
# What is true is that the login cannot authenticate, and that is tested by
# trying it rather than by reading a flag.
for pair in "$RG_P:$SRV_P" "$RG_S:$SRV_S"; do
  rg="${pair%%:*}"; srv="${pair##*:}"
  only=$(az sql server ad-only-auth get --resource-group "$rg" --name "$srv" \
         --query azureAdOnlyAuthentication -o tsv 2>/dev/null | tr -d "$CR")
  check "Entra-only authentication on $srv" "true" "${only:-missing}"
  login=$(az sql server show --resource-group "$rg" --name "$srv" \
          --query administratorLogin -o tsv 2>/dev/null | tr -d "$CR")
  case "$login" in
    CloudSA*)
      printf '  PASS  %-52s %s\n' "the login on $srv is Azure's placeholder" "CloudSA..."
      pass=$((pass+1)) ;;
    *)
      printf '  FAIL  %-52s %s\n' "the login on $srv is Azure's placeholder" "${login:-none}"
      fail=$((fail+1)) ;;
  esac
done

refused=$(python scripts/password_login_refused.py "$SRV_P.database.windows.net" 2>/dev/null | tr -d "$CR")
check "a password login is refused by the server" "refused" "${refused:-no answer}"

echo
echo "== the database: the tier, and the replica count that doubles the bill"
# One field per call. A multi-field query read into several shell variables
# lost two of them silently on the first run and reported them as "missing",
# which reads as a missing SETTING rather than as a broken check.
dbq() { az sql db show -g "$RG_P" -s "$SRV_P" -n "$DB" --query "$1" -o tsv 2>/dev/null | tr -d "$CR"; }
check "service tier" "Hyperscale" "$(dbq 'sku.tier')"
check "vCores" "2" "$(dbq 'sku.capacity')"
check "high-availability replicas (the secondary inherits this)" "0" "$(dbq 'highAvailabilityReplicaCount')"
check "backup storage redundancy" "Local" "$(dbq 'currentBackupStorageRedundancy')"

echo
echo "== the failover group"
fogq() { az sql failover-group show -g "$RG_P" -s "$SRV_P" -n "$FOG" --query "$1" -o tsv 2>/dev/null | tr -d "$CR"; }
check "failover policy is customer managed" "Manual" "$(fogq 'readWriteEndpoint.failoverPolicy')"
check "the primary region holds the Primary role" "Primary" "$(fogq 'replicationRole')"
# The API answers with the DISPLAY name here ("Central US"), not the ARM name
# the Terraform wrote ("centralus"). Same region, two spellings.
check "the secondary is in another region" "Central US" "$(fogq 'partnerServers[0].location')"
check "and holds the Secondary role" "Secondary" "$(fogq 'partnerServers[0].replicationRole')"
check "the database is in the group" "1" "$(fogq 'length(databases)')"

echo
echo "== the listener resolves to whichever REGION is primary"
# MEASURED: the listener does not resolve to the server's own FQDN. It is a
# CNAME onto the current primary region's control ring --
#   fog-...database.windows.net -> cr12.southcentralus1-a.control.database.windows.net
# -- so the region inside that name is what moves on a failover, and the
# region is what this reads. Looking for the server name here failed against a
# perfectly healthy group on the first run.
target=$(nslookup "$FOG.database.windows.net" 2>/dev/null | tr -d "$CR" | grep -i "control.database.windows.net" | head -1)
if echo "$target" | grep -qi "southcentralus"; then
  printf '  PASS  %-52s %s\n' "listener CNAME names the primary region" "southcentralus"
  pass=$((pass+1))
else
  printf '  FAIL  %-52s %s\n' "listener CNAME names the primary region" "${target:-no CNAME found}"
  fail=$((fail+1))
fi

echo
echo "== the firewall is one address wide, and does not admit Azure"
check "firewall rules on the primary" "1" \
  "$(az sql server firewall-rule list -g "$RG_P" -s "$SRV_P" --query "length(@)" -o tsv 2>/dev/null | tr -d "$CR")"
check "no 'allow all Azure services' rule" "0" \
  "$(az sql server firewall-rule list -g "$RG_P" -s "$SRV_P" --query "length([?startIpAddress=='0.0.0.0'])" -o tsv 2>/dev/null | tr -d "$CR")"

echo
echo "== the guardrail, as a PAIR -- and in BOTH request shapes"
# A policy evaluates the REQUEST, and clients write it two different ways.
# Measured 2026-12-07: a rule matching only sku.capacity denies an explicit
# ARM request and lets `az sql db create --capacity 4` straight through,
# because the CLI sends {"sku":{"name":"HS_Gen5_4"}} and nothing else. Both
# shapes are tested here or the gate proves half of what it claims.
out=$(az sql db create -g "$RG_P" -s "$SRV_P" -n guardrail-probe \
      --edition Hyperscale --family Gen5 --capacity 4 \
      --backup-storage-redundancy Local 2>&1)
if echo "$out" | grep -qiE "RequestDisallowedByPolicy|disallowed by policy"; then
  printf '  PASS  %-52s %s\n' "4 vCores refused (composite name HS_Gen5_4)" "denied"
  pass=$((pass+1))
else
  printf '  FAIL  %-52s %s\n' "4 vCores refused (composite name HS_Gen5_4)" "NOT DENIED"
  fail=$((fail+1))
  if az sql db show -g "$RG_P" -s "$SRV_P" -n guardrail-probe >/dev/null 2>&1; then
    echo "        THE PROBE WAS CREATED AND IS BILLING AT 4 vCores. Deleting it."
    az sql db delete -g "$RG_P" -s "$SRV_P" -n guardrail-probe --yes >/dev/null 2>&1
    echo "        deleted."
  fi
fi

SUB=$(az account show --query id -o tsv | tr -d "$CR")
cat > "$PWD/.probe-body.json" <<'JSON'
{"location":"southcentralus","sku":{"name":"HS_Gen5","tier":"Hyperscale","family":"Gen5","capacity":4},"properties":{"requestedBackupStorageRedundancy":"Local"}}
JSON
out=$(az rest --method put --body "@$PWD/.probe-body.json" \
      --url "https://management.azure.com/subscriptions/$SUB/resourceGroups/$RG_P/providers/Microsoft.Sql/servers/$SRV_P/databases/guardrail-probe-explicit?api-version=2023-08-01" 2>&1)
rm -f "$PWD/.probe-body.json"
if echo "$out" | grep -qiE "RequestDisallowedByPolicy|disallowed by policy"; then
  printf '  PASS  %-52s %s\n' "4 vCores refused (explicit sku.capacity)" "denied"
  pass=$((pass+1))
else
  printf '  FAIL  %-52s %s\n' "4 vCores refused (explicit sku.capacity)" "NOT DENIED"
  fail=$((fail+1))
  az sql db delete -g "$RG_P" -s "$SRV_P" -n guardrail-probe-explicit --yes >/dev/null 2>&1
fi
# Positive half: the week's own database exists under the same policy.
check "2 vCores allowed through the same policy" "$DB" \
  "$(az sql db show -g "$RG_P" -s "$SRV_P" -n "$DB" --query name -o tsv 2>/dev/null | tr -d "$CR")"

echo
echo "  $pass passed / $fail failed"
[ "$fail" -eq 0 ] || exit 1
