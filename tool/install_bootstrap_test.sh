#!/usr/bin/env bash
# install_bootstrap_test.sh — stubbed test for .cursor/install.sh bootstrap.
# Runs a sandbox copy of install.sh with stubbed uv/flutter/git/sudo against
# stubbed dvc status/checkout/pull outcomes. Mutates nothing real.
# Secret-scoping cases (s3/s4/s8): every stub logs whether
# GDRIVE_CREDENTIALS_DATA was present in its environment and its parent
# command line; the fake secret value must appear in NO stub argv, and must
# reach ONLY subprocesses of `tool/restore_assets.sh viewer`.
# SC2015 disabled file-wide: pass()/fail() always return 0, so the
# `predicate && pass || fail` idiom below cannot double-fire.
# shellcheck disable=SC2015
set -uo pipefail
REPO="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
FAKE_SECRET='FAKE_VIEWER_SECRET_VALUE_FOR_STUB_TEST'
SB="$(mktemp -d)"
trap 'rm -rf "$SB"' EXIT
FAIL=0
pass() { printf 'PASS %s\n' "$1"; }
fail() { printf 'FAIL %s: %s\n' "$1" "$2"; FAIL=$((FAIL + 1)); }

mkdir -p "$SB/repo/tool" "$SB/repo/.cursor" "$SB/repo/assets/images" "$SB/repo/assets/audio" \
    "$SB/repo/.dvc" "$SB/stubbin" "$SB/home/.local/bin" "$SB/opt/flutter/bin" "$SB/fixture"
cp "$REPO/tool/restore_assets.sh" "$SB/repo/tool/restore_assets.sh"
cp "$REPO/assets/images.dvc" "$REPO/assets/audio.dvc" "$SB/repo/assets/"
cp "$REPO/requirements-dvc.txt" "$SB/repo/requirements-dvc.txt"
: > "$SB/repo/assets/images/dummy.png"
: > "$SB/repo/assets/audio/dummy.wav"
chmod +x "$SB/repo/tool/restore_assets.sh"

# install.sh copy with FLUTTER_HOME redirected into the sandbox.
sed "s|^FLUTTER_HOME=.*|FLUTTER_HOME=\"${SB}/opt/flutter\"|" \
    "$REPO/.cursor/install.sh" > "$SB/repo/.cursor/install.sh"

cat > "$SB/opt/flutter/bin/flutter" <<'EOF'
#!/usr/bin/env bash
parent="$(tr '\0' ' ' < "/proc/$PPID/cmdline" 2>/dev/null)"
printf 'flutter|secret=%s|parent=%s|argv=%s\n' "${GDRIVE_CREDENTIALS_DATA:+SET}" "$parent" "$*" >> "${STUB_LOG:-/dev/null}"
case "$1" in
    --version) echo "Flutter 3.47.4 (stub)" ;;
esac
exit 0
EOF
chmod +x "$SB/opt/flutter/bin/flutter"

cat > "$SB/stubbin/git" <<'EOF'
#!/usr/bin/env bash
printf 'git|secret=%s|argv=%s\n' "${GDRIVE_CREDENTIALS_DATA:+SET}" "$*" >> "${STUB_LOG:-/dev/null}"
exit 0
EOF
cat > "$SB/stubbin/sudo" <<'EOF'
#!/usr/bin/env bash
printf 'sudo|secret=%s|argv=%s\n' "${GDRIVE_CREDENTIALS_DATA:+SET}" "$*" >> "${STUB_LOG:-/dev/null}"
cat >/dev/null 2>&1 || true
exit 0
EOF
chmod +x "$SB/stubbin/git" "$SB/stubbin/sudo"

# uv stub: dispatch on token after `dvc`, else $1. Env knobs drive outcomes.
cat > "$SB/stubbin/uv" <<'EOF'
#!/usr/bin/env bash
args=("$@")
parent="$(tr '\0' ' ' < "/proc/$PPID/cmdline" 2>/dev/null)"
stdin_target="$(readlink /proc/self/fd/0 2>/dev/null)"
printf 'uv|secret=%s|gni=%s|stdin=%s|parent=%s|argv=%s\n' \
    "${GDRIVE_CREDENTIALS_DATA:+SET}" "${GDRIVE_NON_INTERACTIVE:+SET}" "$stdin_target" "$parent" "$*" >> "${STUB_LOG:-/dev/null}"
if [ "${args[0]:-}" = "--version" ]; then
    echo "uv ${STUB_UV_VERSION:-0.13.8} (stub)"
    exit 0
fi
if [ "${args[0]:-}" = "python" ]; then
    echo "python-stub"
    exit 0
fi
cmd=""
for i in "${!args[@]}"; do
    if [ "${args[$i]}" = dvc ] && [ $((i + 1)) -lt "${#args[@]}" ]; then
        cmd="${args[$((i + 1))]}"
        break
    fi
done
case "$cmd" in
    --version) echo "dvc 3.67.1 (stub)" ;;
    config)
        if [ "${args[$((${#args[@]} - 1))]:-}" = cache.dir ]; then
            sed -n 's/^[[:space:]]*dir[[:space:]]*=[[:space:]]*//p' .dvc/config.local 2>/dev/null | head -n 1
            exit 0
        fi
        mkdir -p .dvc
        printf '    stub_mutated = true\n' >> .dvc/config.local
        ;;
    cache)
        last=$((${#args[@]} - 1))
        if [ "${args[$((last - 1))]:-}" = --local ]; then
            mkdir -p .dvc
            printf '[cache]\n    dir = %s\n' "${args[$last]}" >> .dvc/config.local
        fi
        ;;
    pull)
        if [ "${STUB_PULL_RC:-0}" = 0 ]; then : > "${STUB_STATE:-/nonexistent-stub-state}"; fi
        exit "${STUB_PULL_RC:-0}"
        ;;
    checkout)
        if [ "${STUB_CHECKOUT_RC:-0}" = 0 ]; then : > "${STUB_STATE:-/nonexistent-stub-state}"; fi
        exit "${STUB_CHECKOUT_RC:-0}"
        ;;
    status)
        if [ "${STUB_STATUS_RC:-0}" != 0 ]; then
            [ -z "${STUB_STATUS_STDERR:-}" ] || printf '%s\n' "$STUB_STATUS_STDERR" >&2
            exit "$STUB_STATUS_RC"
        fi
        if [ -n "${STUB_STATE:-}" ] && [ -f "$STUB_STATE" ]; then
            printf '%s\n' '{}'
        else
            printf '%s\n' "${STUB_STATUS:-{\}}"
        fi
        ;;
esac
exit 0
EOF
chmod +x "$SB/stubbin/uv"

# run_install <name> [cwd] — env knobs read from the current shell environment.
run_install() {
    local name="$1" cwd="${2:-$SB/repo}"
    : > "$SB/$name.log"
    (cd "$cwd" && env -i \
        PATH="$SB/stubbin:/usr/bin:/bin" \
        HOME="$SB/home" \
        STUB_LOG="$SB/$name.log" \
        STUB_STATUS="${STUB_STATUS:-{\}}" \
        STUB_STATUS_RC="${STUB_STATUS_RC:-0}" \
        STUB_STATUS_STDERR="${STUB_STATUS_STDERR:-}" \
        STUB_CHECKOUT_RC="${STUB_CHECKOUT_RC:-0}" \
        STUB_PULL_RC="${STUB_PULL_RC:-0}" \
        STUB_STATE="$SB/$name.state" \
        HOROLOGIUM_DISPOSABLE_WORKSPACE="${HOROLOGIUM_DISPOSABLE_WORKSPACE:-}" \
        ${GDRIVE_CREDENTIALS_DATA:+GDRIVE_CREDENTIALS_DATA="$GDRIVE_CREDENTIALS_DATA"} \
        bash "$SB/repo/.cursor/install.sh") > "$SB/$name.out" 2> "$SB/$name.err"
    RUN_RC=$?
}
RUN_RC=0
reset_knobs() {
    unset HOROLOGIUM_DISPOSABLE_WORKSPACE GDRIVE_CREDENTIALS_DATA
    STUB_STATUS='{}'
    STUB_STATUS_RC=0
    STUB_STATUS_STDERR=''
    STUB_CHECKOUT_RC=0
    STUB_PULL_RC=0
    rm -f "$SB/repo/.dvc/config.local"
}
saw() { grep -q "$2" "$SB/$1.log" 2>/dev/null; }
out_has() { grep -q "$2" "$SB/$1.out" "$SB/$1.err" 2>/dev/null; }
log_text() { cat "$SB/$1.log" 2>/dev/null; }
secret_nowhere_in_argv() { ! grep -q "$FAKE_SECRET" "$SB/$1.log"; }
no_secret_env() { ! grep -q 'secret=SET' "$SB/$1.log"; }
# Every secret=SET line must belong to a `restore_assets.sh viewer` child.
secret_only_for_viewer() {
    grep -q 'secret=SET' "$SB/$1.log" 2>/dev/null &&
        ! grep 'secret=SET' "$SB/$1.log" | grep -vq 'restore_assets.sh viewer'
}
shared_cache_configured() {
    grep -qF "dir = $SB/home/.cache/horologium/dvc" "$SB/repo/.dvc/config.local" 2>/dev/null
}
cache_config_before_status() {
    local cfg_line status_line
    cfg_line="$(grep -n 'dvc cache dir --local' "$SB/$1.log" 2>/dev/null | head -n 1 | cut -d: -f1)"
    status_line="$(grep -n 'dvc status --json' "$SB/$1.log" 2>/dev/null | head -n 1 | cut -d: -f1)"
    [ -n "$cfg_line" ] && [ -n "$status_line" ] && [ "$cfg_line" -lt "$status_line" ]
}
custom_cache_preserved() {
    cmp -s "$SB/expected-config.local" "$SB/repo/.dvc/config.local"
}
no_cache_dir_write() {
    ! grep -q 'dvc cache dir --local' "$SB/$1.log" 2>/dev/null
}
status_noninteractive() {
    grep 'dvc status --json' "$SB/$1.log" 2>/dev/null |
        grep -q 'gni=SET|stdin=/dev/null'
}

# S1: clean + complete, non-disposable -> skip restore, pub get runs.
reset_knobs
run_install s1
[ "$RUN_RC" = 0 ] && pass "s1 rc=0 clean+complete" || fail "s1 rc" "rc=$RUN_RC out=$(cat "$SB/s1.out" "$SB/s1.err")"
out_has s1 "skipping restore" && pass "s1 skip logged" || fail "s1 skip" "$(cat "$SB/s1.out")"
saw s1 "argv=pub get" && pass "s1 pub get ran" || fail "s1 pubget" "$(log_text s1)"
saw s1 "restore" && fail "s1 restore not invoked" "unexpected" || pass "s1 restore not invoked"

# S2: dirty status, non-disposable -> fail loudly, no restore, no pub get.
reset_knobs
STUB_STATUS='{"images":{"modified":["assets/images/dummy.png"]}}'
run_install s2
[ "$RUN_RC" != 0 ] && pass "s2 rc!=0 dirty non-disposable" || fail "s2 rc" "rc=0"
out_has s2 "Refusing to overwrite" && pass "s2 refusal logged" || fail "s2 refusal" "$(cat "$SB/s2.out" "$SB/s2.err")"
saw s2 "argv=pub get" && fail "s2 pubget" "ran despite failure" || pass "s2 pub get not run"

# S3: disposable, cache succeeds, secret SET at entry -> stripped everywhere.
reset_knobs
HOROLOGIUM_DISPOSABLE_WORKSPACE=1
GDRIVE_CREDENTIALS_DATA="$FAKE_SECRET"
STUB_STATUS='{"images":{"deleted":["assets/images/dummy.png"]}}'
run_install s3
[ "$RUN_RC" = 0 ] && pass "s3 rc=0 disposable cache (secret stripped)" || fail "s3 rc" "rc=$RUN_RC out=$(cat "$SB/s3.out" "$SB/s3.err")"
saw s3 "argv=pub get" && pass "s3 pub get ran" || fail "s3 pubget" "$(log_text s3)"
no_secret_env s3 && pass "s3 secret absent from every subprocess env" || fail "s3 secret env" "$(grep 'secret=SET' "$SB/s3.log")"
secret_nowhere_in_argv s3 && pass "s3 secret absent from every argv" || fail "s3 secret argv" "$(log_text s3)"

# S4: disposable, cache fails (checkout rc=1), secret set -> viewer fallback;
# secret reaches ONLY restore_assets.sh-viewer children.
reset_knobs
HOROLOGIUM_DISPOSABLE_WORKSPACE=1
GDRIVE_CREDENTIALS_DATA="$FAKE_SECRET"
STUB_STATUS='{"images":{"deleted":["x"]}}'
STUB_CHECKOUT_RC=1
STUB_PULL_RC=0
run_install s4
[ "$RUN_RC" = 0 ] && pass "s4 rc=0 viewer fallback" || fail "s4 rc" "rc=$RUN_RC out=$(cat "$SB/s4.out" "$SB/s4.err")"
grep -q " pull" "$SB/s4.log" && pass "s4 viewer pull invoked" || fail "s4 pull" "$(log_text s4)"
secret_only_for_viewer s4 && pass "s4 secret env only for viewer children" || fail "s4 secret env" "$(grep 'secret=SET' "$SB/s4.log")"
secret_nowhere_in_argv s4 && pass "s4 secret absent from every argv" || fail "s4 secret argv" "$(log_text s4)"

# S5: disposable, cache fails, NO secret -> fail, no pub get.
reset_knobs
HOROLOGIUM_DISPOSABLE_WORKSPACE=1
STUB_STATUS='{"images":{"deleted":["x"]}}'
STUB_CHECKOUT_RC=1
run_install s5
[ "$RUN_RC" != 0 ] && pass "s5 rc!=0 no secret" || fail "s5 rc" "rc=0"
out_has s5 "not set for viewer fallback" && pass "s5 error logged" || fail "s5 err" "$(cat "$SB/s5.out" "$SB/s5.err")"
saw s5 "argv=pub get" && fail "s5 pubget" "ran" || pass "s5 pub get not run"

# S6: status {} but pointer set incomplete (images dir emptied), non-disposable.
reset_knobs
mv "$SB/repo/assets/images/dummy.png" "$SB/images-backup.png"
run_install s6
[ "$RUN_RC" != 0 ] && pass "s6 rc!=0 clean-but-incomplete" || fail "s6 rc" "rc=0"
out_has s6 "HOROLOGIUM_DISPOSABLE_WORKSPACE=1" && pass "s6 fresh message names flag" || fail "s6 flag" "$(cat "$SB/s6.out" "$SB/s6.err")"
out_has s6 "GDRIVE_CREDENTIALS_DATA" && pass "s6 fresh message names secret" || fail "s6 secret" "$(cat "$SB/s6.out" "$SB/s6.err")"
out_has s6 "Refusing to overwrite" && fail "s6 overwrite claim" "fresh workspace misframed" || pass "s6 no overwrite claim"
mv "$SB/images-backup.png" "$SB/repo/assets/images/dummy.png"

# S7: dirty status (local edit) with complete assets, non-disposable.
reset_knobs
STUB_STATUS='{"images":{"modified":["assets/images/dummy.png"]}}'
run_install s7
[ "$RUN_RC" != 0 ] && pass "s7 rc!=0 dirty" || fail "s7 rc" "rc=0"
out_has s7 "Refusing to overwrite" && pass "s7 overwrite warning kept" || fail "s7 warning" "$(cat "$SB/s7.out" "$SB/s7.err")"
out_has s7 "HOROLOGIUM_DISPOSABLE_WORKSPACE=1 bash" && fail "s7 fresh guidance" "dirty workspace misframed as fresh" || pass "s7 no fresh guidance"

# S8: clean+complete WITH secret set at entry -> skip path still strips it.
reset_knobs
GDRIVE_CREDENTIALS_DATA="$FAKE_SECRET"
run_install s8
[ "$RUN_RC" = 0 ] && pass "s8 rc=0 clean+complete with secret at entry" || fail "s8 rc" "rc=$RUN_RC out=$(cat "$SB/s8.out" "$SB/s8.err")"
no_secret_env s8 && pass "s8 secret absent from every subprocess env" || fail "s8 secret env" "$(grep 'secret=SET' "$SB/s8.log")"
secret_nowhere_in_argv s8 && pass "s8 secret absent from every argv" || fail "s8 secret argv" "$(log_text s8)"

# S9: fresh bootstrap configures the shared cache before the first status.
reset_knobs
run_install s9
[ "$RUN_RC" = 0 ] && pass "s9 rc=0 clean+complete" || fail "s9 rc" "rc=$RUN_RC out=$(cat "$SB/s9.out" "$SB/s9.err")"
shared_cache_configured && pass "s9 shared cache configured" || fail "s9 shared cache" "$(cat "$SB/repo/.dvc/config.local" 2>/dev/null)"
cache_config_before_status s9 && pass "s9 cache configured before status" || fail "s9 cache order" "$(log_text s9)"

# S10: an existing explicit cache.dir is preserved and not overwritten.
reset_knobs
printf '[cache]\n    dir = /tmp/custom-cache\n' > "$SB/repo/.dvc/config.local"
cp "$SB/repo/.dvc/config.local" "$SB/expected-config.local"
run_install s10
[ "$RUN_RC" = 0 ] && pass "s10 rc=0 existing cache config" || fail "s10 rc" "rc=$RUN_RC out=$(cat "$SB/s10.out" "$SB/s10.err")"
custom_cache_preserved && pass "s10 existing cache.dir preserved" || fail "s10 cache preserved" "$(cat "$SB/repo/.dvc/config.local" 2>/dev/null)"
saw s10 "dvc config cache.dir" && pass "s10 existing cache.dir inspected" || fail "s10 cache read" "$(log_text s10)"
no_cache_dir_write s10 && pass "s10 cache dir write skipped" || fail "s10 cache write" "$(log_text s10)"

# S11: disposable + locally modified assets -> refuse overwrite, no restore.
reset_knobs
HOROLOGIUM_DISPOSABLE_WORKSPACE=1
STUB_STATUS='{"images":{"modified":["assets/images/dummy.png"]}}'
run_install s11
[ "$RUN_RC" != 0 ] && pass "s11 rc!=0 disposable modified" || fail "s11 rc" "rc=0"
out_has s11 "Refusing to overwrite" && pass "s11 overwrite refusal logged" || fail "s11 refusal" "$(cat "$SB/s11.out" "$SB/s11.err")"
saw s11 "dvc checkout" && fail "s11 checkout" "ran despite local modifications" || pass "s11 checkout not run"
saw s11 "dvc pull" && fail "s11 pull" "ran despite local modifications" || pass "s11 pull not run"
saw s11 "argv=pub get" && fail "s11 pubget" "ran despite failure" || pass "s11 pub get not run"

# S12: invocation outside the repository root still bootstraps the repo.
reset_knobs
run_install s12 "$SB"
[ "$RUN_RC" = 0 ] && pass "s12 rc=0 outside root" || fail "s12 rc" "rc=$RUN_RC out=$(cat "$SB/s12.out" "$SB/s12.err")"
out_has s12 "Assets already hydrated" && pass "s12 asset check ran" || fail "s12 asset check" "$(cat "$SB/s12.out" "$SB/s12.err")"
saw s12 "dvc status --json" && pass "s12 dvc status ran" || fail "s12 status" "$(log_text s12)"

# S13: no assets/*.dvc pointers is an error, not a vacuously complete set.
reset_knobs
mv "$SB/repo/assets/images.dvc" "$SB/images.dvc.backup"
mv "$SB/repo/assets/audio.dvc" "$SB/audio.dvc.backup"
run_install s13
mv "$SB/images.dvc.backup" "$SB/repo/assets/images.dvc"
mv "$SB/audio.dvc.backup" "$SB/repo/assets/audio.dvc"
[ "$RUN_RC" != 0 ] && pass "s13 rc!=0 no dvc pointers" || fail "s13 rc" "rc=0"
out_has s13 "no DVC pointer files" && pass "s13 missing pointers logged" || fail "s13 missing pointers" "$(cat "$SB/s13.out" "$SB/s13.err")"
saw s13 "argv=pub get" && fail "s13 pubget" "ran despite missing pointers" || pass "s13 pub get not run"

# S14: status failure keeps stderr diagnostics and DVC runs non-interactively.
reset_knobs
STUB_STATUS_RC=7
STUB_STATUS_STDERR='stubbed uv resolution diagnostic'
run_install s14 < <(printf 'stdin-probe\n')
[ "$RUN_RC" != 0 ] && pass "s14 rc!=0 status failure" || fail "s14 rc" "rc=0"
out_has s14 "stubbed uv resolution diagnostic" && pass "s14 stderr diagnostic preserved" || fail "s14 diagnostic" "$(cat "$SB/s14.out" "$SB/s14.err")"
status_noninteractive s14 && pass "s14 status noninteractive" || fail "s14 noninteractive" "$(log_text s14)"
saw s14 "argv=pub get" && fail "s14 pubget" "ran despite status failure" || pass "s14 pub get not run"

if [ "$FAIL" = 0 ]; then
    echo "OK: all install bootstrap cases passed"
else
    echo "FAILED: $FAIL assertion(s) failed"
fi
exit "$FAIL"
