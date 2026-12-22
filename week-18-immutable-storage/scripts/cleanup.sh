#!/usr/bin/env bash
# Tear down week 18, and be honest about what will not go yet.
#
#   bash scripts/cleanup.sh
#
# This week locks an immutability policy on purpose, so the first run CANNOT
# finish. The locked container, the storage account holding it and the
# resource group around it all survive until the retention period expires.
# That is the property being taught, not a bug -- run this again the next day.
set -uo pipefail
export MSYS_NO_PATHCONV=1

cd "$(dirname "$0")/.."
RG="rg-immutable-wk18-dev-scus-001"
SA="stwk18devscus001"

echo "== clear the legal hold first, or its container never goes"
az storage container legal-hold clear --account-name "$SA" \
  --container-name hold --tags week18 --resource-group "$RG" >/dev/null 2>&1 \
  && echo "  hold cleared" || echo "  no hold to clear (or the account is already gone)"

echo
echo "== what is still protected"
for c in locked unlocked hold; do
  st=$(az storage container immutability-policy show --account-name "$SA" \
       --container-name "$c" --query state -o tsv 2>/dev/null | tr -d '\r')
  [ -n "$st" ] && echo "  $c: immutability policy $st" || echo "  $c: no policy"
done

echo
echo "== terraform destroy"
cd terraform
rc=0
terraform destroy -input=false -no-color -auto-approve \
  -var "deployer_object_id=$(az ad signed-in-user show --query id -o tsv | tr -d '\r')" \
  | tee "../logs/destroy-$(date -u +%Y%m%dT%H%M%SZ).log" || rc=$?
cd ..

if [ $rc -ne 0 ]; then
  echo
  echo "DESTROY DID NOT COMPLETE -- expected on the first run."
  echo "A locked policy cannot be deleted, so neither can its container,"
  echo "the account, or the resource group. Run this again after the"
  echo "retention period expires."
fi

echo
echo "== what Azure says is left"
exists=$(az group exists --name "$RG" | tr -d '\r')
echo "  resource group $RG exists: $exists"

stragglers=$(az resource list --query "[?contains(name,'wk18')].name" -o tsv | tr -d '\r')
if [ -n "$stragglers" ]; then
  echo "  still named wk18:"
  echo "$stragglers" | sed 's/^/    /'
else
  echo "  no resource anywhere in the subscription is named wk18"
fi

echo
if [ "$exists" = "false" ] && [ -z "$stragglers" ]; then
  echo "CLEAN."
else
  echo "NOT CLEAN YET -- read the lines above. If the only thing left is the"
  echo "locked container and what contains it, that is this week working as"
  echo "designed. Run again tomorrow."
  exit 1
fi
