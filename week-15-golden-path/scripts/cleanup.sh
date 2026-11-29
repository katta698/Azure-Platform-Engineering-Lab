#!/usr/bin/env bash
# Week 15 — teardown, verified against Azure rather than against the exit
# code of the destroy.
#
# THE REGISTRY IS THE ONE THAT MATTERS. It bills 0.1666/day -- about $5 a
# month -- whether or not an image is ever pulled, and $5 a month is small
# enough to never be noticed on an invoice. Week 14's risk announced itself;
# this one would not.
#
# Usage:  bash week-15-golden-path/scripts/cleanup.sh
set -uo pipefail
export MSYS_NO_PATHCONV=1

HERE="$(cd "$(dirname "$0")" && pwd)"
RG="rg-goldenpath-lab-dev-scus-001"
ROOT="$(cygpath -w "$(cd "$HERE/../.." && pwd)")"

echo "== figures first -- teardown is the only irreversible step in a week"
python "$ROOT\\scripts\\check_figures_before_destroy.py" week-15-golden-path
rc=$?
[ $rc -eq 0 ] || { echo "figure check failed ($rc). NOT destroying."; exit $rc; }

echo
echo "== deleting the resource group   $(date -u +%H:%M:%SZ)"
if az group show -n "$RG" -o none 2>/dev/null; then
  az group delete -n "$RG" --yes --no-wait -o none
  for i in $(seq 1 60); do
    az group show -n "$RG" -o none 2>/dev/null || break
    sleep 30
  done
fi

echo "== terraform destroy (clears state, and removes the Entra objects)"
cd "$HERE/../terraform"
terraform destroy -input=false -auto-approve
echo "  destroy exit: $?  -- not trusted, see the counts below"

echo
echo "== what Azure says is left   $(date -u +%H:%M:%SZ)"
left=0
count() {
  n=$(az resource list --query "length([?type=='$2'])" -o tsv 2>/dev/null | tr -d '\r')
  n=${n:-unknown}
  printf "  %-36s %s\n" "$1" "$n"
  [ "$n" = "0" ] || left=$((left+1))
}
count "container registries"      "Microsoft.ContainerRegistry/registries"
count "container app environments" "Microsoft.App/managedEnvironments"
count "container apps"            "Microsoft.App/containerApps"
count "log analytics workspaces"  "Microsoft.OperationalInsights/workspaces"
count "user-assigned identities"  "Microsoft.ManagedIdentity/userAssignedIdentities"

RG_LEFT=$(az group list --query "length([?name=='$RG'])" -o tsv 2>/dev/null | tr -d '\r')
printf "  %-36s %s\n" "the resource group" "${RG_LEFT:-unknown}"
[ "${RG_LEFT:-1}" = "0" ] || left=$((left+1))

# The Entra app registration lives in the tenant, not the resource group, so
# deleting the group leaves it behind -- the same shape as week 02's
# remediation identity whose role assignments outlived it.
APPS=$(az ad app list --display-name "sp-gh-deploy-wk15-dev-scus-001" \
        --query "length(@)" -o tsv 2>/dev/null | tr -d '\r')
printf "  %-36s %s\n" "CI app registrations (tenant scope)" "${APPS:-unknown}"
[ "${APPS:-1}" = "0" ] || left=$((left+1))

echo
if [ "$left" = "0" ]; then
  echo "  clean. Nothing from this week is billing."
else
  echo "  $left CHECK(S) NOT ZERO -- something survives. The registry is the"
  echo "  one that costs money quietly; check it first."
  exit 1
fi
