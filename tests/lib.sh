#!/bin/bash
# Tiny assertion helpers shared by the MCSOC tests
PASS=0; FAIL=0
ok   () { PASS=$((PASS+1)); echo "  ok    $*"; }
fail () { FAIL=$((FAIL+1)); echo "  FAIL  $*"; }
check () { local desc="$1"; shift; if "$@" >/dev/null 2>&1; then ok "$desc"; else fail "$desc"; fi; }
check_not () { local desc="$1"; shift; if "$@" >/dev/null 2>&1; then fail "$desc"; else ok "$desc"; fi; }
section () { echo; echo "== $*"; }
summary () { echo; echo "=================  passed: $PASS   failed: $FAIL  ================="; [ "$FAIL" -eq 0 ]; }
