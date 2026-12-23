#!/usr/bin/env bash
# Deploy week 18: a storage account, three containers, and a time-based
# retention policy that is created UNLOCKED.
#
#   bash scripts/deploy.sh
#
# Nothing here locks anything. Locking is done by hand in the portal, because
# it is the only irreversible step in the week and a reader has to see the
# warning before taking it.
set -uo pipefail
export MSYS_NO_PATHCONV=1

cd "$(dirname "$0")/.."
WEEK="$(basename "$PWD")"
REPO="$(cd ../ && pwd)"
# MSYS_NO_PATHCONV=1 is needed so Azure resource IDs survive the trip to `az`,
# and it also stops Git Bash rewriting /c/... on its way to a NATIVE binary.
# Windows python then reads /c/Projects/... as C:\c\Projects\... and reports
# the file missing. Native callers get the Windows spelling.
REPO_WIN="$(cygpath -w "$REPO")"

echo "== the price gate first"
# price_check.py resolves its week argument against the CURRENT directory,
# so it has to run from the repo root, not from inside the week.
(cd "$REPO" && python "$REPO_WIN\scripts\price_check.py" "$WEEK") >/dev/null || {
  echo "PRICE GATE FAILED -- a flat meter is unacknowledged. Nothing deployed."
  exit 1
}
echo "  every flat meter acknowledged in meters.json"

echo
echo "== who am I"
az account show --query "{sub:name, user:user.name}" -o tsv || exit 1

echo
echo "== resource providers"
for ns in Microsoft.Storage; do
  state=$(az provider show --namespace "$ns" --query registrationState -o tsv | tr -d '\r')
  echo "  $ns: $state"
  [ "$state" = "Registered" ] || az provider register --namespace "$ns" --wait
done

# Shared access keys are off on this account, so the provider uploads blobs as
# the signed-in Entra identity. That needs a DATA-plane role; subscription
# Owner is control-plane and does not include it.
echo
echo "== the identity running this, which needs a data-plane role"
DEPLOYER=$(az ad signed-in-user show --query id -o tsv | tr -d '\r')
if [ -z "$DEPLOYER" ]; then
  echo "  could not read the signed-in user. Not guessing an object ID."
  exit 1
fi
echo "  object ID read (not printed)"

cd terraform

echo
echo "== terraform init"
terraform init -input=false -no-color >/dev/null || exit 1

# A new HCP workspace defaults to REMOTE execution, and the failure names the
# wrong thing: `exec: "az": executable file not found in $PATH`, which reads
# as a broken local toolchain. It is not -- the plan is running on
# HashiCorp's agent, where az does not exist. Week 16 lost an hour to this.
python "$REPO_WIN\scripts\hcp_workspace_local.py" azure-week-18-dev || {
  echo "  could not confirm the workspace runs LOCAL execution."
  exit 1
}

echo
echo "== terraform plan"
rc=0
terraform plan -input=false -no-color -out=wk18.tfplan \
  -var "deployer_object_id=$DEPLOYER" || rc=$?
[ $rc -eq 0 ] || { echo "PLAN FAILED ($rc)"; exit $rc; }

echo
echo "== terraform apply"
rc=0
terraform apply -input=false -no-color wk18.tfplan | tee "../logs/apply-$(date -u +%Y%m%dT%H%M%SZ).log" || rc=$?
rm -f wk18.tfplan
if [ $rc -ne 0 ]; then
  echo
  echo "APPLY FAILED ($rc) -- resources may exist."
  echo "Run: bash scripts/cleanup.sh"
  exit $rc
fi

SA=$(terraform output -raw storage_account | tr -d '\r')
DAYS=$(terraform output -raw retention_days | tr -d '\r')
cd ..

echo
echo "== built, and NOTHING is locked yet"
echo "  account   : $SA"
echo "  retention : $DAYS day(s), policy state UNLOCKED on both containers"
echo
echo "  next, in the PORTAL, in this order:"
echo "    1. photograph the unlocked policy          (figure 04)"
echo "    2. photograph the lock dialog's warning    (figure 05)"
echo "    3. lock the policy on the 'locked' container ONLY"
echo "    4. bash scripts/validate.sh"
echo
echo "  locking is irreversible. The container, the account and the resource"
echo "  group cannot be deleted for $DAYS day(s) afterwards."
