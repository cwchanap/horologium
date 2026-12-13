#!/usr/bin/env bash
# Idempotent Cloud Agent bootstrap for the Horologium Flutter project.
# Installs the CI-pinned Flutter SDK (if missing) and resolves dependencies.
set -euo pipefail

# Scope the Viewer secret to the restore_assets.sh viewer invocation only:
# capture the injected value in a non-exported variable and unset the
# exported name before any child process (installer download, Flutter
# setup, provisioning, status check, pub get) can inherit it.
GDRIVE_VIEWER_SECRET="${GDRIVE_CREDENTIALS_DATA:-}"
unset GDRIVE_CREDENTIALS_DATA

FLUTTER_VERSION="3.47.4"
FLUTTER_HOME="/opt/flutter"
FLUTTER_TARBALL="flutter_linux_${FLUTTER_VERSION}-stable.tar.xz"
FLUTTER_URL="https://storage.googleapis.com/flutter_infra_release/releases/stable/linux/${FLUTTER_TARBALL}"

# Pinned uv for DVC asset hydration (see requirements-dvc.txt). Tested on the
# dev host (`uv --version` -> uv 0.13.8); bump deliberately after retesting.
UV_VERSION="0.13.8"
UV_BIN_DIR="${HOME}/.local/bin"
DVC_CMD=(uv run --no-project --python 3.12 --with-requirements requirements-dvc.txt dvc)

log() { printf '[install] %s\n' "$*"; }

install_uv() {
  export PATH="${UV_BIN_DIR}:${PATH}"
  local installed=""
  if command -v uv >/dev/null 2>&1; then
    installed="$(uv --version | awk '{print $2}')"
    if [ "${installed}" = "${UV_VERSION}" ]; then
      log "uv already present: $(uv --version)"
      return
    fi
    log "uv ${installed} already present but pinned is ${UV_VERSION}; installing pinned version..."
  else
    log "Installing uv via the official installer..."
    curl -LsSf https://astral.sh/uv/install.sh | UV_NO_MODIFY_PATH=1 sh >/dev/null
    command -v uv >/dev/null 2>&1 || {
      log "uv install failed: uv is not on PATH"
      exit 1
    }
    installed="$(uv --version | awk '{print $2}')"
    if [ "${installed}" != "${UV_VERSION}" ]; then
      log "Installer provided uv ${installed}; installing pinned ${UV_VERSION}..."
    fi
  fi
  # The astral.sh installer always installs its latest release, so pin down
  # to UV_VERSION with the same official release tarball it downloads from.
  if [ "${installed}" != "${UV_VERSION}" ]; then
    local arch tmp
    case "$(uname -m)" in
      x86_64) arch="x86_64" ;;
      aarch64 | arm64) arch="aarch64" ;;
      *)
        log "unsupported architecture $(uname -m) for pinned uv ${UV_VERSION}"
        exit 1
        ;;
    esac
    tmp="$(mktemp -d)"
    curl -fsSL -o "${tmp}/uv.tar.gz" \
      "https://github.com/astral-sh/uv/releases/download/${UV_VERSION}/uv-${arch}-unknown-linux-gnu.tar.gz"
    tar xf "${tmp}/uv.tar.gz" -C "${tmp}"
    mkdir -p "${UV_BIN_DIR}"
    install -m 0755 "${tmp}/uv-${arch}-unknown-linux-gnu/uv" "${UV_BIN_DIR}/uv"
    rm -rf "${tmp}"
  fi
  log "uv ready: $(uv --version)"
}

provision_dvc() {
  if [ ! -f requirements-dvc.txt ]; then
    log "requirements-dvc.txt not present; skipping DVC provisioning (pre-migration checkout)"
    return
  fi
  log "Provisioning Python 3.12 + pinned DVC requirements..."
  uv python install 3.12 >/dev/null
  local dvc_version
  dvc_version="$("${DVC_CMD[@]}" --version)"
  log "DVC warm-up done: ${dvc_version}"
}

# Pointer set complete = every committed assets/*.dvc out directory exists
# and is non-empty.
assets_complete() {
  local ptr out
  for ptr in assets/*.dvc; do
    [ -e "${ptr}" ] || continue
    out="$(sed -n 's/^[[:space:]]*path:[[:space:]]*//p' "${ptr}" | head -n 1)"
    if [ -z "${out}" ] || [ ! -d "assets/${out}" ] ||
      [ -z "$(find "assets/${out}" -type f -print -quit 2>/dev/null)" ]; then
      return 1
    fi
  done
  return 0
}

# Hydrate DVC-tracked assets before `flutter pub get`, delegating to the
# shared tool/restore_assets.sh (never a second hydration implementation).
# Clean + complete workspaces skip silently. Local edits or ambiguous state
# fail loudly without overwriting. Only an explicitly disposable workspace
# (HOROLOGIUM_DISPOSABLE_WORKSPACE=1) may restore: cache mode first with no
# Drive secret, then viewer mode only if cache is incomplete and
# GDRIVE_CREDENTIALS_DATA is available.
bootstrap_assets() {
  if [ ! -f tool/restore_assets.sh ]; then
    log "tool/restore_assets.sh not present; skipping asset hydration"
    return
  fi
  local status_out compact
  if ! status_out="$("${DVC_CMD[@]}" status --json 2>/dev/null)"; then
    log "ERROR: dvc status failed; refusing to guess workspace state. Inspect manually."
    exit 1
  fi
  compact="$(printf '%s' "${status_out}" | tr -d '[:space:]')"
  if [ "${compact}" = '{}' ] && assets_complete; then
    log "Assets already hydrated (dvc status clean); skipping restore."
    return
  fi
  if [ "${HOROLOGIUM_DISPOSABLE_WORKSPACE:-}" != "1" ]; then
    if assets_complete; then
      log "ERROR: dvc status not clean: ${status_out}"
      log "Refusing to overwrite local state in a non-disposable workspace. Inspect first:"
      log "  ${DVC_CMD[*]} status"
      log "Then hydrate manually, cache first: bash tool/restore_assets.sh cache"
    else
      log "ERROR: assets missing/incomplete or dvc status not clean: ${status_out}"
      log "This looks like a fresh workspace. To hydrate it, set HOROLOGIUM_DISPOSABLE_WORKSPACE=1 and rerun this script:"
      log "  HOROLOGIUM_DISPOSABLE_WORKSPACE=1 bash .cursor/install.sh"
      log "Inject GDRIVE_CREDENTIALS_DATA (Viewer secret) if the local DVC cache cannot complete the restore; cache mode alone is a dead end with an empty cache."
    fi
    exit 1
  fi
  log "Disposable workspace: hydrating assets (cache mode, no Drive secret)..."
  if bash tool/restore_assets.sh cache; then
    log "Assets hydrated from cache."
    return
  fi
  if [ -n "${GDRIVE_VIEWER_SECRET:-}" ]; then
    log "Cache hydration incomplete; falling back to viewer mode..."
    GDRIVE_CREDENTIALS_DATA="${GDRIVE_VIEWER_SECRET}" bash tool/restore_assets.sh viewer || {
      log "ERROR: viewer-mode hydration failed; see tool/restore_assets.sh output above."
      exit 1
    }
    log "Assets hydrated via viewer mode."
    return
  fi
  log "ERROR: cache hydration incomplete and GDRIVE_CREDENTIALS_DATA is not set for viewer fallback."
  exit 1
}

install_flutter() {
  if [ -x "${FLUTTER_HOME}/bin/flutter" ]; then
    log "Flutter already present at ${FLUTTER_HOME}"
    return
  fi
  log "Downloading Flutter ${FLUTTER_VERSION}..."
  local tmp
  tmp="$(mktemp -d)"
  curl -fsSL -o "${tmp}/${FLUTTER_TARBALL}" "${FLUTTER_URL}"
  log "Extracting Flutter to ${FLUTTER_HOME}..."
  sudo mkdir -p "$(dirname "${FLUTTER_HOME}")"
  sudo tar xf "${tmp}/${FLUTTER_TARBALL}" -C "$(dirname "${FLUTTER_HOME}")"
  sudo chown -R "$(id -u):$(id -g)" "${FLUTTER_HOME}"
  rm -rf "${tmp}"
}

install_flutter

export PATH="${FLUTTER_HOME}/bin:${PATH}"

# git treats the SDK checkout as "dubious ownership" without this.
git config --global --add safe.directory "${FLUTTER_HOME}" || true
git config --global --add safe.directory "$(pwd)" || true

# Persist PATH and Chrome location for interactive/agent shells and for
# `flutter test --platform chrome`.
PROFILE_SNIPPET="/etc/profile.d/flutter.sh"
{
  echo 'export PATH="/opt/flutter/bin:$PATH"'
  if [ -x /usr/local/bin/google-chrome ]; then
    echo 'export CHROME_EXECUTABLE=/usr/local/bin/google-chrome'
  fi
} | sudo tee "${PROFILE_SNIPPET}" >/dev/null || {
  grep -q '/opt/flutter/bin' "${HOME}/.bashrc" || echo 'export PATH="/opt/flutter/bin:$PATH"' >>"${HOME}/.bashrc"
}

flutter config --no-analytics >/dev/null 2>&1 || true

install_uv
provision_dvc
bootstrap_assets

log "Resolving Dart/Flutter dependencies..."
flutter pub get

log "Done. $(flutter --version | head -1)"
