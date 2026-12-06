#!/usr/bin/env bash
# Deploy week 16: two logical servers, a Hyperscale database and a failover
# group across two regions.
#
#   bash scripts/deploy.sh
#
# Compute bills PER REPLICA at 0.803704/hour for the pair. Nothing here caps
# that but the clock, so this script says the running cost out loud and
# cleanup.sh is the other half of the week.
set -uo pipefail
export MSYS_NO_PATHCONV=1   # or Git Bash rewrites every Azure resource ID

cd "$(dirname "$0")/.."
WEEK="$(basename "$PWD")"
REPO="$(cd ../ && pwd)"

echo "== the price gate first"
python "$REPO/scripts/price_check.py" "$WEEK" >/dev/null || {
  echo "PRICE GATE FAILED -- a flat meter is unacknowledged. Nothing deployed."
  exit 1
}
echo "  every flat meter acknowledged in meters.json"

echo
echo "== who am I"
az account show --query "{sub:name, user:user.name}" -o tsv || exit 1

# Provider registration is per subscription and is a real precondition, not a
# formality. It is deliberately NOT in Terraform: it is subscription-wide
# shared state, and one week's destroy must not unregister what another needs.
echo
echo "== resource providers"
for ns in Microsoft.Sql; do
  state=$(az provider show --namespace "$ns" --query registrationState -o tsv | tr -d '\r')
  echo "  $ns: $state"
  [ "$state" = "Registered" ] || az provider register --namespace "$ns" --wait
done

# The Entra administrator for both servers, derived rather than committed.
# This tenant's signed-in identity is a guest Microsoft account, so its UPN
# carries the #EXT# form -- which SQL accepts and which must not land in git.
echo
echo "== the Entra administrator for both servers"
ADMIN_UPN=$(az ad signed-in-user show --query userPrincipalName -o tsv | tr -d '\r')
ADMIN_OID=$(az ad signed-in-user show --query id -o tsv | tr -d '\r')
if [ -z "$ADMIN_UPN" ] || [ -z "$ADMIN_OID" ]; then
  echo "  could not read the signed-in user from Entra. Not guessing an admin."
  exit 1
fi
echo "  ${ADMIN_UPN%%@*}@... (object ID read, not printed)"

# One address through the firewall: the machine running the write loop. Taken
# at deploy time because it changes, and never committed.
echo
echo "== the client address allowed through both firewalls"
CLIENT_IP=$(curl -fsS https://api.ipify.org 2>/dev/null | tr -d '\r\n')
if [[ ! "$CLIENT_IP" =~ ^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
  echo "  could not determine this machine's public address."
  echo "  Pass it yourself: terraform apply -var client_ip=<addr>"
  exit 1
fi
echo "  ${CLIENT_IP%.*}.x"

cd terraform
echo
echo "== terraform init"
terraform init -input=false -no-color >/dev/null || exit 1

echo
echo "== terraform apply"
echo "   the geo-secondary is SEEDED before replication starts, so the"
echo "   failover group can take several minutes to return."
rc=0
terraform apply -input=false -auto-approve -no-color \
  -var "client_ip=$CLIENT_IP" \
  -var "entra_admin_login=$ADMIN_UPN" \
  -var "entra_admin_object_id=$ADMIN_OID" || rc=$?
if [ $rc -ne 0 ]; then
  echo
  echo "APPLY FAILED ($rc) -- resources may exist AND MAY BE BILLING."
  echo "Run: bash scripts/cleanup.sh"
  exit $rc
fi

LISTENER=$(terraform output -raw listener_fqdn | tr -d '\r')
cd ..

echo
echo "== running now, at 0.803704 per hour"
echo "  listener : $LISTENER"
echo "  next     : bash scripts/validate.sh"
echo "             bash scripts/failover.sh      (measures the write window)"
echo "             bash scripts/cleanup.sh       (BOTH regions)"
