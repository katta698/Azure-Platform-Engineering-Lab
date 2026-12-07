#!/usr/bin/env python3
"""Try to sign in with a password, and report that the server refuses.

    python scripts/password_login_refused.py <server>.database.windows.net

Entra-only authentication is a flag until something tries the other door.
Azure generates a `CloudSA...` administrator login on every logical server
whether or not one was asked for, so the flag and the login both exist and
only an attempt distinguishes them.

Prints one word: `refused`, `CONNECTED` (which would be the finding), or the
start of an error that means something else.
"""
import sys

import pyodbc

REFUSALS = ("Entra", "Azure Active Directory", "Login failed")


def main() -> int:
    host = sys.argv[1]
    try:
        pyodbc.connect(
            "Driver={ODBC Driver 17 for SQL Server};Server=tcp:%s,1433;"
            "Database=orders;UID=CloudSA;PWD=not-the-password;Encrypt=yes;"
            "Connection Timeout=8" % host, timeout=8)
    except Exception as exc:
        text = str(exc)
        print("refused" if any(r in text for r in REFUSALS)
              else "other: %s" % text[:60])
        return 0
    print("CONNECTED")
    return 1


if __name__ == "__main__":
    sys.exit(main())
