#!/usr/bin/env bash
# Build the app image IN AZURE and point the container app at it.
#
#   bash scripts/build_and_push.sh
#
# `az acr build` sends the folder to the registry and builds it there. No
# local Docker daemon, which means this reproduces on a machine that has
# never installed one -- and it is why the week does not depend on Docker
# Desktop being open.
#
# Measured 2026-12-12: Task vCPU Duration is 0.0001 per second, so a
# two-minute build is about a cent. There is no password anywhere in this
# script: az acr build authenticates with the signed-in Entra token, and the
# registry's admin account does not exist.
set -uo pipefail
export MSYS_NO_PATHCONV=1

# The Azure CLI streams the build log through colorama and encodes it with the
# console's codepage. On a cp1252 Windows console that raises
# UnicodeEncodeError partway through -- AFTER the build has already succeeded
# in Azure. Measured 2026-12-12: the task reported Succeeded and the image was
# in the registry while the command exited non-zero and printed a traceback.
export PYTHONIOENCODING=utf-8

cd "$(dirname "$0")/.."
cd terraform
REGISTRY=$(terraform output -raw registry | tr -d '\r')
APP=$(terraform output -raw app_url | tr -d '\r')
cd ..

RG="rg-config-wk17-dev-scus-001"
APP_NAME="ca-orders-wk17-dev-scus-001"
SHA=$(git rev-parse --short HEAD 2>/dev/null || echo dev)

echo "== build in Azure, not on this laptop"
az acr build \
  --registry "${REGISTRY%%.*}" \
  --image "orders:$SHA" \
  --build-arg "BUILD_SHA=$SHA" \
  --file app/Dockerfile \
  app/ || exit 1

echo
echo "== point the app at the new image"
az containerapp update -g "$RG" -n "$APP_NAME" \
  --image "$REGISTRY/orders:$SHA" -o none || exit 1

REV=$(az containerapp revision list -g "$RG" -n "$APP_NAME" \
      --query "[?properties.active].name | [0]" -o tsv | tr -d '\r')

echo
echo "  serving : $APP"
echo "  image   : $REGISTRY/orders:$SHA"
echo "  revision: $REV"
echo
echo "  That revision name is what figures 05 and 07 compare. If it changes"
echo "  when a SETTING changes, the week has proved nothing."
