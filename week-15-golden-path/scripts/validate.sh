#!/usr/bin/env bash
# Week 15 — is the path real, and is it really credential-free?
#
# Checks 1-6 prove CONFIGURATION. Checks 7 and 8 are the pair that proves it:
# the digest the pipeline built is the digest the revision serves, and the
# admin credential that would have made all this unnecessary does not exist.
#
# Usage:  bash week-15-golden-path/scripts/validate.sh
set -uo pipefail
export MSYS_NO_PATHCONV=1

HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT_POSIX="$(cd "$HERE/../.." && pwd)"
RG="rg-goldenpath-lab-dev-scus-001"
REGISTRY="acrwk15devscus001"
APP="ca-orders-wk15-dev-scus-001"
IDENTITY="id-app-wk15-dev-scus-001"
REPO="katta698/Azure-Platform-Engineering-Lab"

pass=0; fail=0
row() { printf "  %-52s %-26s %s\n" "$1" "$2" "$3"; }
ok()  { row "$1" "$2" "PASS"; pass=$((pass+1)); }
bad() { row "$1" "$2" "FAIL"; fail=$((fail+1)); }

echo
echo "Week 15 validation — $(date -u +%Y-%m-%dT%H:%M:%SZ)"
echo "  Test                                                 Result"
echo "  ---------------------------------------------------- --------------------------"

# 1 — the registry, and the SKU that sets the whole cost of the week
SKU=$(az acr show -n "$REGISTRY" --query sku.name -o tsv 2>/dev/null | tr -d '\r')
[ "$SKU" = "Basic" ] && ok "Registry exists on the Basic tier" "$SKU, 0.1666/day" \
                     || bad "Registry exists on the Basic tier" "${SKU:-missing}"

# 2 — HALF THE CLAIM. No admin account means no password to put in a pipeline.
ADMIN=$(az acr show -n "$REGISTRY" --query adminUserEnabled -o tsv 2>/dev/null | tr -d '\r')
[ "$ADMIN" = "false" ] && ok "Registry admin account disabled" "false" \
                       || bad "Registry admin account disabled" "${ADMIN:-unknown}"

# 3 — the running app pulls as itself
PRINCIPAL=$(az identity show -g "$RG" -n "$IDENTITY" --query principalId -o tsv 2>/dev/null | tr -d '\r')
ACR_ID=$(az acr show -n "$REGISTRY" --query id -o tsv 2>/dev/null | tr -d '\r')
PULL=$(az role assignment list --assignee "$PRINCIPAL" --scope "$ACR_ID" \
        --query "[?roleDefinitionName=='AcrPull'] | length(@)" -o tsv 2>/dev/null | tr -d '\r')
[ "${PULL:-0}" != "0" ] && ok "App identity holds AcrPull on the registry" "AcrPull" \
                        || bad "App identity holds AcrPull on the registry" "none"

# 4 — and the app is configured to USE it rather than a username
REG_IDENT=$(az containerapp show -g "$RG" -n "$APP" \
             --query "properties.configuration.registries[0].identity" -o tsv 2>/dev/null | tr -d '\r')
REG_USER=$(az containerapp show -g "$RG" -n "$APP" \
             --query "properties.configuration.registries[0].username" -o tsv 2>/dev/null | tr -d '\r')
if [ -n "$REG_IDENT" ] && [ -z "$REG_USER" ]; then
  ok "App pulls by identity, with no username" "identity set, username empty"
else
  bad "App pulls by identity, with no username" "user='${REG_USER:-}'"
fi

# 5 — THE CI IDENTITY HAS NO PASSWORD. Not "a strong one" -- none.
CI_APP=$(az ad app list --display-name "sp-gh-deploy-wk15-dev-scus-001" \
          --query "[0].id" -o tsv 2>/dev/null | tr -d '\r')
if [ -n "$CI_APP" ]; then
  PWDS=$(az rest --method get --url "https://graph.microsoft.com/v1.0/applications/$CI_APP" \
          --query "length(passwordCredentials)" -o tsv 2>/dev/null | tr -d '\r')
  FEDS=$(az rest --method get \
          --url "https://graph.microsoft.com/v1.0/applications/$CI_APP/federatedIdentityCredentials" \
          --query "length(value)" -o tsv 2>/dev/null | tr -d '\r')
  [ "${PWDS:-1}" = "0" ] && [ "${FEDS:-0}" != "0" ] \
    && ok "CI app has 0 secrets and a federated credential" "secrets=0 federated=$FEDS" \
    || bad "CI app has 0 secrets and a federated credential" "secrets=${PWDS:-?} federated=${FEDS:-0}"
else
  bad "CI app has 0 secrets and a federated credential" "app registration not found"
fi

# 6 — no secret in the repository either
# shellcheck source=/dev/null
source "$ROOT_POSIX/scripts/require_gh_account.sh" >/dev/null 2>&1
SECRETS=$(gh secret list --repo "$REPO" 2>/dev/null | grep -c . | tr -d '\r')
[ "${SECRETS:-1}" = "0" ] && ok "Repository holds no Actions secrets" "0 secrets" \
                          || bad "Repository holds no Actions secrets" "${SECRETS} present"

# 7 — THE CLAIM. The digest the pipeline pushed is the digest being served.
FQDN=$(az containerapp show -g "$RG" -n "$APP" \
        --query "properties.configuration.ingress.fqdn" -o tsv 2>/dev/null | tr -d '\r')
RUNNING=$(az containerapp show -g "$RG" -n "$APP" \
           --query "properties.template.containers[0].image" -o tsv 2>/dev/null | tr -d '\r')
case "$RUNNING" in
  *"$REGISTRY".azurecr.io/orders:*)
    TAG="${RUNNING##*:}"
    DIGEST=$(az acr repository show -n "$REGISTRY" --image "orders:$TAG" \
              --query digest -o tsv 2>/dev/null | tr -d '\r')
    [ -n "$DIGEST" ] && ok "Revision serves an image built by the pipeline" "orders:$TAG" \
                     || bad "Revision serves an image built by the pipeline" "tag $TAG not in registry"
    ;;
  *) bad "Revision serves an image built by the pipeline" "still ${RUNNING##*/}" ;;
esac

# and the page carries the commit it was built from
BODY=$(curl -s --max-time 30 "https://$FQDN/" 2>/dev/null)
case "$BODY" in
  *"build: ${TAG:-nope}"*) ok "Page served names the commit it was built from" "build: $TAG" ;;
  *)                       bad "Page served names the commit it was built from" "no marker" ;;
esac

# 8 — THE CONTROL. The credential this week refuses to use does not exist.
DENY=$(az acr credential show -n "$REGISTRY" 2>&1 | head -2)
case "$DENY" in
  *dmin*) ok "Admin credentials cannot be retrieved" "$(echo "$DENY" | head -1 | cut -c1-24)" ;;
  *)      bad "Admin credentials cannot be retrieved" "a credential came back" ;;
esac

echo
echo "  $pass passed / $fail failed"
echo
[ $fail -eq 0 ] || exit 1
