#!/usr/bin/env bash
# restore_assets_test.sh — stubbed failure-injection test for restore_assets.sh.
# No network, no real credentials: `uv`/`dvc` on PATH are replaced by a stub
# that simulates `dvc config --local` mutating .dvc/config.local and a pull
# that fails (or succeeds) on demand. The secret value is fake. Case (f)
# simulates the interactive-OAuth hang shape (checkout blocking on stdin);
# cases (g)/(h) cover cache mode with an ambient OAuth config present.
# SC2317 disabled file-wide: predicate functions below are only invoked
# indirectly via check()'s "$@" call, which shellcheck cannot trace.
# shellcheck disable=SC2317
set -uo pipefail

SRC_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
RESTORE="$SRC_DIR/restore_assets.sh"
FAKE_SECRET='{"type":"service_account","client_email":"fake@stub.invalid"}'

TMPROOT="$(mktemp -d)"
trap 'rm -rf "$TMPROOT"' EXIT

FAILURES=0
SB=""
RUN_RC=0
ELAPSED=0

pass() { printf 'PASS %s\n' "$1"; }

# check <name> <detail-on-failure> <predicate...>
check() {
    local name="$1" detail="$2"
    shift 2
    if "$@"; then
        pass "$name"
    else
        printf 'FAIL %s: %s\n' "$name" "$detail"
        FAILURES=$((FAILURES + 1))
    fi
}

write_stub() {
    cat > "$1" <<'STUB'
#!/usr/bin/env bash
# Stub uv/dvc: dispatch on the subcommand after the `dvc` token
# (or $1 for direct dvc calls). Logs each subcommand to $STUB_LOG.
args=("$@")
cmd=""
for i in "${!args[@]}"; do
    if [ "${args[$i]}" = dvc ] && [ $((i + 1)) -lt "${#args[@]}" ]; then
        if [ "${args[$((i + 1))]}" = data ] && [ "${args[$((i + 2))]:-}" = status ]; then
            cmd="data status"
        else
            cmd="${args[$((i + 1))]}"
        fi
        break
    fi
done
if [ -z "$cmd" ] && [ "${args[0]:-}" = data ] && [ "${args[1]:-}" = status ]; then
    cmd="data status"
fi
[ -n "$cmd" ] || cmd="${args[0]:-}"
printf '%s\n' "$cmd" >> "${STUB_LOG:-/dev/null}"
case "$cmd" in
    config)
        # Simulate `dvc config --local ...` mutating .dvc/config.local.
        mkdir -p .dvc
        printf '    stub_mutated = true\n' >> .dvc/config.local
        ;;
    pull)
        exit "${STUB_PULL_RC:-0}"
        ;;
    checkout)
        if [ -n "${STUB_BLOCK_ON_READ:-}" ]; then
            # Simulate an interactive prompt: block until stdin delivers
            # data or EOF, then fail like a refused prompt.
            IFS= read -r _line || exit 3
            exit 3
        fi
        exit "${STUB_CHECKOUT_RC:-0}"
        ;;
    'data status')
        status_out="${STUB_DATA_STATUS:-}"
        [ -n "$status_out" ] || status_out='{}'
        printf '%s\n' "$status_out"
        ;;
    status)
        status_out="${STUB_STATUS:-}"
        [ -n "$status_out" ] || status_out='{}'
        printf '%s\n' "$status_out"
        ;;
esac
exit 0
STUB
    chmod +x "$1"
}

setup_sandbox() {
    SB="$TMPROOT/$1"
    mkdir -p "$SB/tool" "$SB/.dvc" "$SB/stubbin" "$SB/tmp"
    cp "$RESTORE" "$SB/tool/restore_assets.sh"
    chmod +x "$SB/tool/restore_assets.sh"
    : > "$SB/requirements-dvc.txt"
    write_stub "$SB/stubbin/uv"
    write_stub "$SB/stubbin/dvc"
}

# run_viewer — env knobs: STUB_PULL_RC (default 0), USE_SECRET (1/0).
run_viewer() {
    local envs=(
        "PATH=$SB/stubbin:$PATH"
        "TMPDIR=$SB/tmp"
        "STUB_LOG=$SB/stub.log"
        "STUB_PULL_RC=${STUB_PULL_RC:-0}"
    )
    if [ "${USE_SECRET:-1}" = 1 ]; then
        envs+=("GDRIVE_CREDENTIALS_DATA=$FAKE_SECRET")
    fi
    (cd "$SB" && env "${envs[@]}" bash tool/restore_assets.sh viewer) \
        >"$SB/stdout" 2>"$SB/stderr"
    RUN_RC=$?
}

# Predicates (return 0 when the assertion holds).
rc_nonzero() { [ "$RUN_RC" -ne 0 ]; }
rc_zero() { [ "$RUN_RC" -eq 0 ]; }
config_absent() { [ ! -e "$SB/.dvc/config.local" ]; }
config_restored() { cmp -s "$SB/expected-config.local" "$SB/.dvc/config.local"; }
tmp_is_empty() { [ -z "$(find "$SB/tmp" -mindepth 1 -print -quit)" ]; }
stub_saw() { [ -f "$SB/stub.log" ] && grep -qx "$1" "$SB/stub.log"; }
config_before_pull() {
    stub_saw config && stub_saw pull &&
        [ "$(head -n 1 "$SB/stub.log")" = config ]
}
stderr_names_secret() { grep -q 'GDRIVE_CREDENTIALS_DATA' "$SB/stderr"; }
stderr_names_dirty() { grep -q 'not clean' "$SB/stderr"; }
stub_never_invoked() { [ ! -s "$SB/stub.log" ]; }
stub_no_checkout_pull() {
    ! grep -Eq '^(checkout|pull)$' "$SB/stub.log" 2>/dev/null
}
stderr_names_cache_gap() { grep -q 'missing from the local cache' "$SB/stderr"; }
# Nonzero, not the `timeout` kill code (124 = hang), and quick.
fast_failure() {
    [ "$RUN_RC" -ne 0 ] && [ "$RUN_RC" -ne 124 ] && [ "$ELAPSED" -lt 10 ]
}

stub_log_text() { cat "$SB/stub.log" 2>/dev/null; }
tmp_leftovers() { find "$SB/tmp" -mindepth 1; }

# (a) Pull failure AFTER config mutation, no pre-existing config.local:
# nonzero exit, config.local removed, temp state cleaned.
setup_sandbox case-a
STUB_PULL_RC=1 USE_SECRET=1 run_viewer
check "a: nonzero exit on pull failure" "rc=$RUN_RC" rc_nonzero
check "a: config mutated before pull" "stub.log: $(stub_log_text)" config_before_pull
check "a: config.local removed" "config.local still exists" config_absent
check "a: temp state cleaned" "leftovers: $(tmp_leftovers)" tmp_is_empty

# (b) Same failure with a pre-existing cache-dir-only config.local:
# original restored byte-for-byte (including cache.dir).
setup_sandbox case-b
printf '[cache]\n    dir = /tmp/fake-shared-cache\n' > "$SB/.dvc/config.local"
cp "$SB/.dvc/config.local" "$SB/expected-config.local"
STUB_PULL_RC=1 USE_SECRET=1 run_viewer
check "b: nonzero exit on pull failure" "rc=$RUN_RC" rc_nonzero
check "b: config mutated before pull" "stub.log: $(stub_log_text)" config_before_pull
check "b: config.local restored byte-for-byte" "diff: $(diff "$SB/expected-config.local" "$SB/.dvc/config.local" 2>&1)" config_restored
check "b: temp state cleaned" "leftovers: $(tmp_leftovers)" tmp_is_empty

# (c) Success path: clean status accepted, config.local cleaned up.
setup_sandbox case-c
STUB_PULL_RC=0 USE_SECRET=1 run_viewer
check "c: zero exit on success" "rc=$RUN_RC stderr: $(cat "$SB/stderr")" rc_zero
check "c: status checked" "stub.log: $(stub_log_text)" stub_saw status
check "c: config.local removed after success" "config.local still exists" config_absent
check "c: temp state cleaned" "leftovers: $(tmp_leftovers)" tmp_is_empty

# (d) Viewer mode with missing secret: concise failure, no mutation,
# stubbed dvc never invoked.
setup_sandbox case-d
STUB_PULL_RC=0 USE_SECRET=0 run_viewer
check "d: nonzero exit without secret" "rc=$RUN_RC" rc_nonzero
check "d: stderr names the missing secret" "stderr: $(cat "$SB/stderr")" stderr_names_secret
check "d: no config.local mutation" "config.local exists" config_absent
check "d: stubbed dvc never invoked" "stub.log: $(stub_log_text)" stub_never_invoked

# (e) Cache mode with dirty status: hard failure, never silently accepted.
setup_sandbox case-e
(cd "$SB" && env -u GDRIVE_CREDENTIALS_DATA "PATH=$SB/stubbin:$PATH" \
    "STUB_LOG=$SB/stub.log" 'STUB_STATUS={"x":["modified"]}' \
    bash tool/restore_assets.sh cache) >"$SB/stdout" 2>"$SB/stderr"
RUN_RC=$?
check "e: nonzero exit on dirty cache status" "rc=$RUN_RC" rc_nonzero
check "e: checkout attempted before status" "stub.log: $(stub_log_text)" stub_saw checkout
check "e: stderr names dirty status" "stderr: $(cat "$SB/stderr")" stderr_names_dirty

# (f) Prompt-simulating stub: cache-mode checkout must fail fast, not hang.
# The stub's checkout blocks reading stdin (the interactive-OAuth shape);
# the script's non-interactive guard feeds it /dev/null, so it exits
# immediately. A hang would be killed by `timeout` (rc 124) at 15s.
setup_sandbox case-f
ELAPSED=0
F_START=$SECONDS
(cd "$SB" && timeout 15 env -u GDRIVE_CREDENTIALS_DATA "PATH=$SB/stubbin:$PATH" \
    "STUB_LOG=$SB/stub.log" STUB_BLOCK_ON_READ=1 \
    bash tool/restore_assets.sh cache) < <(sleep 30) \
    >"$SB/stdout" 2>"$SB/stderr"
RUN_RC=$?
ELAPSED=$((SECONDS - F_START))
check "f: prompt-stubbed checkout fails fast" "rc=$RUN_RC elapsed=${ELAPSED}s" fast_failure
check "f: checkout was attempted" "stub.log: $(stub_log_text)" stub_saw checkout

# (g) Cache mode with an INCOMPLETE cache and ambient OAuth config present:
# refuse before any remote-capable operation (stub log must show no
# checkout/pull), fail fast, config.local (cache.dir + ambient auth) kept.
# Plain `dvc status` can report only `deleted` for a fresh workspace, so the
# pre-flight must use the explicit `dvc data status` not_in_cache list.
setup_sandbox case-g
printf '[cache]\n    dir = /tmp/fake-shared-cache\n[remote "gdrive_storage"]\n    gdrive_user_credentials_file = /tmp/fake-oauth.json\n' > "$SB/.dvc/config.local"
cp "$SB/.dvc/config.local" "$SB/expected-config.local"
(cd "$SB" && env -u GDRIVE_CREDENTIALS_DATA "PATH=$SB/stubbin:$PATH" \
    "STUB_LOG=$SB/stub.log" \
    'STUB_STATUS={"assets/images.dvc":[{"changed outs":{"assets/images":"deleted"}}]}' \
    'STUB_DATA_STATUS={"not_in_cache":["assets/images/"],"uncommitted":{"deleted":["assets/images/"]}}' \
    bash tool/restore_assets.sh cache) >"$SB/stdout" 2>"$SB/stderr"
RUN_RC=$?
check "g: nonzero exit on incomplete cache" "rc=$RUN_RC" rc_nonzero
check "g: no checkout/pull attempted (no Drive access)" "stub.log: $(stub_log_text)" stub_no_checkout_pull
check "g: stderr names the incomplete cache refusal" "stderr: $(cat "$SB/stderr")" stderr_names_cache_gap
check "g: config.local preserved (cache.dir kept)" "diff: $(diff "$SB/expected-config.local" "$SB/.dvc/config.local" 2>&1)" config_restored

# (h) Warm cache with the same ambient OAuth config: unaffected — checkout
# proceeds locally and succeeds, config.local untouched.
setup_sandbox case-h
printf '[cache]\n    dir = /tmp/fake-shared-cache\n[remote "gdrive_storage"]\n    gdrive_user_credentials_file = /tmp/fake-oauth.json\n' > "$SB/.dvc/config.local"
cp "$SB/.dvc/config.local" "$SB/expected-config.local"
(cd "$SB" && env -u GDRIVE_CREDENTIALS_DATA "PATH=$SB/stubbin:$PATH" \
    "STUB_LOG=$SB/stub.log" \
    bash tool/restore_assets.sh cache) >"$SB/stdout" 2>"$SB/stderr"
RUN_RC=$?
check "h: zero exit on warm cache with ambient OAuth" "rc=$RUN_RC stderr: $(cat "$SB/stderr")" rc_zero
check "h: checkout attempted" "stub.log: $(stub_log_text)" stub_saw checkout
check "h: config.local preserved" "diff: $(diff "$SB/expected-config.local" "$SB/.dvc/config.local" 2>&1)" config_restored

if [ "$FAILURES" -eq 0 ]; then
    printf 'OK: all restore_assets cases passed\n'
else
    printf 'FAILED: %d assertion(s) failed\n' "$FAILURES" >&2
fi
exit "$FAILURES"
