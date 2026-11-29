#!/usr/bin/env bash
# Week 15 — deploy the platform an app team consumes.
#
# The registry bills 0.1666/day whether or not anything is pushed to it, so
# this is the resource cleanup.sh must not miss. Container Apps at zero
# replicas costs nothing.
#
# Usage:  bash week-15-golden-path/scripts/deploy.sh
set -uo pipefail
export MSYS_NO_PATHCONV=1

HERE="$(cd "$(dirname "$0")" && pwd)"
TF="$HERE/../terraform"

# MSYS_NO_PATHCONV=1 keeps Azure resource IDs intact on their way to `az`,
# and also stops Git Bash rewriting a POSIX path for a NATIVE binary -- so
# Windows Python receives /c/Projects/... and cannot open it.
ROOT="$(cygpath -w "$(cd "$HERE/../.." && pwd)")"
ROOT_POSIX="$(cd "$HERE/../.." && pwd)"

REGISTRY="acrwk15devscus001"
RG="rg-goldenpath-lab-dev-scus-001"
REPO="katta698/Azure-Platform-Engineering-Lab"
BRANCH="main"

# shellcheck source=/dev/null
source "$ROOT_POSIX/scripts/require_gh_account.sh" || exit 1

echo "== provider registration (subscription-wide, deliberately not in Terraform)"
for p in Microsoft.App Microsoft.ContainerRegistry Microsoft.OperationalInsights Microsoft.ManagedIdentity; do
  state=$(az provider show -n "$p" --query registrationState -o tsv 2>/dev/null | tr -d '\r')
  if [ "$state" != "Registered" ]; then
    echo "  registering $p (was $state)"; az provider register -n "$p" >/dev/null
  else
    echo "  $p Registered"
  fi
done

echo
echo "== cost gate"
GATE="$(mktemp)"
if ! python "$ROOT\\scripts\\price_check.py" week-15-golden-path >"$GATE" 2>&1; then
  tail -20 "$GATE"; rm -f "$GATE"
  echo "cost gate failed. Not deploying."
  exit 1
fi
rm -f "$GATE"
echo "  every flat meter acknowledged in meters.json"

echo
echo "== terraform apply   $(date -u +%H:%M:%SZ)"
cd "$TF"
rc=0
terraform apply -input=false -auto-approve || rc=$?
[ $rc -eq 0 ] || { echo "APPLY FAILED ($rc) -- resources may exist. Run cleanup.sh"; exit $rc; }

CLIENT_ID=$(terraform output -json github_variables | python -c "import json,sys;print(json.load(sys.stdin)['AZURE_CLIENT_ID'])")
TENANT_ID=$(az account show --query tenantId -o tsv | tr -d '\r')
SUB_ID=$(az account show --query id -o tsv | tr -d '\r')
APP_URL=$(terraform output -raw app_url)

echo
echo "== the federated credential subject, BUILT from GitHub's own IDs"
# Not inferred. GitHub defaults to IMMUTABLE subject claims, so the subject
# carries numeric owner and repo IDs rather than the documented
# repo:owner/name form. An earlier version of this block asked whether a
# CUSTOM claim was configured, found none, and announced that the documented
# form applied -- which is how week 15's first run died with AADSTS700213.
OWNER="${REPO%%/*}"; NAME="${REPO##*/}"
OWNER_ID=$(gh api "users/$OWNER" --jq .id 2>/dev/null | tr -d "\r")
REPO_ID=$(gh api "repos/$REPO" --jq .id 2>/dev/null | tr -d "\r")
if [ -z "$OWNER_ID" ] || [ -z "$REPO_ID" ]; then
  echo "  could not read the owner/repo IDs from GitHub. Not guessing a subject."
  exit 1
fi
SUBJECT="repo:$OWNER@$OWNER_ID/$NAME@$REPO_ID:ref:refs/heads/$BRANCH"
echo "  $SUBJECT"

echo
echo "== re-applying with that subject"
rc=0
terraform apply -input=false -auto-approve -var "federated_subject=$SUBJECT" || rc=$?
[ $rc -eq 0 ] || { echo "APPLY FAILED ($rc)"; exit $rc; }

echo
echo "== repository variables (three, and none of them is a secret)"
for kv in "AZURE_CLIENT_ID=$CLIENT_ID" "AZURE_TENANT_ID=$TENANT_ID" "AZURE_SUBSCRIPTION_ID=$SUB_ID"; do
  name="${kv%%=*}"; value="${kv#*=}"
  if gh variable set "$name" --repo "$REPO" --body "$value" >/dev/null 2>&1; then
    echo "  set $name"
  else
    echo "  COULD NOT SET $name -- set it by hand in the repo's Settings > Variables"
  fi
done
echo "  secrets in the repo (expected: none):"
gh secret list --repo "$REPO" 2>/dev/null | sed 's/^/    /' || echo "    (none)"

echo
echo "deployed $(date -u +%H:%M:%SZ)."
echo "  app URL (bootstrap image until the workflow runs): $APP_URL"
echo "  next: push a change under week-15-golden-path/app/, then validate.sh"
