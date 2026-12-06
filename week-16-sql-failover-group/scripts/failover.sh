#!/usr/bin/env bash
# Fail the group over to the other region while a client is writing to the
# listener, and report what the client saw.
#
#   bash scripts/failover.sh [seconds]
#
# The write loop starts FIRST and runs across the failover, because the number
# worth publishing is what an application experienced -- not the state Azure
# reports afterwards.
#
# Never edit this file while it is running. Bash reads a script from a byte
# offset and resumes inside whatever text is there now; week 09 and week 14
# both lost a run to exactly that.
set -uo pipefail
export MSYS_NO_PATHCONV=1

cd "$(dirname "$0")/.."

RG_P="rg-sql-wk16-dev-scus-001"
SRV_P="sql-wk16-dev-scus-001"
SRV_S="sql-wk16-dev-ncus-001"
FOG="fog-orders-wk16-dev-scus-001"
SECONDS_TO_RUN="${1:-180}"

ROLE_BEFORE=$(az sql failover-group show -g "$RG_P" -s "$SRV_P" -n "$FOG" \
              --query replicationRole -o tsv | tr -d '\r')
echo "before: $SRV_P is $ROLE_BEFORE"
if [ "$ROLE_BEFORE" != "Primary" ]; then
  echo "the group is not primary in southcentralus; fail it back first."
  exit 1
fi

STAMP=$(date -u +%Y%m%dT%H%M%SZ)
LOG="logs/failover-$STAMP.log"
mkdir -p logs

echo
echo "== starting the write loop against the LISTENER (log: $LOG)"
python scripts/write_loop.py "$FOG.database.windows.net" \
  --seconds "$SECONDS_TO_RUN" > "$LOG" 2>&1 &
LOOP=$!

# Let it establish and commit rows on the current primary before anything moves.
sleep 30
if ! kill -0 "$LOOP" 2>/dev/null; then
  echo "the write loop exited early:"; cat "$LOG"; exit 1
fi

echo
echo "== planned failover to $SRV_S"
echo "   'set-primary' without --allow-data-loss is the no-data-loss failover:"
echo "   it synchronises first, so it can only run while the primary is reachable."
T0=$(date -u +%s)
az sql failover-group set-primary -g "$RG_P" -s "$SRV_S" -n "$FOG" --no-wait
echo "   requested at $(date -u +%H:%M:%SZ), not waiting -- the client is the clock"

wait "$LOOP"
T1=$(date -u +%s)

echo
echo "== what the client saw"
cat "$LOG"

echo
echo "== what Azure says now"
for pair in "$SRV_P:$RG_P" "$SRV_S:rg-sql-wk16-dev-ncus-001"; do
  srv="${pair%%:*}"; rg="${pair##*:}"
  role=$(az sql failover-group show -g "$rg" -s "$srv" -n "$FOG" \
         --query replicationRole -o tsv 2>/dev/null | tr -d '\r')
  echo "  $srv: ${role:-unknown}"
done

echo
echo "== the listener, unchanged"
nslookup "$FOG.database.windows.net" 2>/dev/null | grep -iE "canonical name|Name:" | tr -d '\r'
echo
echo "failover requested to loop end: $((T1-T0))s of wall clock"
echo "Capture figure 06 from $LOG, and figure 07 from the portal blade."
