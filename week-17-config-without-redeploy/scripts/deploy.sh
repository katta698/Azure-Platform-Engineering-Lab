#!/usr/bin/env bash
# Deploy week 17: an App Configuration store, a Key Vault, and an app that
# reads both with its own identity.
#
#   bash scripts/deploy.sh
#
# RUNNING ON LOCAL STATE, 2026-12-12. HashiCorp reported a Major System
# Outage and app.terraform.io times out, so the cloud block in versions.tf is
# commented out. That makes the state file on this disk the only record of
# what exists -- so it is backed up before every apply, and migrating back to
# HCP is one command once the outage clears.
set -uo pipefail
export MSYS_NO_PATHCONV=1

cd "$(dirname "$0")/.."
WEEK="$(basename "$PWD")"
REPO="$(cd ../ && pwd)"
# MSYS_NO_PATHCONV=1 keeps Azure resource IDs intact for `az`, and it also
# stops Git Bash rewriting /c/... for a NATIVE binary. Windows python then
# reads /c/Projects/... as C:\c\Projects\... and reports the file missing.
REPO_WIN="$(cygpath -w "$REPO")"

echo "== the price gate first"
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
for ns in Microsoft.AppConfiguration Microsoft.KeyVault Microsoft.App Microsoft.ContainerRegistry; do
  state=$(az provider show --namespace "$ns" --query registrationState -o tsv | tr -d '\r')
  echo "  $ns: $state"
  [ "$state" = "Registered" ] || az provider register --namespace "$ns" --wait
done

# The data-plane roles. Being Owner on the subscription does not let you write
# a key-value or a secret: those are separate, data-plane permissions, and
# with local_auth_enabled = false there is no access key to fall back on.
echo
echo "== the identity running this, which needs data-plane roles"
DEPLOYER=$(az ad signed-in-user show --query id -o tsv | tr -d '\r')
if [ -z "$DEPLOYER" ]; then
  echo "  could not read the signed-in user. Not guessing an object ID."
  exit 1
fi
echo "  object ID read (not printed)"

cd terraform

# Local state is the single copy of what exists. A lost state file means
# resources nobody is tracking and a bill nobody expects.
if [ -f terraform.tfstate ]; then
  cp -f terraform.tfstate "terraform.tfstate.backup-$(date -u +%Y%m%dT%H%M%SZ)"
  echo
  echo "== state backed up before touching anything"
fi

echo
echo "== terraform init"
terraform init -input=false -no-color >/dev/null || exit 1

echo
echo "== terraform plan"
rc=0
terraform plan -input=false -no-color -out=wk17.tfplan \
  -var "deployer_object_id=$DEPLOYER" || rc=$?
[ $rc -eq 0 ] || { echo "PLAN FAILED ($rc)"; exit $rc; }

echo
echo "== terraform apply"
rc=0
terraform apply -input=false -no-color wk17.tfplan | tee "../logs/apply-$(date -u +%Y%m%dT%H%M%SZ).log" || rc=$?
rm -f wk17.tfplan
if [ $rc -ne 0 ]; then
  echo
  echo "APPLY FAILED ($rc) -- resources may exist AND MAY BE BILLING."
  echo "Run: bash scripts/cleanup.sh"
  exit $rc
fi

APP_URL=$(terraform output -raw app_url | tr -d '\r')
REGISTRY=$(terraform output -raw registry | tr -d '\r')
cd ..

echo
echo "== built, not yet serving the real image"
echo "  app      : $APP_URL"
echo "  registry : $REGISTRY"
echo "  next     : bash scripts/build_and_push.sh    (the app image)"
echo "             then prove it in the portal -- change a key, read the app"
echo "             bash scripts/cleanup.sh           (the registry bills per day)"
