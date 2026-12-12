# Horologium — DVC asset migration design

- Date: 2026-12-11
- Status: Draft, implementation not started
- Reviewed baseline: `main` at `ecbdb182455fd1de2ecd63ea68a094ba4ce0ac6f`
- Source: Game Repo Slimming & DVC Migration Plan v2 (Agent Handoff), revised 2026-12-09. CI uses uv instead of pip.
- Companion: [implementation plan](../plans/2026-12-11-dvc-asset-migration.md)

## Outcome and boundary

Move the current runtime image and audio payloads to DVC backed by a dedicated Google Drive folder. Git retains code, Flutter manifests, small fonts/licences, native launcher icons, test fixtures and golden baselines. Flutter still bundles the original byte-identical assets at their existing paths; no runtime network requests, asset registry, loader changes, gameplay changes, new art or SFX. One implementation PR (this draft, continued on the same branch) covers phases 0–3; the post-merge history rewrite is a separate authorized operation, not a second PR.

Follow the portfolio plan's pilot-first gate: confirm the pilot metrics and rollout decision before executing this migration (or explicitly designate this repository as the pilot). Planning can proceed without that decision.

## Repo evidence and proposed classification

Recursive Git tree at the reviewed SHA is complete (392 blobs, 63,328,315 logical bytes). GitHub reports repository size 130,005 KiB; that is not a measured fresh clone or local .git size. The counts below are logical working-tree bytes, not DVC download or packed Git sizes.

| Path | Count / bytes | Treatment |
| --- | ---: | --- |
| `assets/images/` (all current files under `mining/`) | 106 PNG / 52,185,161 | DVC directory target `assets/images`; 94 distinct Git blobs |
| `assets/audio/` | 10 WAV + 1 MP3 / 2,411,914 | DVC directory target `assets/audio`; 11 distinct blobs |
| `assets/fonts/` | 4 TTF + 2 licences / 118,380 | Git, small and mixed metadata |
| `test/mining/presentation/goldens/` | 9 PNG / 4,099,738 | Git, independent visual regression oracle; no regeneration |
| `test/fonts/` | 7 files / 118,927 | Git, test font fixtures and licences |
| `android/`, `ios/`, `web/` | platform scaffolding, small launcher icons and metadata | Git, unchanged |
| `lib/`, `test/` sources, `pubspec.yaml`, `pubspec.lock`, docs, CI/config | text and test inputs | Git, unchanged except migration wiring/docs |
| `assets/**/original`, working source art, generated `build/`, `.dart_tool/`, coverage, output | ignored/local or generated | Exclude both; preserve local-only sources outside migration checkout |
| historical `assets/images/building/`, `assets/images/resource/`, `assets/images/background/` | confirmed retired by HPA-184 docs | candidate historical binary paths for stripping; audit exact paths, keep any text/metadata |
| other deleted/renamed assets, historical generated outputs, LFS | not verified across refs | classify in phase 0; never assume absent |

Two targets migrate 117 files, 54,597,075 logical bytes (~52.1 MiB, 86.2% of current tracked logical bytes); 105 distinct content blobs before DVC manifests. Identical frames already deduplicate at blob level, so neither file count nor GitHub size predicts remote transfer savings. No blanket `assets/` or `*.png` filter. Directories are binary-only in the reviewed Git tree, not necessarily in a developer checkout: use a fresh materialized checkout; add appropriate DVC ignore rules for `original/`, working sources and incidental files; require exact file inventory before adding. DVC add must not scoop ignored working art into Drive. Keep existing Git ignore for originals and ensure DVC-generated ignore rules/pointers are tracked. Future text/metadata must live outside DVC targets or trigger a narrower approved classification.

`pubspec.yaml` explicitly registers nine mining image subdirectories plus all eleven audio files and the fonts. Preserve every entry, resource name and path; do not add pointers to the bundle. DVC directory tracking saves pointer churn, not one remote object per directory. Cache and workspace can each hold asset copies; current size is small relative to usual runner headroom, but measure real usage.

No `.dvc/`, `.dvcignore`, `.gitattributes` or `.lfsconfig` in current tree. This does **not** prove no historical LFS. Current GitHub open PR listing was empty; many old branch refs still exist, including city-era and mining work. Phase 0 must enumerate all refs and local work/stashes; phase 4 must reconcile active branches, archive/delete obsolete ones only with authorization, and retain verified backups. Tag listing via the available connector was unavailable. Full-history sizes, LFS inventory, deleted path sizes, OIDs and tag inventory are implementation gates, not claimed results.

## DVC configuration and ownership

Commit `requirements-dvc.txt` with exact tested DVC and dvc-gdrive pins; use Python 3.12 and uv to provision an isolated environment on developer and CI machines. Validate dependency resolution on Ubuntu and macOS before freezing pins. Commit `.dvc/config` with default remote `gdrive_storage` at actual provisioned folder ID, jobs=4, acknowledge abuse per portfolio plan, and copy cache type for portability; autostage as specified in the source plan. Commit `assets/images.dvc` and `assets/audio.dvc` with actual hashes generated by DVC, never fabricated. Do not commit auth overrides, keys, cache or restored binaries. No R2 implementation, pipeline, custom asset wrapper or runtime changes.

Local writers use Desktop OAuth with local config; Personal Drive service accounts are for reads only. CI uses a Viewer service account and `GDRIVE_CREDENTIALS_DATA` only in the fallback step; never push from CI. Actual folder, OAuth setup and read-only key are prerequisites; don't assume they exist or use a shared root. The repo is public: do not store unrelated or private data in its DVC cache; only previously public game assets are in scope. Fork PRs cannot receive the secret; allow credential-free warm-cache restoration, and if incomplete fail with an actionable maintainer/branch instruction. Never use pull_request_target to execute untrusted PR code with credentials.

## CI design (uv, no pip)

Existing workflows:
- `.github/workflows/flutter_ci.yml`, Ubuntu build job, Flutter 3.47.4, Java 17, pub get, doctor, analyze, format, test with coverage, Codecov, debug APK, web build, artifact upload.
- `.github/workflows/flutter_tests.yml`, Android (Ubuntu) and iOS (macOS) mobile-tests matrix plus Ubuntu Chrome web-tests, same Flutter pin, iOS simulator debug build.
- Both already run on main pushes and PRs targeting main. Preserve those triggers, required checks, Codecov, artifact names/paths and platform matrix. Add workflow/ref concurrency (cancel superseded non-main runs, never cancel main for this reason).

One small reusable composite action `.github/actions/restore-dvc-assets/action.yml` holds the identical setup/cache/restore logic used immediately after checkout and before pub get by each asset-dependent job. Do not create a separate asset artifact service or duplicate YAML four times. Keep existing job topology unless necessary to isolate pure format lint; run pure formatting/code-only steps without requiring restored assets. Flutter's pubspec refers to asset paths, so analyze and full Flutter tests are not assumed asset-independent; preserve their gates after restoration. Verify whether any existing code-only job truly can run without assets before splitting, and do not add fake test partitions or change required check names solely for this migration.

Composite steps (Linux/macOS, bash):
1. Set up uv with a pinned supported setup-uv action; `uv venv --python 3.12 "$RUNNER_TEMP/dvc-venv"`, `uv pip install --python "$RUNNER_TEMP/dvc-venv/bin/python" -r requirements-dvc.txt`; export the venv bin via GITHUB_PATH. This uses uv's installer, not the pip executable or python -m pip.
2. Restore only `.dvc/cache` via actions/cache/restore@v4. Key `dvc-cache-v1-<runner.os>-<runner.arch>-<hash of **/*.dvc, .dvc/config, requirements-dvc.txt and .dvcignore>`, restore prefix for same OS/arch. OS/arch separation avoids cross-platform archive/version incompatibility; same Linux jobs share the key. No Git SHA and no workspace cache.
3. Run `dvc checkout` then parse `dvc status --json` and require exactly `{}`, with no Drive credential environment/config. Failed checkout or non-clean status triggers fallback. This is safe only on fresh CI workspaces.
4. Fallback alone receives the secret (via a composite input mapped into that step's env); fail clearly if it is unavailable. Configure service-account mode with `dvc remote modify --local gdrive_storage gdrive_use_service_account true`; `dvc pull -j 4`; require clean JSON status and complete asset paths after pull. Never log key data. Use a single cleanup step with always() if local auth configuration was created; never cache auth.
5. For any non-exact hit, `dvc gc -w -f` (local-only), then actions/cache/save@v4 immediately, before Flutter commands. Concurrent jobs can race to seed the same immutable cache; a benign already-exists race must not mask real restore failures. Different workflows may independently pull on the first cold run; measure actual calls before adding coordination. For an exact-key but corrupt cache, restore correctly via fallback, report the bad entry for explicit deletion/reseed (immutable caches cannot be overwritten), never claim a warm success.
6. Proceed with existing Flutter checks and builds. On any restore or validation failure, fail rather than silently ship fallback imagery or empty assets.

Keep one requirements file, no pip bootstrap or duplicate package pins. Verify cold/warm behavior per OS and actual main cache scope, not just within a PR. PR caches do not seed main; main push workflow populates shared baseline. No custom automated cache cleanup. Track time, size, API consumption and runner free disk, including APK/iOS build artifacts. A new pointer may invalidate exact cache but reuse old objects through prefix restore. No remote GC.

## Local and agent onboarding

`AGENTS.md` is mode 120000, a relative symlink to `CLAUDE.md`. Edit CLAUDE.md, preserve link, and add a concise README bootstrap link. Existing `.cursor/install.sh` installs Flutter and runs pub get; `.cursor/environment.json` launches web-server. Make cloud bootstrap clearly require pre-restored assets (or restore via configured trusted auth on a clean checkout only) and fail early with bootstrap guidance rather than start a broken app. No embedded credentials, forced restore or unattended OAuth; never require cloud agents to use a personal writer secret. Document explicit local uv setup and DVC status/pull/add/push commands.

Clean clone: install pinned tooling, configure auth locally, dvc pull, verify status, Flutter pub get/run. Existing workspace: inspect dvc status before restoring; preserve intentional edits, dvc add the affected target, dvc push before Git push of pointers. Never automatically run dvc checkout -f, overwrite pending assets or run remote GC. Local-only GC is allowed. Browser/chat agents with GitHub-only access see metadata, not asset bytes; use approved Drive access or a hydrated checkout when necessary.

## Verification and rollout

Reuse `test/mining/presentation/mining_visuals_test.dart` (rootBundle), `visual_parity_golden_test.dart` (Linux x64 pinned SDK), `test/game/audio_manager_test.dart`, `test/game/background_music_player_test.dart` and `test/integration/merge_mining_journey_test.dart` (both 2h and 6h cadences, Io mastery and relaunch). These are additional to a live browser MCP smoke on the built web app. Native builds remain existing CI gates, but no separate native manual/E2E acceptance for a platform-neutral change. Keep screenshots outside the repo and compare same viewport, deterministic seed, loaded fonts/assets and animation state pre/post. No golden updates or visual redesign. Check actual audio decode and playback, not only fake-player unit tests. See implementation plan for automated acceptance, two backups, history rewrite and rollback.

Pre-migration commits become non-buildable after approved rewrite; immutable recovery point 1 preserves that history and any historical LFS payloads. Post-migration commits remain reproducible through Git pointers and retained DVC objects. No automatic cloud GC. R2 is future documentation-only per portfolio plan; if needed fetch/push all post-migration revisions and verify intermediate revisions before retiring Drive. Keep GitHub PR refs/server GC caveat distinct from measured fresh-clone savings.
