#!/usr/bin/env bash
# Destroy week 17, then ask Azure what is left.
#
#   bash scripts/cleanup.sh
#
# The registry bills per day, so this is not optional. The checks after the
# destroy exist because a deleted key vault is not gone: it is recoverable for
# its retention period and its NAME stays taken, which costs nothing and so
# nothing complains until the next run cannot reuse the name.
set -uo pipefail
export MSYS_NO_PATHCONV=1

cd "$(dirname "$0")/.."
SUFFIX="wk17-dev-scus-001"
RG="rg-config-$SUFFIX"
VAULT="kv-$(echo "$SUFFIX" | tr -d '-')"

cd terraform

if [ -f terraform.tfstate ]; then
  cp -f terraform.tfstate "terraform.tfstate.backup-$(date -u +%Y%m%dT%H%M%SZ)"
fi

echo "== terraform destroy"
rc=0
terraform destroy -input=false -no-color -auto-approve \
  -var "deployer_object_id=$(az ad signed-in-user show --query id -o tsv | tr -d '\r')" \
  | tee "../logs/destroy-$(date -u +%Y%m%dT%H%M%SZ).log" || rc=$?
cd ..
[ $rc -eq 0 ] || echo "DESTROY EXITED $rc -- the checks below say what survived."

echo
echo "== what Azure says is left"

exists=$(az group exists --name "$RG" | tr -d '\r')
echo "  resource group $RG exists: $exists"

# Named rather than scoped to the resource group, because the group may be
# gone while something created outside it is not.
stragglers=$(az resource list --query "[?contains(name,'wk17')].name" -o tsv | tr -d '\r')
if [ -n "$stragglers" ]; then
  echo "  RESOURCES STILL NAMED wk17:"
  echo "$stragglers" | sed 's/^/    /'
else
  echo "  no resource anywhere in the subscription is named wk17"
fi

# A soft-deleted vault holds the name and does not appear in `az resource list`.
deleted=$(az keyvault list-deleted --query "[?name=='$VAULT'].name" -o tsv | tr -d '\r')
if [ -n "$deleted" ]; then
  echo "  SOFT-DELETED VAULT STILL HOLDS THE NAME: $deleted"
  echo "    purge with: az keyvault purge --name $VAULT"
else
  echo "  no soft-deleted vault is holding $VAULT"
fi

echo
if [ "$exists" = "false" ] && [ -z "$stragglers" ] && [ -z "$deleted" ]; then
  echo "CLEAN."
else
  echo "NOT CLEAN -- read the lines above."
  exit 1
fi
