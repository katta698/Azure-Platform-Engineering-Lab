#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""Write to the failover group's LISTENER in a loop, and report the gap.

    python scripts/write_loop.py <listener-fqdn> --seconds 240

Connects with an Entra access token -- the servers are Entra-only, so there is
no password to supply and none exists. Every row carries the server that
accepted it (@@SERVERNAME), so the moment of the handover is visible in the
data rather than inferred from the clock.

What it reports, and why each number is separate:

  attempted / committed   what the application asked for and what stuck
  failure window          first failed write to first success after it. Part
                          of this is the listener's DNS TTL (30s), not the
                          database being unavailable
  rows lost               committed by the old primary, absent on the new one.
                          A planned failover should lose none; a forced one may

The connection is re-established on every failure rather than reused: a
pooled connection holds the old primary's address, so a loop that keeps its
handle measures its own cache instead of the failover.
"""
from __future__ import annotations

import argparse
import json
import struct
import subprocess
import sys
import time

import pyodbc

sys.stdout.reconfigure(encoding="utf-8", errors="replace")

DRIVER = "ODBC Driver 17 for SQL Server"
SQL_COPT_SS_ACCESS_TOKEN = 1256  # not exposed by pyodbc; from msodbcsql.h


def token() -> bytes:
    """An Entra access token for the SQL resource, packed as ODBC wants it.

    `az account get-access-token` is used rather than a library so the script
    needs nothing beyond the CLI the rest of the lab already requires. The
    token is never printed.
    """
    raw = subprocess.run(
        ["az", "account", "get-access-token", "--resource",
         "https://database.windows.net/", "-o", "json"],
        capture_output=True, text=True, shell=True, check=True,
    ).stdout
    access = json.loads(raw)["accessToken"].encode("utf-16-le")
    return struct.pack("<i", len(access)) + access


def connect(host: str, database: str, tok: bytes, timeout: int = 8):
    return pyodbc.connect(
        f"Driver={{{DRIVER}}};Server=tcp:{host},1433;Database={database};"
        f"Encrypt=yes;TrustServerCertificate=no;Connection Timeout={timeout}",
        attrs_before={SQL_COPT_SS_ACCESS_TOKEN: tok},
        timeout=timeout,
    )


def ensure_table(host: str, database: str, tok: bytes) -> None:
    # The key carries the RUN. The first version keyed on n alone and started
    # at 1 every time, so the second run collided with the first run's rows and
    # reported 611 failed writes with error 3621 -- which reads exactly like an
    # outage and was a duplicate key.
    with connect(host, database, tok) as cn:
        cn.autocommit = True
        # A table left over from an older shape of this script has no run_id
        # and would reject every insert. Drop it rather than leaving a
        # confusing failure for the next person.
        cn.cursor().execute(
            "IF OBJECT_ID('dbo.writes') IS NOT NULL AND NOT EXISTS ("
            "  SELECT 1 FROM sys.columns"
            "  WHERE object_id = OBJECT_ID('dbo.writes') AND name = 'run_id') "
            "DROP TABLE dbo.writes"
        )
        cn.cursor().execute(
            "IF OBJECT_ID('dbo.writes') IS NULL "
            "CREATE TABLE dbo.writes ("
            "  run_id NVARCHAR(40) NOT NULL,"
            "  n INT NOT NULL,"
            "  accepted_by SYSNAME NOT NULL DEFAULT @@SERVERNAME,"
            "  at DATETIME2 NOT NULL DEFAULT SYSUTCDATETIME(),"
            "  CONSTRAINT pk_writes PRIMARY KEY (run_id, n))"
        )


def run(host: str, database: str, seconds: int, run_id: str) -> dict:
    tok = token()
    ensure_table(host, database, tok)

    attempted = committed = 0
    first_failure = last_failure = None
    first_success_after_failure = None
    servers: dict[str, int] = {}
    committed_ns: list[int] = []
    errors: dict[str, int] = {}

    cn = None
    deadline = time.time() + seconds
    n = 0
    while time.time() < deadline:
        n += 1
        attempted += 1
        try:
            if cn is None:
                cn = connect(host, database, tok)
                cn.autocommit = True
            cur = cn.cursor()
            cur.execute("INSERT INTO dbo.writes (run_id, n) VALUES (?, ?)", run_id, n)
            cur.execute("SELECT @@SERVERNAME")
            server = cur.fetchone()[0]
            committed += 1
            committed_ns.append(n)
            servers[server] = servers.get(server, 0) + 1
            if first_failure is not None and first_success_after_failure is None:
                first_success_after_failure = time.time()
                print(f"  recovered on {server} after "
                      f"{first_success_after_failure - first_failure:.1f}s")
        except Exception as e:
            # A failed write closes the handle. Keeping it would measure the
            # client's cached address rather than the group's state.
            try:
                if cn is not None:
                    cn.close()
            except Exception:
                pass
            cn = None
            now = time.time()
            if first_failure is None:
                first_failure = now
                print(f"  writes started failing at {time.strftime('%H:%M:%S')}")
            last_failure = now
            key = str(e).split("]")[-1].strip()[:70]
            errors[key] = errors.get(key, 0) + 1
        time.sleep(0.25)

    # Reconcile against whichever server is primary NOW.
    present = []
    try:
        with connect(host, database, token()) as cn2:
            rows = cn2.cursor().execute(
                "SELECT n FROM dbo.writes WHERE run_id = ? ORDER BY n",
                run_id).fetchall()
            present = [r[0] for r in rows]
    except Exception as e:
        print(f"  could not reconcile: {e}")

    lost = sorted(set(committed_ns) - set(present))
    return {
        "attempted": attempted,
        "committed": committed,
        "failed": attempted - committed,
        "accepted_by": servers,
        "failure_window_seconds": (
            round(first_success_after_failure - first_failure, 2)
            if first_failure and first_success_after_failure else None
        ),
        "still_failing_at_end": bool(first_failure and not first_success_after_failure),
        "committed_rows_missing_after": len(lost),
        "errors": errors,
    }


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("host", help="the failover group listener, not a server")
    ap.add_argument("--database", default="orders")
    ap.add_argument("--seconds", type=int, default=240)
    ap.add_argument("--run-id", default=time.strftime("%Y%m%dT%H%M%SZ", time.gmtime()))
    args = ap.parse_args()

    if ".database.windows.net" not in args.host:
        print("that is not a SQL endpoint")
        return 2
    print(f"writing to {args.host} for {args.seconds}s as run {args.run_id}")
    result = run(args.host, args.database, args.seconds, args.run_id)
    print()
    print(json.dumps(result, indent=2))
    return 0


if __name__ == "__main__":
    sys.exit(main())
