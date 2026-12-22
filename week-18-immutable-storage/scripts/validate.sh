#!/usr/bin/env bash
# Prove the claim, including the control.
#
#   bash scripts/validate.sh
#
# Run it AFTER locking the policy on the 'locked' container in the portal.
# Every test here is written so that the PASS is the refusal -- a test that
# passes because a command errored has to say which error it expected, or it
# is just celebrating a typo.
set -uo pipefail
export MSYS_NO_PATHCONV=1

cd "$(dirname "$0")/.."
cd terraform
SA=$(terraform output -raw storage_account | tr -d '\r')
RG=$(terraform output -raw resource_group | tr -d '\r')
DAYS=$(terraform output -raw retention_days | tr -d '\r')
cd ..

pass=0; fail=0
ok()   { echo "  PASS  $1"; pass=$((pass+1)); }
bad()  { echo "  FAIL  $1"; fail=$((fail+1)); }

echo "== 1. the locked policy is actually locked"
state=$(az storage container immutability-policy show \
  --account-name "$SA" --container-name locked \
  --query state -o tsv 2>/dev/null | tr -d '\r')
[ "$state" = "Locked" ] && ok "policy state is Locked" \
                        || bad "policy state is '$state', expected Locked -- lock it in the portal first"

echo
echo "== 2. the unlocked policy is still unlocked (the control's precondition)"
ustate=$(az storage container immutability-policy show \
  --account-name "$SA" --container-name unlocked \
  --query state -o tsv 2>/dev/null | tr -d '\r')
[ "$ustate" = "Unlocked" ] && ok "control container is Unlocked" \
                           || bad "control container is '$ustate', expected Unlocked"

echo
echo "== 3. deleting the protected blob is REFUSED"
out=$(az storage blob delete --account-name "$SA" --auth-mode login \
  --container-name locked --name evidence.txt 2>&1)
if printf '%s' "$out" | grep -qi "immutab\|ImmutabilityPolicy\|cannot be deleted"; then
  ok "refused, and the error names immutability"
elif [ -z "$out" ]; then
  bad "THE DELETE SUCCEEDED -- the whole claim is wrong"
else
  bad "refused, but not for the expected reason: $(printf '%s' "$out" | head -1)"
fi

echo
echo "== 4. shortening the retention is REFUSED"
out=$(az storage container immutability-policy create \
  --account-name "$SA" --container-name locked \
  --resource-group "$RG" --period 0 2>&1)
if printf '%s' "$out" | grep -qi "locked\|immutab\|cannot\|invalid"; then
  ok "refused -- a locked policy extends, it never shrinks"
else
  bad "the retention was reduced, which should be impossible: $(printf '%s' "$out" | head -1)"
fi

echo
echo "== 5. THE CONTROL: the same delete, unlocked container, SUCCEEDS"
out=$(az storage blob delete --account-name "$SA" --auth-mode login \
  --container-name unlocked --name evidence.txt 2>&1)
if [ -z "$out" ]; then
  ok "deleted -- so the refusals above came from locking, not from storage"
else
  bad "the control failed, so tests 3 and 4 prove nothing: $(printf '%s' "$out" | head -1)"
fi

echo
echo "== 6. a legal hold refuses a delete with no expiry anywhere"
az storage container legal-hold set --account-name "$SA" \
  --container-name hold --tags week18 --resource-group "$RG" >/dev/null 2>&1
tags=$(az storage container legal-hold show --account-name "$SA" \
  --container-name hold --resource-group "$RG" --query "tags[].tag" -o tsv 2>/dev/null | tr -d '\r')
out=$(az storage blob delete --account-name "$SA" --auth-mode login \
  --container-name hold --name evidence.txt 2>&1)
if [ -n "$tags" ] && [ -n "$out" ]; then
  ok "hold '$tags' is set and the delete is refused"
else
  bad "hold='$tags' delete-output='$(printf '%s' "$out" | head -1)'"
fi

echo
echo "== 7. Terraform cannot set a legal hold at all"
if grep -rq "legal_hold" terraform/*.tf 2>/dev/null; then
  bad "terraform claims to set a legal hold -- there is no such resource"
else
  ok "the hold is set from the CLI, which is the only way there is"
fi

echo
echo "  $pass passed / $fail failed"
echo "  retention is $DAYS day(s); the locked container cannot be removed until it expires."
[ $fail -eq 0 ]
