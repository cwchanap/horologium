# HPA-1241 — Task 2 precision blocker

The per-site `accrualRemainders` option below was approved and solved the
binary64 collision. The active contract is in
[the design specification](2026-11-26-hpa-1241-mine-exhaustion-design.md).
The separate size-budget blocker is open.

Section 4 requires partition-equivalent accrual and exact checkpoint
round-trips. The original §3 stored each working mine's remaining HP and the
site's cargo as single binary64 values, without a work origin or residual.
The following valid inputs showed why that representation failed even with
exact kernel arithmetic.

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

## Open: a pre-parse size budget is not closed under exact accrual

Use three T1 rigs on separate Landing Basin deposits at Extraction and
Logistics 0: A and B each have max HP 123,000 (12,300 seconds of work at
10 HP/s); C is unlimited. Total capacity is 10,800; production is 1.5/s
with all three rigs, then 1/s with one dry. This is reachable from a fresh
save with ordinary deploy, spawn and sell actions. Work A alone for 7,200
seconds and sell, then work it 2,099 more seconds and sell. Staff B and C.
The cargo is zero and A has `x = 3001` seconds of work left; B is full.

1. The partial mine depletes after `x` seconds. The other two rigs fill cargo
   at `t = x + (10800 - 1.5x) = 10800 - x/2` seconds. For `3000 < x <= 3001`,
   fill is before the dry mine's refill (just after 10,200 seconds and no
   later than 10,201 seconds). The surviving finite mine has
   `12300 - t = 1500 + x/2` seconds of work left.
2. Sell at exactly 10,300 seconds, after the first mine has refilled while
   storage was full. Sale clears cargo, not the surviving mine's exact HP.
   The initial situation repeats with A/B exchanged.

After `n` cycles the working remainder is `3000 + 2^-n` seconds, or
`30000 + 10/2^n` HP. Once projected HP is 30,000, the required reduced
remainder is `5/2^(n-1)`; its decimal denominator grows with every sale,
not with checkpoint frequency. The controller regression performs 1,200
sales and reloads the 361-digit denominator exactly. At 10,200 seconds
into the next cycle, the partial mine is dry; its deadline is one
microsecond later. Rounding away the remainder would instead mark the
mine already full at that instant. The bound cannot be justified by the
24-hour accrual cap: every sale here is less than three hours apart.

There is also no parser/writer closure for a digit cap under the existing
validation of physically valid inputs. Seed the same two finite mines
after a sale with A at `30000 + 1/D` HP (projection 30,000) and B full.
For any proposed digit cap big enough to encode that positive perturbation,
choose an odd `D` at the last allowed string length, large enough that
`2D` gains a digit. The same legal transition produces `1/(2D)`, reduced,
in B. The writer would have to emit a save its reader rejects, refuse to
persist a normal transition, or change authoritative HP. Starting from a
fresh save alone already needs roughly 0.301 denominator digits per sale;
even a 10,000-digit cap (already expensive to process) is exceeded in
about 11 years of this cadence. The platform's finite calendar does not
give a practical size bound, and does not bound valid foreign inputs at all.

The existing parser therefore remains unbounded. Closing the issue needs
an explicit contract decision, not a reader-only limit:

- Specify a bounded economy rule that controls fractional work at events
  and explicitly defines the resulting HP/refill behavior. Prove the
  writer bound across all permitted transitions before enforcing it on reads.
- Keep exact histories and relax the hard resource bound. A different
  exact encoding or background execution can improve typical costs, but
  neither supplies a hard bound for all currently valid rationals.
