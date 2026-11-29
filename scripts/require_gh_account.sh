#!/usr/bin/env bash
# The gh CLI must be acting as katta698 before anything touches GitHub.
#
#   source scripts/require_gh_account.sh
#
# This machine has three accounts in gh's keyring and the active one is not
# always Jay's -- a push once went out as `preethi-somaraju`, and a repo
# variable set by the wrong account lands in the wrong place or fails with a
# permissions error that reads like a scope problem.
#
# Jay, 2026-11-28: "Yes switch to katta698 and always switch."
#
# Written as a guard rather than a note, because a note is the thing that
# gets skipped. It switches when it can and fails loudly when it cannot.
GH_WANT="${GH_WANT:-katta698}"

_gh_who() { gh api user --jq .login 2>/dev/null | tr -d '\r'; }

if [ "$(_gh_who)" != "$GH_WANT" ]; then
  gh auth switch --user "$GH_WANT" >/dev/null 2>&1 || true
fi

if [ "$(_gh_who)" != "$GH_WANT" ]; then
  echo "gh is acting as '$(_gh_who)', not '$GH_WANT', and could not switch." >&2
  echo "Run: gh auth switch --user $GH_WANT" >&2
  return 1 2>/dev/null || exit 1
fi
echo "  gh account: $GH_WANT"
