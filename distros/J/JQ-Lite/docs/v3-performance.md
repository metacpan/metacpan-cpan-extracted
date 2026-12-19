# Measuring v3 against v2.59 and jq 1.7

Tracking issue: [#963](https://github.com/kawamurashingo/JQ-Lite/issues/963).
These are workload-specific measurements, not a claim that v3 is universally
faster, smaller, or more memory efficient. The benchmark is development tooling;
Python and GNU time are not JQ-Lite runtime dependencies.

## Reproduce

Use Linux, Python >=3.9, Perl with the normal JQ-Lite dependencies, GNU time at
`/usr/bin/time`, and exactly jq 1.7. Use the same host for all implementations.
From a checkout containing this tooling:

```sh
git worktree add --detach ../jq-lite-v2 9b593cdc3c9b624305c0e5515978d861e41a4fa7
git worktree add --detach ../jq-lite-v3 fd2b4f608a9027e8bf783c58f1d563cd11c73201
python3 ci/test-v3-performance-baseline.py
python3 ci/v3-performance-baseline.py \
  --v2-root ../jq-lite-v2 --v3-root ../jq-lite-v3 \
  --expect-v2-revision 9b593cdc3c9b624305c0e5515978d861e41a4fa7 \
  --expect-v3-revision fd2b4f608a9027e8bf783c58f1d563cd11c73201 \
  --fixture-bytes 1048576 --workload filter --output results/filter-1m.json
```

For the full regular comparison, repeat with `--fixture-bytes 1024`, `1048576`,
and `10485760`, using `--workload all` or one of `extract`, `filter`, `sum`,
`sort`. The requested sizes are generator targets; results record the actual
byte count and SHA-256. The generator preserves the exact original #964 bytes,
including the repeated IDs. An untimed check uses distinct tied rows to verify
sort stability. The four queries are field extraction, filtering, aggregation,
and sorting, within the shared supported semantics.

Each workload has one warmup and ten measured trials per implementation.
Execution order is shuffled with seed 963 on every round. The 1 KiB run also
measures 100 minimal identity-query invocations after a warmup; this includes
tiny JSON input/output and is an approximation of startup cost. Workload wall
time includes process launch, GNU time, and file output through process exit.
Python JSON decoding and typed, ordered comparison are outside that interval.
Peak RSS is GNU time `%M`, in KiB, for the CLI process, excluding the harness.
Report medians and inclusive Q1/Q3, along with all raw samples. Do not compare
these wall times directly to older comments that included Python decoding.

Every successful run must exit zero, emit no stderr, and produce the same
ordered JSON value as jq, including boolean versus number distinctions. A
warning, wrong output, nonzero exit, timeout or exhausted workload budget fails
that implementation. Other implementations continue. Partial samples are saved
after each attempt, but a failed implementation receives no successful summary.
Timeouts kill and reap the command's process group, including GNU time.

For targets of at least 10 MiB, the default limit is 120 seconds per attempt and
`(trials + 1) * 120` seconds per implementation, including the warmup (1,320
seconds for ten trials). The workflow has a 75-minute job limit to cover all
three independently bounded implementations and result upload. Smaller targets
retain the 30-second attempt / 90-second implementation budget. Explicit CLI
limits override these defaults, including the unchanged bounded 100 MiB profile.
Failure records distinguish `trial_timeout` from `workload_budget`, and include
the actual attempt limit and process time already consumed.

The earlier [run 49393776485](https://github.com/kawamurashingo/JQ-Lite/actions/runs/49393776485)
retains its incomplete 10 MiB aggregation row: v2 needed about 70 seconds per
completed attempt, so the former 675-second budget could not hold the warmup
plus ten trials. The retry changes time limits only; it keeps the source pins,
fixtures, queries, order, sample count and correctness checks. Do not pool the
earlier partial samples with a new host's measurements.

The JSON result includes platform, CPU, memory, Perl/JSON::PP/Python/jq versions,
checkout revisions, runtime-file SHA-256 hashes and byte sums, actual fixture
identity, limits, raw samples, quartiles, and failure details. Git revision and
runtime diff are null for unpacked sources without Git metadata; a recorded
revision alone does not prove a clean checkout. Keep `runtime_diff` empty when
using Git worktrees, and inspect the file fingerprints when comparing results.

## CI and bounded 100 MiB diagnostic

The `v3 performance baseline` workflow uses immutable source pins and uploads
only the measurement JSON, including partial failures, for 30 days. Download it
before expiry when retaining long-term evidence. No source package is uploaded.
The active v3 pin is the 3.01 release-validation candidate `fd2b4f6` from
[#932](https://github.com/kawamurashingo/JQ-Lite/pull/932), including the on-demand
loading improvement in #967. The subsequent tooling-only development commit
`42f5354` changes no library or CLI runtime files. Both workflow pins are passed
to the runner as expected revisions: a mismatched revision, modified runtime
files, or unavailable Git status fails before measurement. Manual runs may omit
the expected-revision flags when measuring unpacked source, but then cannot
certify an immutable Git pin.

Its PR matrix runs six independent jobs: all four workloads at 1 KiB and 1 MiB,
then four separate 10 MiB workloads. Results are informational; there is no
absolute speed threshold on shared runners. Correctness and incomplete runs do
fail the job.

Manual dispatch requires the workflow to exist on the default branch. The
optional `large` profile is a bounded 100 MiB diagnostic: one warmup and **one**
measured trial per implementation/workload, 180 seconds per attempt and a
240-second total process-time budget per implementation. It can record timeout
or budget failure on slow workloads. One sample cannot establish a performance
improvement or meaningful dispersion. To attempt ten trials manually, increase
the time limits explicitly and disclose the host's memory and practical cost:

```sh
python3 ci/v3-performance-baseline.py \
  --v2-root ../jq-lite-v2 --v3-root ../jq-lite-v3 \
  --expect-v2-revision 9b593cdc3c9b624305c0e5515978d861e41a4fa7 \
  --expect-v3-revision fd2b4f608a9027e8bf783c58f1d563cd11c73201 \
  --fixture-bytes 104857600 --workload extract \
  --trials 1 --startup-trials 0 --trial-timeout 180 --workload-budget 240 \
  --output results/extract-100m.json
```

## Existing candidate evidence and limits

The following historical same-host measurements used v2.59 `9b593cd`,
earlier v3 candidate `f7a523a`, jq 1.7, Debian 13, Perl 5.40.1 and an AMD EPYC 9V74 shared
host. Query: `[.[] | select(.id > 10)]`. Each used a warmup and ten trials, with
correct ordered output and clean stderr. Their wall scope included capture and
Python decoding, so retain them separately from the revised protocol above.

| Actual fixture | Implementation | Median seconds [Q1, Q3] | Median peak RSS KiB |
|---|---|---:|---:|
| 1,095,754 bytes | v2.59 | 3.745 [3.573, 3.868] | 43,552 |
| 1,095,754 bytes | v3 | 3.227 [3.095, 3.335] | 44,396 |
| 1,095,754 bytes | jq 1.7 | 0.112 [0.100, 0.123] | 19,016 |
| 10,957,540 bytes | v2.59 | 37.436 [36.132, 38.232] | 300,808 |
| 10,957,540 bytes | v3 | 32.169 [31.313, 32.511] | 298,138 |
| 10,957,540 bytes | jq 1.7 | 1.336 [1.078, 1.471] | 179,716 |

Sources and raw samples: [1 MiB](https://github.com/kawamurashingo/JQ-Lite/issues/963#issuecomment-7685033785),
[10 MiB](https://github.com/kawamurashingo/JQ-Lite/issues/963#issuecomment-7685386080).
These support about 14% lower median wall time for v3 versus v2 on that filter.
Peak RSS is close and changes direction with size; jq is faster and uses less
peak RSS. They do not establish improvements on other queries or hosts.

The [separate size comparison](https://github.com/kawamurashingo/JQ-Lite/issues/963#issuecomment-7686053354)
rebuilt both source distributions using the same Perl 5.40.1 / MakeMaker 7.70,
then extracted and installed them into isolated prefixes. File-content byte sums:

| Source pin | Compressed source | Extracted source | Installed prefix, excluding packlist |
|---|---:|---:|---:|
| v2.59 `9b593cd` | 149,363 | 620,221 | 322,404 |
| v3 `f7a523a` | 671,527 | 3,386,011 | 459,784 |

The installed application grew 42.6%. Runtime-source byte sums in the benchmark
JSON exclude generated manpages, source docs/tests, packaging and Perl itself;
they are not interchangeable with installation or binary-package size.

On the pinned Debian 13 slim baseline in that comment, APT metadata estimated
50,369 KiB of additional packages for a full Perl runtime, versus 1,241 KiB for
Debian's jq 1.7.1 package set. The base already contained perl-base. These are
package estimates, not measured layer growth, and the jq package version differs
from jq 1.7 in timing tests. With full Perl present, count the application files
separately; do not charge a shared Perl runtime once per application.

Remaining evidence on #963: complete the new candidate run against `fd2b4f6`, retain
the resulting raw JSON with the summary, and assess the bounded 100 MiB case.
Source-distribution and installation sizes need separate repeated build/install
commands; the CLI timing tool does not measure them. No release decision follows
from these measurements alone.
