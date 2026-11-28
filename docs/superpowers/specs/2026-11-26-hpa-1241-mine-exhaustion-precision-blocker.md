# HPA-1241 — Task 2 precision blocker

The per-site `accrualRemainders` option below was approved. The active
contract is in [the design specification](2026-11-26-hpa-1241-mine-exhaustion-design.md).

Section 4 requires partition-equivalent accrual and exact checkpoint round
trips. Under §3, a checkpoint records each working mine's remaining HP and
the site's cargo as single binary64 values, without a work origin or residual.
The following valid inputs show that this representation cannot satisfy both
requirements, even if the event kernel performs all intervening arithmetic
exactly.

## Two histories, one checkpoint

Use Landing Basin with one T1 at Extraction and Logistics 0: 10 HP/s,
0.5 cargo/s, capacity 3600. Inject max HP `2^55` for its worked deposit and
set its initial HP to `X + 4`, where `X = 2^54`. Keep all other save fields
equal except starting cargo and the UTC accrual anchor. Neither the prefix
nor the continuation hits a depletion, refill or fill.

| History | Time worked before checkpoint `T` | Starting cargo | Exact HP at `T` | Saved HP at `T` | Saved cargo at `T` |
| --- | ---: | ---: | ---: | ---: | ---: |
| A | 250 ms | `1000.1` | `X + 1.5` | `X` | `1000.225` |
| B | 450 ms | `1000.0` | `X - 0.5` | `X` | `1000.225` |

The nearest binary64 neighbors of `X` are `X - 2` and `X + 4`: both HPs
round to `X` without a midpoint tie. For cargo, the exact sums of the
binary64 inputs and physical production are `8798072143137997/8796093022208`
and `40009/40`; both round to the same binary64 printed as `1000.225`.
At `T`, neither mine has a deadline or exhaustion history. The entire
canonical save, including its anchor, is identical.

Now advance both histories to `T + 350 ms`, draining another 3.5 HP. From
their respective original anchors the correct results are `X - 2` and
`X - 4`. Both are exactly representable and differ by 2 HP. After loading
at `T`, a pure kernel has identical inputs and must return the same result
for both. No shared result lies within `1e-6` HP of both direct results.
No comparison tolerance, deadline policy, refill logic, or accumulation
algorithm inside a single call can recover the missing information.

An injected-clock Flutter test reproduced this on `f96405d`: the real
repository accepted and round-tripped both initial saves, both direct
results, and both matching checkpoints exactly, without recovery. Continuing
from the loaded checkpoint returned `18014398509481980.0` for both histories,
instead of `18014398509481982.0` for A. Task 2 now exercises this case as a
regression through the real repository.

## Smallest change to request

If the current numeric fields must stay, authorize one exact-key addition
per site, e.g. `accrualRemainders`. Persist a nullable record containing the
exact residual for cargo and sparse per-deposit HP residuals, in a lossless
encoding such as reduced rational strings. A single `double` residual is
not a universal lossless encoding. The numeric fields remain projections;
the existing controller still owns actions, and the existing repository
strictly validates and round-trips the authoritative value. Retain null HP
for exact full or unlimited, zero only for dry, and the existing UTC
deadline/ceiling policy. An alternative, if the numeric field types can
change, is to replace the two numeric representations with exact values and
add no keys. The approved approach keeps the numeric fields and adds one
nullable site field.

This failure uses a max HP expressly permitted by the current finite-content
contract. All shipped sites remain unlimited.
