# Horologium — DVC asset migration design

- Date: 2026-12-11; revised 2026-12-12 after [design review](https://github.com/cwchanap/horologium/pull/63#pullrequestreview-6315169685)
- Status: Draft; conditional go/no-go, implementation not started
- Reviewed baseline: `main` at `ecbdb182455fd1de2ecd63ea68a094ba4ce0ac6f`
- Source: Game Repo Slimming & DVC Migration Plan v2 (Agent Handoff), revised 2026-12-09; CI uses uv instead of pip.
- Companion: [implementation plan](../plans/2026-12-11-dvc-asset-migration.md)

## Decision: conditional DVC migration, not an assumed win

The problem is accumulating binary history in full Git clones and retaining future asset revisions outside Git, not reducing shallow CI download bytes. All four CI job instances already use checkout@v4 at default depth 1; DVC relocates roughly the same current payload to cache/Drive and adds tool startup. A developer's fully hydrated working tree will still contain the original assets (and a local DVC cache). No claim of faster CI, reduced total disk use, or savings before a rewrite.

The review reports a local all-ref audit: 130.4 MiB pack, 125.8 MiB on-disk blobs; these are reviewer measurements, not independently rerun by the planning agent. Current GitHub tree independently confirms 63,328,315 logical bytes, with 54,597,075 bytes in runtime images/audio; API repository size 130,005 KiB is not a fresh-clone measurement.

| Historical contributor | Reviewer-reported size | Implication |
| --- | ---: | --- |
| assets/images/ | 67.0 MiB | includes current and superseded art |
| test/mining/presentation/goldens/ | 32.2 MiB | 76 superseded blobs (~28.8 MiB); preserve all post-migration baselines |
| output/ui-comparison/ | 15.0 MiB | ignored generated comparison output, priority cleanup |
| assets/audio/ | 7.4 MiB | includes deleted background.mp3 (~5.6 MiB) |
| retired city-era roots | 0.34 MiB | small; not the main source of growth |

Reviewer estimates 30.7 MiB in paths absent from HEAD and ~26.1 MiB in superseded image/audio revisions. These overlap other categories; do not sum estimates or promise a specific final pack size. Superseded goldens grow independently of runtime art.

**Alternatives:** (A) Git-only cleanup of approved historical generated/dead assets, with no new credentials or CI/toolchain; this is the lower-cost option and the default if DVC fails the gate. Deleted-at-HEAD does not mean unused in historical commits; such cleanup can break old builds too. (B) DVC for live image/audio assets plus the same approved history cleanup, which gives a smaller full Git clone and prevents future art/audio Git growth, but requires hydration. (C) Git LFS would reuse existing GitHub auth but conflicts with the portfolio's metered-bandwidth/storage avoidance goal; do not introduce it here.

**Proposed phase-0 go/no-go criteria** (reviewable planning defaults, not measurements or a user-approved SLA):
- On a disposable full clone, simulate cleanup-only and DVC history stripping against the same retained refs, with the same approved historical-golden policy. Compare resulting packed sizes and actual fresh clone sizes. Proceed only if DVC is projected to save at least 30 MiB **and** 30% more Git pack bytes relative to cleanup-only. Benchmark full clone and asset-ready checkout time separately, including DVC cache footprint.
- Use existing portfolio pilot results or a bounded scratch pilot (no production rewrite) to check added time from checkout through asset-ready state on the same runner/sandbox, median of three representative runs: at most 30s added warm and 90s added cold versus current Git checkout. Report actual timings; no zero-cost assumption. No new paid storage subscription, and successful warm runs must make zero Drive calls.
- Every routinely used build-capable agent environment must have working noninteractive read-only hydration (or an explicitly supplied hydrated checkout) and run its normal Flutter gates. At minimum verify Cursor's actual bootstrap, plus the other actively used agent environments identified in phase 0; a plan to fail early is not successful onboarding. No writer credentials distributed to agents.
- If the pilot or any of these gates fails, stop the DVC implementation; recommend Git-only cleanup for separate scope review rather than silently substituting a destructive rewrite. Reopen DVC when the cleaned full-clone pack reaches ~200 MiB or asset churn/portfolio evidence changes the economics. This threshold is a proposed review default, not a promised requirement.

The user requested a DVC migration plan based on the portfolio plan, so keep the conditional DVC design on this draft instead of unilaterally cancelling the migration. No implementation/merge if the gate fails; no destructive action is authorized by this document.

## Asset classification and preservation

| Path | Count / bytes at baseline | Treatment |
| --- | ---: | --- |
| assets/images/ | 106 PNG / 52,185,161 | DVC directory target; 94 distinct Git blobs |
| assets/audio/ | 10 WAV + 1 MP3 / 2,411,914 | DVC directory target; 11 distinct blobs |
| assets/fonts/ | 4 TTF + 2 licences / 118,380 | Git |
| test/mining/presentation/goldens/ | 9 PNG / 4,099,738 | Git, independent current and future visual regression oracle |
| test/fonts/ | 7 files / 118,927 | Git |
| android/, ios/, web/, lib/, test sources, pubspec, docs/config | text/small icons/test inputs | Git, unchanged except migration wiring/docs |
| assets/**/original, working source art, build/, .dart_tool/, coverage, output/ | ignored/local/generated | exclude both; preserve local-only sources externally |
| historical output/ui-comparison/, assets/audio/background.mp3, retired node strips and landing_basin/ art, city-era building/resource/background | reviewer evidence + HPA-184 | audit exact historical binary/generated paths, not a blanket extension rule |
| superseded historical golden blobs | review reports 76 / 28.8 MiB | optional approved OID-based strip of **pre-migration-only** obsolete blobs; never remove any golden reachable from any retained post-migration revision |

117 runtime binary files (~52.1 MiB logical, 86.2% of current tracked logical bytes), 105 distinct Git blobs. Two directory targets reduce pointer churn, not Drive object count. No blanket assets/ or *.png filter. All nine image subdirectory manifest entries, eleven audio entries, font paths and runtime resource names remain unchanged. Flutter bundles bytes; no loader, registry, runtime network, new art/SFX or gameplay change. Keep local originals outside targets during migration and explicitly DVC-ignore them; compare exact file set before add.

Full-history audit is still an execution task. Review reports no .gitattributes/.lfsconfig history; the tree at main confirms no current LFS config. Perform the portfolio's one-time full-ref LFS marker and pointer check, then skip LFS work when confirmed negative. Unexpected historical LFS stops for backup/materialization per source plan, not a second LFS subsystem. Recheck refs/tags and open PRs; reviewer reports 64 branches and no other open PRs when measured, but no branch may be assumed disposable. Tag inventory not verified by connector.

## Tooling, authentication and agent bootstrap

Keep one `requirements-dvc.txt` with exact tested DVC and dvc-gdrive pins, as required by portfolio plan. Use Python 3.12 and uv; simplify away the per-job persistent venv/GITHUB_PATH plumbing: `uv run --no-project --python 3.12 --with-requirements requirements-dvc.txt dvc <command>`. Same pins for dev/CI/agents; verify Linux/macOS resolution, no pip executable. See [uv CLI reference](https://docs.astral.sh/uv/reference/cli/#uv-run). Commit actual pointers, .dvc/config with default gdrive_storage, jobs=4, acknowledge abuse, cache.type copy and core.autostage true. Actual Drive folder/OAuth/Viewer key are prerequisites; no secrets, auth overrides or restored bytes committed.

Local writer uses Desktop OAuth with local config; read-only CI/agent sandboxes use Viewer service-account access to the dedicated project folder (same permission boundary as CI; supply via trusted provider secret storage, not Git). A shared key is not required if separate Viewer credentials are already available. Do not grant agents a writer key or expose unrelated private Drive assets. Fork PRs with no secret may use a complete cache; otherwise fail loudly, no special fork infrastructure or pull_request_target.

Adopt the review's reuse proposal narrowly: one small clean-checkout bootstrap `tool/restore_assets.sh`, not a general-purpose DVC wrapper or asset service. This is a deliberate exception to the portfolio's no-custom-wrapper default to avoid duplicating CI/agent hydration.
- `cache` mode: invoke the pinned uv DVC checkout and require parsed status JSON equals {}; never receive Drive credentials.
- `viewer` mode: only on a clean disposable checkout or immediately after its failed cache restore; require GDRIVE_CREDENTIALS_DATA, configure service-account mode locally, pull -j 4, assert clean status, clean up temporary local auth settings. Do not overwrite pre-existing local auth or use forced checkout; fail if missing secret or pull/validation fails.
- Existing `.cursor/install.sh` must invoke this bootstrap before pub get and `.cursor/environment.json` web-server launch. On a rerun with existing assets, verify status first; clean workspace needs no restore, modified/ambiguous workspace fails without overwriting. Only a known fresh checkout may try cache then Viewer fallback. Scope credential exposure to the Viewer invocation; never log it. Other active agent sandboxes use the same bootstrap in their trusted environment.
- README links to the canonical CLAUDE.md instructions; local developers use standard DVC commands via the same uv invocation, not a script that auto-restores over local edits. AGENTS.md is the symlink to CLAUDE.md (mode 120000); update target only. Inspect status before restore in an active workspace; preserve intentional changes, dvc add then dvc push before Git push. No forced checkout or remote GC.

## CI design (uv, no pip)

Keep `.github/workflows/flutter_ci.yml` and `.github/workflows/flutter_tests.yml` and their existing jobs, triggers, Codecov, Flutter 3.47.4, Java 17, build artifacts, platform matrix and check names. Reviewer reproduced that missing assets cause analyze to fail (20 warnings) and even the fake-player audio test fails bundling; current Flutter gates are asset-dependent. Do not split the suite into artificial code-only jobs. Format itself is code-only; no additional job or concurrency change solely for this migration. Existing main-push triggers seed main cache.

Use standard setup-uv/cache steps in the three job definitions (one is a two-platform matrix), all calling the shared bootstrap; no separate composite action, persistent venv or duplicate restore implementations. Restore before pub get/test/build. Keep portfolio's small explicit cache contract:
1. actions/cache/restore@v4 on .dvc/cache; versioned key dvc-cache-v1-<runner.os>-<runner.arch>-<hash of **/*.dvc, .dvc/config, requirements-dvc.txt, .dvcignore>; same-platform prefix. No commit SHA or workspace.
2. Attempt cache bootstrap even on prefix hit; only a real checkout and clean JSON status establish a warm restore. Pass no credentials in this step.
3. On unsuccessful checkout/status, call Viewer bootstrap with the secret only here. Do not cache keys/config.local. A missing or invalid secret fails with concise guidance.
4. On non-exact cache hit run local-only dvc gc -w -f (via pinned uv invocation) then actions/cache/save@v4 immediately, before Flutter gates. Keep these two simple actions because ordinary combined cache save waits for successful job completion and would discard the paid download on downstream build failure ([actions/cache documentation](https://github.com/actions/cache)). Local pruning avoids accumulating superseded prefix objects. No custom race handler, retry/recovery state machine, per-job metrics dashboard or automated cache eviction. If a damaged immutable exact cache needs deletion, use ordinary cache UI/CLI; do not invent repair tooling.
5. Run existing Flutter checks. Failure to hydrate is a hard failure, never ship fallback assets.

Keep aggregate cold/warm duration, footprint/hit rate, disk and Drive API usage once for the pilot, not additional telemetry in every job. Retain cold/warm/incremental and two-revision proof from the source plan in one small scratch exercise per relevant runner family, not a new CI matrix.

## Verification and history policy

Reuse existing rootBundle mining_visuals, Linux x64 pinned-SDK visual_parity_golden, audio_manager/background_music_player, and public-action merge_mining_journey tests; keep goldens byte-identical. Reuse baseline Git blob IDs as a convenient cross-check, but keep source-plan SHA-256 manifest and zero-pointer/file-set verification outside Git. The portfolio plan and project acceptance policy require a brief MCP browser smoke (one platform), pre/post screenshots at fixed viewport/state and actual representative audio playback; trim elaborate scenario and instrumentation, not these checks. Native builds remain existing gates, no additional native acceptance.

Only after the same implementation PR passes phases 0–3 and merges, perform separately authorized history cleanup under write freeze. Two verified external backups (pre-migration and post-merge) remain required by source plan: the first protects history/local ref decisions and the second is the default rollback. Simplify the live ref set by archiving obsolete branches/tags **after backup**, with explicit authorization and leases; if only main remains, rewrite/push main only. Do not delete unique unreviewed work or assume no tags. If other refs are intentionally retained reconcile and verify them. Strip exact approved historical paths plus optionally pre-migration-only golden OIDs, protected by the complete post-migration retained revision set, not only HEAD. No path or blob deletion of current/future Git goldens. Check exact post-merge trees and unwanted-OID unreachability; old pre-migration builds may be broken by either cleanup option, recoverable from backup 1. All post-migration revisions remain reproducible via Git + DVC; no cloud GC. Preserve R2 future-backend documentation only. GitHub PR refs/server GC may delay server-side savings independently of measured fresh clones.
