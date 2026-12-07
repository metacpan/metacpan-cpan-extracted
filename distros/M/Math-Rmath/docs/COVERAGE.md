# Public API and regression coverage

**Author:** Dr Suman Khanal

This inventory describes implemented public APIs, not every internal XS symbol.
The registry currently has **113 numerical function names and 130 dispatch
specifications** (variants share names). Together with helpers/constants there
are 140 importable names, plus qualified-only `sort` and `include_dir`.
`Rmath` is a function-import compatibility namespace, not a second RNG class.
Lifecycle hooks, `_private` routines, and generated overload plumbing are not
user-callable contracts.

## What the automatic tests prove

* `t/08-xs-boundary.t` covers magical/tied conversion and error propagation,
  malformed native containers/arity in subprocesses, empty preflights, RNG
  requirements, fixed state snapshots and object retention across FETCH.
  Expanded `t/94-vendor-tool.t` rejects portable hostile selected paths before
  output creation. See XS_BOUNDARY_REMEDIATION for confirmed versus suspected risks.
* `t/07-contributor-examples.t` runs examples/NUMERICAL_CONTRIBUTIONS.pl so the
  worked contribution guide's seeded multinomial, boundary and reduction
  assertions remain executable with the built distribution.
* The multinomial additions in `t/30-distributions.t` exercise the production
  normalization helper with native and double-only accumulator probes;
  `t/60-r-reference.t` compares ordinary values and final seeded states to R.
* The remainder/log-sum additions in `t/97-boundary-review.t` use exact binary
  identities, narrowly bounded decimal endpoints, scale-aware log-sum bounds
  and explicit NA/NaN/Inf contracts. Each CI job reports its actual C floating
  formats with maint/fp-format.pl; a configured job is not a recorded pass.

* `t/06-maintenance.t` exercises documentation idempotence/drift checks,
  no-write release previews, invalid versions/dates/notes/templates, safe
  history retention, major releases, CRLF inputs and both workflow layouts
  in isolated fixtures. It does not publish or alter the real version.

* `t/05-release.t` checks CPAN metadata, prerequisites, distribution version,
  author/license, dated Changes, current version prose and module POD syntax.

* `t/99-portable-reductions.t` covers DBL_MAX/constant means, overflowing partial
  sums with finite answers, cancellation down to the smallest subnormal, safe
  median midpoints, extreme SD/variance, and NA/NaN/infinity contracts.
  The separate maint/reduction-probe.c can be compiled with narrow long double
  to verify these helpers without relying on the host's extended exponent range.

* `t/97-boundary-review.t` reproduces tiny-step sign underflow, vector
  interpolation with surrounding/Unicode text, whole-call composite callback
  snapshots, zero-output cross-parameter validation, and all four wide-interval
  uniform modes against analytical/scaled references.
* `t/98-native-consumer.t` compiles a separate XS consumer using the public
  Native.h, verifies exact pointer borrowing, non-byte-aligned NA/NaN masks,
  visible source mutation, retained owner lifetime, release, and empty borrows.
  It also compiles with PERL_NO_GET_CONTEXT to exercise explicit interpreter context.

* `t/91-public-api.t` iterates **every registry specification**, so central,
  noncentral, and negative-binomial `mu` paths are not conflated. Every entry
  gets normal/type/length tests, unknown and duplicate-option tests where
  applicable, and explicit documentation-name checks.
* Every deterministic entry gets free-function/method equivalence, empty input,
  NA versus NaN propagation, scalar recycling, output identity/value checks,
  invalid output length, and rejected nonnumeric input. Every distribution
  entry also gets a rejected family-specific named parameter.
* Every `d*` gets a density/log-density consistency check; every `p*` gets
  lower/upper-tail and log consistency; every `q*` gets endpoint, out-of-range,
  and log-probability checks.
* Every registered `r*` gets seeded replay, zero count/no consumption, rejected
  negative/fractional/missing/infinite/NaN counts, output reuse, wrong output
  length, and NA-parameter propagation/no consumption.
* `t/92-api-edges.t` has independent analytical special-function fixtures,
  summary/free-method contracts, constructor/conversion/filter/sort boundaries,
  all seven built-in RNG kinds, callback failures, and multinomial edge cases.
* `t/93-usage-examples.t` executes **every fenced Perl block** in USAGE in a
  separate interpreter, plus complete function-call examples in tutorial
  tables. The troubleshooting table intentionally contains failing calls and
  pseudocode fragments; those are excluded from table execution, not silently
  treated as working examples. Expected failures elsewhere are wrapped in
  executable assertions.
* `t/94-vendor-tool.t` verifies staging/checksum/selection/refusal behavior on
  synthetic archives, including selected symlink rejection.
* `t/95-api-inventory.t` checks that every public vector/RNG method appears in
  this inventory and both guides, and that the method list does not drift.

Consistency checks alone do not prove mathematical correctness. Independent
known values, analytical limits, seeded fixtures, and direct R comparisons
provide separate oracles. No finite suite establishes all possible double
inputs, all allocation failures, statistical quality of arbitrary callbacks,
or every compiler's floating-point behavior.

## Registered function inventory

Each non-random name also exists as a MathVector method with its first numeric
argument as the receiver. Random functions are free functions only.
Detailed parameters/defaults are in [API: distributions](API.md#distribution-functions);
complete call examples are in [USAGE](../USAGE.md).

| Family | Every implemented name | Numerical/reference and regression tests |
| --- | --- | --- |
| Normal | `dnorm`, `pnorm`, `qnorm`, `rnorm` | `00-load`, `30-distributions`, `40-rng`, `60-r-reference`, `70-adversarial`, `91-public-api` |
| Uniform | `dunif`, `punif`, `qunif`, `runif` | `40-rng`, `60-r-reference`, `90-current-review`, `91-public-api` |
| Gamma | `dgamma`, `pgamma`, `qgamma`, `rgamma` | `30-distributions`, `60-r-reference`, `91-public-api`; scale/rate alias |
| Beta | `dbeta`, `pbeta`, `qbeta`, `rbeta` | `60-r-reference`, `91-public-api`; central and `ncp` |
| Lognormal | `dlnorm`, `plnorm`, `qlnorm`, `rlnorm` | `60-r-reference`, `91-public-api` |
| Chi-squared | `dchisq`, `pchisq`, `qchisq`, `rchisq` | `60-r-reference`, `91-public-api`; central and `ncp` |
| F | `df`, `pf`, `qf`, `rf` | `60-r-reference`, `91-public-api`; central and `ncp` |
| Student t | `dt`, `pt`, `qt`, `rt` | `60-r-reference`, `91-public-api`; central and `ncp` |
| Binomial | `dbinom`, `pbinom`, `qbinom`, `rbinom` | `60-r-reference`, `91-public-api` |
| Cauchy | `dcauchy`, `pcauchy`, `qcauchy`, `rcauchy` | `60-r-reference`, `91-public-api` |
| Exponential | `dexp`, `pexp`, `qexp`, `rexp` | `30-distributions`, `60-r-reference`, `91-public-api`; R rate convention |
| Geometric | `dgeom`, `pgeom`, `qgeom`, `rgeom` | `60-r-reference`, `91-public-api`; failures before first success |
| Hypergeometric | `dhyper`, `phyper`, `qhyper`, `rhyper` | `60-r-reference`, `70-adversarial`, `91-public-api`; integer/cross-parameter guards |
| Negative binomial | `dnbinom`, `pnbinom`, `qnbinom`, `rnbinom` | `60-r-reference`, `91-public-api`; both `prob` and `mu` |
| Poisson | `dpois`, `ppois`, `qpois`, `rpois` | `60-r-reference`, `91-public-api`; large lambda/tails |
| Weibull | `dweibull`, `pweibull`, `qweibull`, `rweibull` | `60-r-reference`, `91-public-api` |
| Logistic | `dlogis`, `plogis`, `qlogis`, `rlogis` | `60-r-reference`, `91-public-api` |
| Rank sum | `dwilcox`, `pwilcox`, `qwilcox`, `rwilcox` | `60-r-reference`, `70-adversarial`, `90-current-review`, `91-public-api`; cache dimension changes |
| Signed rank | `dsignrank`, `psignrank`, `qsignrank`, `rsignrank` | `60-r-reference`, `70-adversarial`, `91-public-api`; integer/cache bounds |
| Studentized range | `ptukey`, `qtukey` | `60-r-reference`, `91-public-api`; no density/random API |
| Gamma derivatives | `gamma`, `lgamma`, `digamma`, `trigamma`, `psigamma` | `60-r-reference`, `90-current-review`, `91-public-api`, `92-api-edges` |
| Beta/coefficient | `beta`, `lbeta`, `choose`, `lchoose` | `60-r-reference`, `91-public-api`, `92-api-edges` |
| Bessel | `besselI`, `besselJ`, `besselK`, `besselY` | `60-r-reference`, `91-public-api`, `92-api-edges`; scaled I/K |
| Rounding | `round`, `signif`, `trunc`, `floor`, `ceiling`, `sign` | `60-r-reference` (round/signif), `91-public-api`, `92-api-edges` |
| Pi trigonometry | `sinpi`, `cospi`, `tanpi` | `91-public-api`, `92-api-edges`; tangent pole |
| Stable transforms | `log1pmx`, `log1pexp`, `log1mexp`, `lgamma1p`, `log1p`, `expm1`, `pow1p` | `60-r-reference` (small log1pmx), `91-public-api`, `92-api-edges` |
| Log-domain binary | `logspace_add`, `logspace_sub` | `91-public-api`, `92-api-edges` |
| Elementary | `abs`, `sqrt`, `exp`, `log` | `30-distributions`, `91-public-api`, `92-api-edges`; optional imports/overloads |

Noncentral `rbeta`, `rf`, and `rt` are composite vector algorithms rather than
registry `r*` variant entries. They have explicit reference cases in
`60-r-reference`, additional empty/count/parameter tests in `95-api-inventory`,
and examples in USAGE. They are reproducible for a fixed binding call sequence,
but **do not promise R's exact element-by-element random consumption**.

## Helpers and vector-only methods

All test names below refer to `t/NAME.t`. The API guide and USAGE sections
"Vectors, statistics, and special functions" and "Edge cases and intentional R
differences" document these contracts.

| Public function / method | Normal and edge regression locations |
| --- | --- |
| `mv`, `MathVector->from` | `00-load`, `10-vectors`, `92-api-edges`; concatenation, copy, empty, bad type, NA |
| `MathVector->zeros` | `10-vectors`, `92-api-edges`; zero/nonzero allocation, rejected negative count |
| `seq` | `70-adversarial`, `90-current-review`, `92-api-edges`; zero/one length, aliases, direction, overflow |
| `NA`, `NaN`, `Inf`, `true`, `false` | `00-load`, `10-vectors`, `92-api-edges`; missing masks, infinity, numeric constants |
| `length` | `00-load`, `10-vectors`, `92-api-edges`; ordinary integer, empty |
| `copy` | `10-vectors`, `92-api-edges`; independent mutation, copied RNG tested separately |
| `to_arrayref` | `00-load`, `10-vectors`, `92-api-edges`; empty/NA and copy boundary |
| `to_list` | `92-api-edges`, `93-usage-examples`; explicit list and empty list |
| `to_scalar` | `10-vectors`, `92-api-edges`; singleton/NA, rejects zero/multiple elements |
| `at` | `10-vectors`, `70-adversarial`, `92-api-edges`; negative, missing, fractional/out of bounds |
| `slice` | `10-vectors`, `70-adversarial`, `92-api-edges`; gathered/view/negative/empty/stride/huge indices |
| `set` | `10-vectors`, `30-distributions`, `92-api-edges`; aliased RHS and preflight validation |
| `where` | `10-vectors`, `92-api-edges`; NA mask, exact recycling, incompatible mask |
| `select` (free and method) | `10-vectors`, `92-api-edges`; normal/empty/no matches/bad callback/exception |
| `select_map` | `92-api-edges`; mapping, NA output, empty, bad callback/exception |
| `is_na` | `10-vectors`, `91-public-api`; NA and NaN both missing |
| `is_nan` | `10-vectors`, `91-public-api`; excludes NA |
| `inplace` | `10-vectors`, `92-api-edges`; identity and shared-storage rejection |
| `not_inplace` | `92-api-edges`, `93-usage-examples`; identity and nonmutation restored |
| `as_native`, `include_dir` | `10-vectors`, `92-api-edges`; owning descriptor, buffer offsets, installed header |
| `sum` (free and method) | `20-statistics`, `92-api-edges`; normal/empty/missing/flags |
| `mean` (free and method) | `20-statistics`, `92-api-edges`; normal/empty/missing/flags |
| `min` (free and method) | `20-statistics`, `92-api-edges`; normal/empty/missing/flags |
| `max` (free and method) | `20-statistics`, `92-api-edges`; normal/empty/missing/flags |
| `median` (free and method) | `20-statistics`, `60-r-reference`, `92-api-edges`; odd/even/empty/missing/subnormal |
| `var` (free and method) | `20-statistics`, `90-current-review`, `92-api-edges`; sample denominator, insufficient/offset |
| `sd` (free and method) | `20-statistics`, `60-r-reference`, `90-current-review`, `92-api-edges`; extreme range |
| `logspace_sum` (free and method) | `20-statistics`, `92-api-edges`; empty, infinite, stable large values |
| `quantile` (free and method) | `20-statistics`, `70-adversarial`, `92-api-edges`; type 7, empty/missing/invalid probabilities |
| `quantiles` (free and method) | `20-statistics`, `92-api-edges`; alias, same boundaries |
| `IQR` (free and method) | `20-statistics`, `92-api-edges`; NA/removal/empty/type |
| `sort` (qualified free and method) | `20-statistics`, `92-api-edges`; values, stability, missing placement, flags |
| `argsort` (free and method) | `20-statistics`, `92-api-edges`; zero-based positions, ties/empty/missing |
| `order` (free and method) | `20-statistics`, `92-api-edges`; same permutation as argsort, direct slice use |

Operators `+ - * / ** %`, reversed scalar operands, unary minus, comparisons
`< <= > >= == !=`, masks `& |`, scalar conversion, preview stringification,
and ambiguous vector truth are covered by `10-vectors`, `20-statistics`,
`30-distributions`, `60-r-reference`, `70-adversarial`, and USAGE execution.
Overloaded scalar built-ins are covered without importing replacements.
See API for NA power identities and three-valued masks.

## RNG public inventory

RNG methods use **only** `Math::Rmath::RNG`; loading Math::Rmath loads it.
API "Random-number generators" and USAGE's seed/state/stream/callback sections
give full call forms.

| Public operation | Regression locations / boundaries |
| --- | --- |
| `new` | `40-rng`, `92-api-edges`; all seven kinds, scalar/full seed, unknown kind, missing callback |
| `kind` | `92-api-edges`; every built-in kind |
| `set_seed` (method and free) | `40-rng`, `60-r-reference`, `92-api-edges`; repeatability, signed limits, fraction rejection |
| `state` (getter/setter) | `40-rng`, `60-r-reference`, `92-api-edges`; round trip, length/header/zero-state rejection |
| `copy` | `40-rng`, `92-api-edges`; replay and independence; callback clone unsupported |
| `supports` | `40-rng`, `92-api-edges`; state/streams/substreams and unknown capability |
| `normal_kind` | `96-normal-algorithms`, `60-r-reference`; all five built-ins, normal callbacks, scoped changes, per-object isolation |
| `checkpoint` | `96-normal-algorithms`; full Box-Muller cache, exact continuation/copy, atomic validation, callback rejection |
| `next_stream` | `40-rng`, `60-r-reference`, `92-api-edges`; exact CMRG jump, non-CMRG rejection |
| `next_substream` | `40-rng`, `60-r-reference`, `92-api-edges`; exact jump, unsupported-kind rejection |
| `RNGkind` | `40-rng`, `60-r-reference`, `92-api-edges`; getter/switch/state preservation/unknown name |
| `Random_seed` | `40-rng`, `92-api-edges`; functional save/restore and return context |
| `nextRNGStream` | `40-rng`, `60-r-reference`, `92-api-edges`; supplied state, source unchanged |
| `nextRNGSubStream` | `40-rng`, `60-r-reference`, `92-api-edges`; supplied state, source unchanged |
| `rmultinom` | `30-distributions`, `60-r-reference`, `92-api-edges`; flat draws, sum invariant, normalized/invalid weights, zero/one category |

Concurrency: `80-threads` exercises independent interpreter-local RNG contexts;
callback mutation/reentrancy/errors are in `40-rng`, `70-adversarial`, and
`90-current-review`. These are not a guarantee that native objects can be
shared across interpreters.

## Release and provenance checks

`01-vendored-release` verifies the pinned source identity/generated version
headers. `90-current-review` checks archive traversal/link/type rejection.
`94-vendor-tool` checks the reproducible staging tool. `maint/ci.pl --dist`
builds the actual archive, rebuilds/tests its extracted contents, installs to an
isolated temporary prefix, and loads the installed XS extension and Native.h.

Direct R comparisons are opt-in with `RMATH_RSCRIPT`; no R dependency is
silently installed. R itself has known mixed-size Wilcoxon and extreme-SD
limitations, so comparisons use scalar/scaled references and analytical
fixtures where documented. Linux is locally exercised; configured Windows
and macOS jobs are not evidence of passed runs. See [RELEASING](RELEASING.md)
and [VENDORING](VENDORING.md) for reproducible commands.
