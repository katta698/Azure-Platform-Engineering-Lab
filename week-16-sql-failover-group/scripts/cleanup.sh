#!/usr/bin/env bash
# Destroy week 16 and then ASK AZURE, in both regions, what is left.
#
#   bash scripts/cleanup.sh
#
# The second region is the point. A compute replica in northcentralus bills
# 0.365/hour on its own, and every teardown check in this lab so far has
# counted resources in the week's own region -- which would have reported a
# clean teardown over it.
set -uo pipefail
export MSYS_NO_PATHCONV=1

cd "$(dirname "$0")/.."
REPO="$(cd ../ && pwd)"
WEEK="$(basename "$PWD")"

# Teardown is the only irreversible step in a week. Every uncaptured figure
# becomes permanently uncapturable the moment the destroy applies.
echo "== figures first"
python "$REPO/scripts/check_figures_before_destroy.py" "$WEEK" || {
  echo
  echo "NOT DESTROYING. Capture the slots above first, or retire them in UNUSED.txt."
  exit 1
}

cd terraform
echo
echo "== terraform destroy"
rc=0
terraform destroy -input=false -auto-approve -no-color || rc=$?
[ $rc -eq 0 ] || echo "DESTROY EXITED $rc -- the counts below are what matters, not this code"
cd ..

echo
echo "== what Azure says is left, in BOTH regions"
left=0
for rg in rg-sql-wk16-dev-scus-001 rg-sql-wk16-dev-ncus-001; do
  if az group show -n "$rg" >/dev/null 2>&1; then
    n=$(az resource list -g "$rg" --query "length(@)" -o tsv | tr -d '\r')
    echo "  $rg still exists, holding ${n:-?} resource(s)"
    left=$((left+1))
  else
    echo "  $rg: gone"
  fi
done

# Belt and braces: a logical server could have been created outside the week's
# resource groups by a hand-run command, and it would still bill.
servers=$(az sql server list --query "length([?contains(name,'wk16')])" -o tsv | tr -d '\r')
echo "  SQL servers named wk16 anywhere in the subscription: ${servers:-0}"
[ "${servers:-0}" = "0" ] || left=$((left+1))

echo
if [ "$left" -eq 0 ]; then
  echo "clean -- nothing from week 16 is billing in either region."
else
  echo "NOT CLEAN. Something above is still running and still charging."
  exit 1
fi
