#!/usr/bin/env bash
# fcr update and the hook's background auto-update: no network, a file:// remote.
# shellcheck source=tests/lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

remote="$TEST_TMP/remote"
inst="$TEST_TMP/inst"
state="$XDG_STATE_HOME/firstmate-claude-resume"
mkdir -p "$remote/bin" "$inst"
export FCR_UPDATE_URL="file://$remote"
fcr_inst() { cp "$ROOT/bin/fcr" "$ROOT/bin/fcr-session-hook" "$inst/"; chmod 755 "$inst"/fcr*; }
publish() {  # <marker>: the remote's files, ours plus a marker line
  { cat "$ROOT/bin/fcr"; printf '# remote %s\n' "$1"; } >"$remote/bin/fcr"
  { cat "$ROOT/bin/fcr-session-hook"; printf '# remote %s\n' "$1"; } >"$remote/bin/fcr-session-hook"
}
installed() { cat "$inst/fcr" "$inst/fcr-session-hook" | md5sum; }
fcr_inst

# --- newer remote installs, atomically -------------------------------------------
publish v2
inode=$(stat -c %i "$inst/fcr")
out=$("$inst/fcr" update 2>&1)
assert_eq "update exits 0" 0 "$?"
assert_contains "update says what it did" "updated fcr fcr-session-hook" "$out"
assert_eq "both files now match the remote" "$(cat "$remote/bin/fcr" "$remote/bin/fcr-session-hook" | md5sum)" "$(installed)"
check "replaced by rename (new inode)" test "$inode" != "$(stat -c %i "$inst/fcr")"
check "still executable" test -x "$inst/fcr" -a -x "$inst/fcr-session-hook"
check "no temp files left" bash -c "! ls -A '$inst' | grep -q '^\\.fcr-update'"
check "outcome logged" grep -q 'updated fcr fcr-session-hook' "$state/update.log"

# --- same version is a no-op ----------------------------------------------------------
inode=$(stat -c %i "$inst/fcr")
out=$("$inst/fcr" update 2>&1)
assert_contains "same version: up to date" "already up to date" "$out"
assert_eq "same version: file not rewritten" "$inode" "$(stat -c %i "$inst/fcr")"

# --- failure leaves the copy intact ---------------------------------------------------------
before=$(installed)
publish v3
rm "$remote/bin/fcr-session-hook"
out=$("$inst/fcr" update 2>&1)
assert_eq "missing remote file: update fails" 1 "$?"
assert_eq "missing remote file: nothing replaced, not even the file that did download" "$before" "$(installed)"
assert_contains "failure is logged" "failed" "$(cat "$state/update.log")"
publish v3
printf '#!/usr/bin/env bash\nif then\n' >"$remote/bin/fcr"
"$inst/fcr" update >/dev/null 2>&1
assert_eq "syntax error download: update fails" 1 "$?"
assert_eq "syntax error download: copy intact" "$before" "$(installed)"
: >"$remote/bin/fcr"
"$inst/fcr" update >/dev/null 2>&1
assert_eq "empty download: copy intact" "$before" "$(installed)"
FCR_UPDATE_URL="file://$TEST_TMP/gone" "$inst/fcr" update >/dev/null 2>&1
assert_eq "unreachable remote: copy intact" "$before" "$(installed)"
check "failures leave no temp files" bash -c "! ls -A '$inst' | grep -q '^\\.fcr-update'"

# --- a checkout is never replaced ------------------------------------------------------------
publish v4
out=$("$ROOT/bin/fcr" update 2>&1)
assert_eq "checkout: update refuses" 1 "$?"
assert_contains "checkout: says why" "checkout" "$out"

# --- rate limit and opt-out (automatic only) -----------------------------------------------------
publish v5
rm -rf "$state/update-last-check"
"$inst/fcr" update --auto >/dev/null
assert_eq "auto update installs a newer remote" "$(cat "$remote/bin/fcr" "$remote/bin/fcr-session-hook" | md5sum)" "$(installed)"
check "auto records the check time" test -s "$state/update-last-check"
publish v6
"$inst/fcr" update --auto >/dev/null
assert_eq "second auto check within the interval is skipped" "no" "$(cmp -s "$remote/bin/fcr" "$inst/fcr" && echo yes || echo no)"
printf '%s\n' "$(( $(date +%s) - 22000 ))" >"$state/update-last-check"
"$inst/fcr" update --auto >/dev/null
assert_eq "auto check runs again once the interval has passed" "yes" "$(cmp -s "$remote/bin/fcr" "$inst/fcr" && echo yes || echo no)"
publish v7
printf '%s\n' "$(( $(date +%s) - 22000 ))" >"$state/update-last-check"
mkdir -p "$XDG_CONFIG_HOME/fcr"
: >"$XDG_CONFIG_HOME/fcr/no-auto-update"
"$inst/fcr" update --auto >/dev/null
assert_eq "opt-out: auto does nothing" "no" "$(cmp -s "$remote/bin/fcr" "$inst/fcr" && echo yes || echo no)"
"$inst/fcr" update >/dev/null 2>&1
assert_eq "opt-out: manual fcr update still works" "yes" "$(cmp -s "$remote/bin/fcr" "$inst/fcr" && echo yes || echo no)"
rm -f "$XDG_CONFIG_HOME/fcr/no-auto-update"
printf '%s\n' "$(( $(date +%s) - 22000 ))" >"$state/update-last-check"
publish v8
FCR_UPDATE_URL="file://$TEST_TMP/gone" "$inst/fcr" update --auto >/dev/null 2>&1
assert_eq "failed auto check still counts for the rate limit" 0 "$(( $(date +%s) - $(cat "$state/update-last-check") > 60 ))"

# --- the hook returns promptly and starts the update in the background ------------------------------
rm -f "$XDG_CONFIG_HOME/fcr/no-auto-update" "$state/update-last-check"
publish v9
home="$TEST_TMP/fm"
make_home "$home"
start=$(date +%s%N)
printf '{"session_id":"abc","cwd":"%s","source":"startup"}' "$home" | "$inst/fcr-session-hook"
rc=$?
ms=$(( ($(date +%s%N) - start) / 1000000 ))
assert_eq "hook exits 0" 0 "$rc"
check "hook returned promptly (${ms}ms)" test "$ms" -lt 2000
for _ in $(seq 50); do cmp -s "$remote/bin/fcr" "$inst/fcr" && break; sleep 0.1; done
assert_eq "the hook's background update installed the new version" "yes" "$(cmp -s "$remote/bin/fcr" "$inst/fcr" && echo yes || echo no)"

# A hook whose fcr hangs still returns at once.
mkdir -p "$TEST_TMP/hang"
printf '#!/usr/bin/env bash\nsleep 30\n' >"$TEST_TMP/hang/fcr"
chmod 755 "$TEST_TMP/hang/fcr"
cp "$inst/fcr-session-hook" "$TEST_TMP/hang/"
start=$(date +%s%N)
printf '{"session_id":"abc","cwd":"%s","source":"startup"}' "$home" | "$TEST_TMP/hang/fcr-session-hook" >/dev/null 2>&1
ms=$(( ($(date +%s%N) - start) / 1000000 ))
check "hook does not wait for a hanging update (${ms}ms)" test "$ms" -lt 2000

finish
