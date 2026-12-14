#!/usr/bin/env bash
# restore_assets.sh — hydrate DVC-tracked runtime assets for a disposable
# clean checkout. Intended for disposable clean checkouts only: in an active
# workspace inspect `dvc status` first and never restore over local edits.
# After switching branches run checkout THEN `dvc pull` (a branch switch
# deletes the 117 tracked asset files until pull restores them). Dirty or
# ambiguous workspaces stop without overwriting — only explicitly disposable
# workspaces may retry a partial restore. Modes: `cache` (offline, from local
# DVC cache, never touches Drive credentials) or `viewer` (temporary
# service-account auth from $GDRIVE_CREDENTIALS_DATA, original
# .dvc/config.local restored byte-for-byte afterwards).
set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

# Pinned invocation shared with CI/agents (see requirements-dvc.txt).
DVC=(uv run --no-project --python 3.12 --with-requirements requirements-dvc.txt dvc)

# Every DVC invocation runs non-interactively: without credentials PyDrive2
# otherwise blocks forever on its interactive OAuth flow (local webserver /
# console code prompt). GDRIVE_NON_INTERACTIVE makes PyDrive2 raise instead,
# and stdin from /dev/null kills any console prompt. Service-account auth
# (viewer mode) never takes those paths and is unaffected.
dvc_run() {
    env GDRIVE_NON_INTERACTIVE=1 "${DVC[@]}" "$@" </dev/null
}

LOCAL_CFG=".dvc/config.local"
# Viewer-mode cleanup state (read by the EXIT trap).
HAD_CONFIG=0
SNAPSHOT=""
TMP_WORK=""

fail() {
    printf 'restore_assets.sh: %s\n' "$*" >&2
    exit 1
}

# Require `dvc status --json` to be exactly {} (whitespace-insensitive).
require_clean_status() {
    local out compact
    if ! out="$(dvc_run status --json)"; then
        fail "dvc status failed"
    fi
    compact="$(printf '%s' "$out" | tr -d '[:space:]')"
    if [ "$compact" != '{}' ]; then
        fail "dvc status is not clean (expected {}): $out"
    fi
}

cache_mode() {
    # Credentials must not even be read in this mode.
    if [ -n "${GDRIVE_CREDENTIALS_DATA:-}" ]; then
        fail "GDRIVE_CREDENTIALS_DATA is set; cache mode must run without Drive credentials (unset it or use viewer mode)"
    fi
    # Refuse before any remote-capable operation when required objects are
    # missing from the local cache: `dvc checkout` would otherwise reach the
    # remote (with any ambient OAuth credentials on this host). `dvc data status`
    # is local-only and reports not_in_cache even when the workspace output is
    # absent, so it is the safe pre-flight. The configured local cache.dir (if
    # any) is preserved untouched.
    local out
    if ! out="$(dvc_run data status --json)"; then
        fail "cache mode: 'dvc data status --json' failed; refusing checkout"
    fi
    case "$out" in
        *'"not_in_cache"'*)
            fail "cache mode: required objects are missing from the local cache (dvc data status reports not_in_cache); refusing remote access — populate the cache or use viewer mode in a disposable checkout"
            ;;
    esac
    dvc_run checkout
    require_clean_status
}

cleanup() {
    local rc=$?
    set +e
    if [ "$HAD_CONFIG" = 1 ]; then
        cp "$SNAPSHOT" "$LOCAL_CFG" ||
            printf 'restore_assets.sh: WARNING: failed to restore %s\n' "$LOCAL_CFG" >&2
    else
        rm -f "$LOCAL_CFG" ||
            printf 'restore_assets.sh: WARNING: failed to remove %s\n' "$LOCAL_CFG" >&2
    fi
    if [ -n "$TMP_WORK" ]; then
        rm -rf "$TMP_WORK" ||
            printf 'restore_assets.sh: WARNING: failed to clean temp dir %s\n' "$TMP_WORK" >&2
    fi
    exit "$rc"
}

viewer_mode() {
    if [ -z "${GDRIVE_CREDENTIALS_DATA:-}" ]; then
        fail "GDRIVE_CREDENTIALS_DATA is not set; export the Viewer service-account key JSON (trusted secret store, never commit it) or use cache mode"
    fi

    # Reject a pre-existing auth setup instead of overwriting it blindly.
    if [ -f "$LOCAL_CFG" ] &&
        grep -Eq 'gdrive_(use_service_account|service_account_|user_credentials_file|client_id|client_secret)' "$LOCAL_CFG"; then
        fail "$LOCAL_CFG already contains auth/credential settings; inspect dvc status and remove them manually in a disposable checkout, refusing to overwrite"
    fi

    TMP_WORK="$(mktemp -d)"
    chmod 700 "$TMP_WORK"

    # Snapshot the original local config (or record its absence) in temp state.
    if [ -f "$LOCAL_CFG" ]; then
        HAD_CONFIG=1
        SNAPSHOT="$TMP_WORK/config.local.orig"
        cp "$LOCAL_CFG" "$SNAPSHOT"
    fi

    # Install cleanup BEFORE the first config mutation: restores the original
    # config byte-for-byte (or removes the newly created one) and deletes all
    # temp state on success, failure, INT, or TERM, preserving the exit code.
    trap cleanup EXIT
    trap 'exit 130' INT
    trap 'exit 143' TERM

    # Materialize the secret only inside the private temp dir, never logged.
    local creds_file="$TMP_WORK/gdrive-sa.json"
    (umask 077; printf '%s' "$GDRIVE_CREDENTIALS_DATA" > "$creds_file")

    # Local service-account auth (remote name matches committed .dvc/config).
    dvc_run config --local remote.gdrive_storage.gdrive_use_service_account true
    dvc_run config --local remote.gdrive_storage.gdrive_service_account_json_file_path "$creds_file"

    dvc_run pull -j 4
    require_clean_status
}

if [ "$#" -ne 1 ]; then
    printf 'usage: %s cache|viewer\n' "$0" >&2
    exit 2
fi

case "$1" in
    cache) cache_mode ;;
    viewer) viewer_mode ;;
    *)
        printf 'usage: %s cache|viewer\n' "$0" >&2
        exit 2
        ;;
esac
