#!/usr/bin/env bash
# Verify week 16 against Azure, not against Terraform state.
#
#   bash scripts/validate.sh
#
# Checks 8 and 9 are a PAIR, and the pair is the point: week 14's PostgreSQL
# guardrail was "proved" by a single refusal, which is indistinguishable from a
# policy that denies everything -- and it was denying everything, including the
# week's own server. A deny needs something it refuses AND something it lets
# through.
set -uo pipefail
export MSYS_NO_PATHCONV=1

cd "$(dirname "$0")/.."

RG_P="rg-sql-wk16-dev-scus-001"
RG_S="rg-sql-wk16-dev-ncus-001"
SRV_P="sql-wk16-dev-scus-001"
SRV_S="sql-wk16-dev-ncus-001"
DB="orders"
FOG="fog-orders-wk16-dev-scus-001"

pass=0; fail=0
check() { # check <label> <expected> <actual>
  if [ "$2" = "$3" ]; then
    printf '  PASS  %-52s %s\n' "$1" "$3"; pass=$((pass+1))
  else
    printf '  FAIL  %-52s want %s, got %s\n' "$1" "$2" "$3"; fail=$((fail+1))
  fi
}

echo "== authentication: no SQL login exists on either server"
for pair in "$RG_P:$SRV_P" "$RG_S:$SRV_S"; do
  rg="${pair%%:*}"; srv="${pair##*:}"
  only=$(az sql server ad-only-auth get --resource-group "$rg" --name "$srv" \
         --query azureAdOnlyAuthentication -o tsv 2>/dev/null | tr -d '\r')
  check "Entra-only authentication on $srv" "true" "${only:-missing}"
  login=$(az sql server show --resource-group "$rg" --name "$srv" \
          --query administratorLogin -o tsv 2>/dev/null | tr -d '\r')
  check "no SQL administrator login on $srv" "" "$login"
done

echo
echo "== the database: the tier, and the replica count that doubles the bill"
read -r tier cap replicas backup < <(az sql db show -g "$RG_P" -s "$SRV_P" -n "$DB" \
  --query "[sku.tier, sku.capacity, highAvailabilityReplicaCount, currentBackupStorageRedundancy]" \
  -o tsv 2>/dev/null | tr '\t' ' ' | tr -d '\r')
check "service tier" "Hyperscale" "${tier:-missing}"
check "vCores" "2" "${cap:-missing}"
check "high-availability replicas (geo-secondary inherits this)" "0" "${replicas:-0}"
check "backup storage redundancy" "Local" "${backup:-missing}"

echo
echo "== the failover group"
read -r pol primary < <(az sql failover-group show -g "$RG_P" -s "$SRV_P" -n "$FOG" \
  --query "[readWriteEndpoint.failoverPolicy, replicationRole]" -o tsv 2>/dev/null \
  | tr '\t' ' ' | tr -d '\r')
check "failover policy is customer managed" "Manual" "${pol:-missing}"
check "the primary region holds the Primary role" "Primary" "${primary:-missing}"

partner=$(az sql failover-group show -g "$RG_P" -s "$SRV_P" -n "$FOG" \
  --query "partnerServers[0].location" -o tsv 2>/dev/null | tr -d '\r')
check "the secondary is in another region" "northcentralus" "${partner:-missing}"

dbs=$(az sql failover-group show -g "$RG_P" -s "$SRV_P" -n "$FOG" \
      --query "length(databases)" -o tsv 2>/dev/null | tr -d '\r')
check "the database is in the group" "1" "${dbs:-0}"

echo
echo "== the listener resolves to whichever server is primary"
# The listener is a CNAME. nslookup is used rather than a SQL connection
# because this check must say WHERE the name points, not merely that something
# answered on 1433.
target=$(nslookup "$FOG.database.windows.net" 2>/dev/null \
         | grep -iE "canonical name|Name:" | tr -d '\r' | tail -2 | head -1)
if echo "$target" | grep -qi "$SRV_P"; then
  printf '  PASS  %-52s %s\n' "listener points at the primary server" "$SRV_P"
  pass=$((pass+1))
else
  printf '  FAIL  %-52s %s\n' "listener points at the primary server" "${target:-no CNAME}"
  fail=$((fail+1))
fi

echo
echo "== the firewall is one address wide, and does not admit Azure"
rules=$(az sql server firewall-rule list -g "$RG_P" -s "$SRV_P" \
        --query "length(@)" -o tsv 2>/dev/null | tr -d '\r')
check "firewall rules on the primary" "1" "${rules:-0}"
allowazure=$(az sql server firewall-rule list -g "$RG_P" -s "$SRV_P" \
             --query "length([?startIpAddress=='0.0.0.0'])" -o tsv 2>/dev/null | tr -d '\r')
check "no 'allow all Azure services' rule" "0" "${allowazure:-0}"

echo
echo "== the guardrail, as a PAIR"
# Negative half: a 4-vCore database must be refused by the management-group
# policy, not by a quota and not by a typo.
out=$(az sql db create -g "$RG_P" -s "$SRV_P" -n guardrail-probe \
      --edition Hyperscale --family Gen5 --capacity 4 \
      --backup-storage-redundancy Local 2>&1)
if echo "$out" | grep -qiE "RequestDisallowedByPolicy|disallowed by policy"; then
  printf '  PASS  %-52s %s\n' "4 vCores refused by lab-deny-large-sql-dbs" "denied"
  pass=$((pass+1))
else
  printf '  FAIL  %-52s %s\n' "4 vCores refused by lab-deny-large-sql-dbs" \
    "$(echo "$out" | head -1)"
  fail=$((fail+1))
  # If it was CREATED rather than denied, it is billing. Say so loudly.
  if az sql db show -g "$RG_P" -s "$SRV_P" -n guardrail-probe >/dev/null 2>&1; then
    echo "        THE PROBE WAS CREATED AND IS BILLING AT 4 vCores. Deleting it."
    az sql db delete -g "$RG_P" -s "$SRV_P" -n guardrail-probe --yes >/dev/null 2>&1
  fi
fi
# Positive half: the week's own database exists under the same policy.
alive=$(az sql db show -g "$RG_P" -s "$SRV_P" -n "$DB" --query name -o tsv 2>/dev/null | tr -d '\r')
check "2 vCores allowed through the same policy" "$DB" "${alive:-missing}"

echo
echo "  $pass passed / $fail failed"
[ "$fail" -eq 0 ] || exit 1
