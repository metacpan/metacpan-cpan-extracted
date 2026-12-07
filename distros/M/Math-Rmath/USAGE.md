# Math::Rmath usage guide

## Tied-array imports and native error safety

Array import fetches tied/magical elements once before checking their values:

```perl
use v5.36;
use Math::Rmath;
{
    package UsageTiedNumbers;
    sub TIEARRAY ($class) { bless {},$class }
    sub FETCHSIZE ($self) { 2 }
    sub FETCH ($self,$index) { $index+10 }
}
tie my @numbers,'UsageTiedNumbers';
my $v = mv(\@numbers);
die 'incorrect tied import' unless join(',', $v->to_list) eq '10,11';
say $v; # MathVector(10, 11), not NA values.
```

A fetched undef remains NA, a fetched NaN remains NaN, invalid values are
rejected and a throwing FETCH propagates its exception. Existing ordinary
array/scalar/vector behavior is unchanged. Internal XS calls are not a
supported end-user API; their malformed container/arity failures are now
checked before native access. See
[XS boundary remediation](docs/XS_BOUNDARY_REMEDIATION.md) for the ownership
rules, regression examples, vendoring-path hardening and verification limits.

**Author:** Dr Suman Khanal

Math::Rmath is a Perl 5.36+ interface to standalone R 4.6.2 Mathlib.
It provides native numeric vectors, distribution calculations, and reproducible
pseudorandom generators. You do **not** need R installed to use it.

This guide concentrates on generating random data without accidentally sharing,
resetting, or changing a random stream. See [API](docs/API.md) for exact contracts,
[DESIGN](docs/DESIGN.md) for implementation choices, and
[EXAMPLES.pl](examples/EXAMPLES.pl) for a self-checking walkthrough.

## Contents

1. [Getting started](#getting-started)
2. [Random-generation concepts](#random-generation-concepts)
3. [Seeds and reproducibility](#seeds-and-reproducibility)
4. [Generator objects and scoping](#generator-objects-and-scoping)
5. [Save, restore, and copy a stream](#save-restore-and-copy-a-stream)
6. [Independent streams and substreams](#independent-streams-and-substreams)
7. [Every random-distribution function](#every-random-distribution-function)
8. [Vectorized parameters and output buffers](#vectorized-parameters-and-output-buffers)
9. [Custom generators and concurrency](#custom-generators-and-concurrency)
10. [Every density, probability, and quantile function](#every-density-probability-and-quantile-function)
11. [Vectors, statistics, and special functions](#vectors-statistics-and-special-functions)
12. [Edge cases and intentional R differences](#edge-cases-and-intentional-r-differences)
13. [Installation and maintenance](#installation-and-maintenance)
14. [Troubleshooting](#troubleshooting)

## Getting started

Build and run from the source distribution:

```sh
perl Makefile.PL
make -j4
make test
perl -Mblib examples/EXAMPLES.pl
```

Use `perl -Mblib your_script.pl` before installation. After `make install`,
ordinary `perl your_script.pl` finds the installed module.

**Each Perl code block below is independent** unless explicitly described
otherwise. Table expressions use this setup, which imports the standard
functions but deliberately leaves Perl's built-in `abs`, `sqrt`, `exp`, and
`log` alone.

`use Math::Rmath;` also loads `Math::Rmath::RNG` internally. A separate
`use Math::Rmath::RNG;` is not required, including when constructing RNG objects.

```perl
use v5.36;
use Math::Rmath;

set_seed(123);
my $draws = rnorm(5, mean => 10, sd => 2);
say $draws;                     # bounded MathVector(...) preview
say $draws->mean->to_scalar;    # one ordinary Perl number
my @numbers = $draws->to_list;  # explicit conversion to a Perl list
```

Numerical functions return a **MathVector even for one observation**.
`my @x = rnorm(5)` stores one vector object, not five numbers.
Use `$v->to_list`, `$v->to_arrayref`, or `$v->to_scalar` at the Perl boundary.
`to_scalar` requires length exactly one.

## Random-generation concepts

There are two separate choices:

* **Generator kind**: the algorithm producing a stream of uniform numbers,
  such as Mersenne-Twister or L'Ecuyer-CMRG.
* **Distribution**: how those uniforms are transformed into the requested
  observations, such as normal, binomial, or gamma.

`RNGkind` selects the first; `rnorm`, `rbinom`, and other `r*` functions select
the second. Switching distributions does not create a new generator.
Every draw advances the selected generator's state. Distribution algorithms
can consume different and variable numbers of uniforms per observation.

| Prefix | Purpose | Normal example |
| --- | --- | --- |
| `d` | Density, or probability mass for discrete distributions | `dnorm(0)` |
| `p` | Cumulative probability, by default `P(X <= q)` | `pnorm(1.96)` |
| `q` | Quantile corresponding to a probability | `qnorm(.975)` |
| `r` | Generate random observations | `rnorm(100)` |

Only the random calls consume RNG state. `dnorm`, `pnorm`, and `qnorm` are
deterministic calculations. Also, not every name beginning with `r` is a random
function: `round` rounds numbers.

These are **statistical pseudorandom generators, not cryptographic generators**.
Do not use them for passwords, security tokens, encryption keys, or gambling
security. Automatically chosen time/process-derived seeds are not a guarantee
of distinct streams.

## Seeds and reproducibility

### The simplest repeatable simulation

Choose the kind first, then seed it. Resetting the same kind to the same seed
restarts the stream:

```perl
use v5.36;
use Math::Rmath;

RNGkind('Mersenne-Twister');
set_seed(123);
my $first = rnorm(5);
set_seed(123);
my $repeat = rnorm(5);
die 'not repeatable' unless
    join(',', $first->to_list) eq join(',', $repeat->to_list);
say $first;
# Approximately: -0.56047565, -0.23017749, 1.55870831, 0.07050839, 0.12928774
```

Set the seed **once at the start**, not before every draw in a loop. Repeatedly
resetting the same seed repeats observations rather than continuing a simulation.
A seed must be an integer from `-2147483647` through `2147483647`, inclusive.
`-2147483648` is reserved by R for integer NA and is rejected.

For repeatability record the kind, seed or complete state, module/R reference
version, parameters, and order of random calls. Inserting `runif(1)` before
`rnorm(5)` changes which part of the stream the normal generator receives.
Do not assume different distributions advance the stream by the same amount.

### Match R 4.6.2

The example above corresponds to this R session:

```r
RNGkind("Mersenne-Twister", normal.kind = "Inversion",
        sample.kind = "Rejection")
set.seed(123)
rnorm(5)
```

The module defaults to **Inversion** normals, but also supports the other four
built-in R normal algorithms. Rejection remains the only sampling convention.
RNGkind accepts an optional second normal-kind argument, not a third sample kind.

### Selecting a normal-generation algorithm

Uniform kind and normal kind are independent choices. Changing normal kind
affects rnorm and distributions that internally draw standard normals, not the
definition of the distribution itself. Inversion remains the recommended default.

| Normal kind | Purpose |
| --- | --- |
| `Inversion` | Default; upstream R inverse-CDF implementation. |
| `Box-Muller` | Generates normal pairs; each object keeps its own spare value. |
| `Ahrens-Dieter` | Upstream R algorithm for historical compatibility. |
| `Kinderman-Ramage` | Corrected upstream R implementation. |
| `Buggy Kinderman-Ramage` | Legacy reproduction only; not recommended for new work. |
| `user-supplied` | Explicit `normal => coderef`; you guarantee statistical quality. |

Use full names, case-insensitively. Set both kinds before seeding:

```perl
use v5.36;
use Math::Rmath;

for my $algorithm ('Inversion','Box-Muller','Ahrens-Dieter',
        'Kinderman-Ramage','Buggy Kinderman-Ramage') {
    my $r = Math::Rmath::RNG->new(normal_kind=>$algorithm,seed=>123);
    say "$algorithm: ",rnorm(5,rng=>$r);
}
# Equal seeds with different normal algorithms do not imply equal samples.
# The buggy variant is included here only to demonstrate legacy compatibility.
```

```perl
use v5.36;
use Math::Rmath;

RNGkind('Mersenne-Twister','Box-Muller');
set_seed(123);
say rnorm(3);             # approximately -0.1613431, 0.6706031, -0.4194403
RNGkind(undef,'Ahrens-Dieter');  # preserve uniform state, clear normal cache
set_seed(123);
say rnorm(3);
RNGkind(undef,'Inversion');      # restore default for later shared-stream calls

my $r = Math::Rmath::RNG->new(
    kind=>"L'Ecuyer-CMRG", normal_kind=>'Kinderman-Ramage', seed=>123,
);
say $r->normal_kind;       # canonical name
say rnorm(4,rng=>$r);
$r->normal_kind('Box-Muller');   # return name, not the RNG object
$r->set_seed(123);
say rgamma(4,shape=>2,rng=>$r);  # this kernel uses normal draws internally
```

The matching R setup is `RNGkind("Mersenne-Twister","Box-Muller","Rejection")`
followed by `set.seed(123)`. Switching distributions shares the same state;
keep call order, parameters, uniform kind, and normal kind identical for comparison.
As before, composite noncentral functions have documented consumption differences.

### Exact Box-Muller checkpoints

#### What the cache is, and whether it is an R bug

**The cache is normal Box-Muller behavior, not an incorrect-result bug in R.**
The transformation uses two uniform values to calculate two independent
standard normals. Conceptually:

```text
radius = sqrt(-2 * log(u1))
angle  = 2 * pi * u2
z1     = radius * cos(angle)
z2     = radius * sin(angle)
```

R's implementation returns one normal and keeps the other as a spare for the
next request, avoiding another logarithm/square root/trigonometric calculation.
It stores one double, not a growing history of samples. This is unrelated to
the Wilcoxon stale-probability cache defect discussed elsewhere.

The cached value is a **standard** normal. A later rnorm call applies that
call's mean and SD; it does not reuse old distribution parameters. A cached
normal can also be consumed by another kernel that internally requests a
standard normal. Consequently "odd draws" means internal nondegenerate normal
requests, not necessarily the length of every r* call. Degenerate parameters
can avoid normal generation entirely.

**What this binding adds:** each RNG object owns its spare, and complete
checkpoints/copies include it. Without per-object ownership, separate objects
could consume each other's cached normals. R's ordinary interface has a shared
generator, so our object isolation is not a correction to R's normal algorithm.
The vendored Box-Muller calculations are unchanged.

R's integer `.Random.seed` omits the cached spare normal. Our `state` getter
does not disturb it, but integer-state restoration explicitly clears it.
Therefore integer state alone is not an exact checkpoint after an odd draw.
Use `checkpoint` (versioned hash) or `copy`, which both preserve the spare:

```perl
use v5.36;
use Math::Rmath;
use Test::More;
use JSON::PP qw(encode_json decode_json);

my $r = Math::Rmath::RNG->new(normal_kind=>'Box-Muller',seed=>123);
rnorm(1,rng=>$r);                         # leave a spare cached
my $saved = decode_json(encode_json($r->checkpoint));
my $copy = $r->copy;
my $expected = rnorm(5,rng=>$r)->to_arrayref;
is_deeply(rnorm(5,rng=>$copy)->to_arrayref,$expected);
$r->checkpoint($saved);                  # setter returns the object
is_deeply(rnorm(5,rng=>$r)->to_arrayref,$expected);
ok($r->supports('checkpoint'));
done_testing;
```

#### Observe the cache and the integer-state limitation

This example checks that consuming the spare does not advance the underlying
uniform state, and shows why restoring only integers is insufficient:

```perl
use v5.36;
use Math::Rmath;
use Test::More;

my $r = Math::Rmath::RNG->new(normal_kind=>'Box-Muller',seed=>123);
my $first = rnorm(1,rng=>$r)->to_scalar;   # approximately -0.161343055
my $integers = $r->state;
my $full = $r->checkpoint;
my $second = rnorm(1,rng=>$r)->to_scalar;  # approximately 0.670603080
is_deeply($r->state,$integers,'cached normal consumes no new uniforms');

$r->state($integers);                    # deliberately clears spare
my $integer_only_next = rnorm(1,rng=>$r)->to_scalar;
cmp_ok(abs($integer_only_next-$second),'>',1e-6,
    'integer state alone did not reproduce the cached second value');

$r->checkpoint($full);                   # restores the spare as well
is(rnorm(1,rng=>$r)->to_scalar,$second,'complete checkpoint resumes exactly');
$r->checkpoint($full);
is(rnorm(1,mean=>10,sd=>2,rng=>$r)->to_scalar,10+2*$second,
    'cached standard normal uses the current mean and SD');

$r->set_seed(123);                       # clears spare and restarts stream
is_deeply(rnorm(2,rng=>$r)->to_arrayref,[$first,$second],
    'reseed and replay works');
done_testing;
```

R 4.6.2 exhibits the same integer-state limitation, verified with:

```r
RNGkind("Mersenne-Twister", "Box-Muller", "Rejection")
set.seed(123)
rnorm(1)                    # -0.1613430550450792; second normal is cached
saved <- .Random.seed
rnorm(1)                    #  0.6706030802961712; consumes that cache
identical(saved, .Random.seed) # TRUE: no additional uniforms were needed
.Random.seed <- saved
rnorm(1)                    # -0.4194402797747212, NOT the cached second value
set.seed(123)
rnorm(2)                    # reproduces the original pair
```

Assigning `.Random.seed` in R restores integers, not the hidden cache; its result
can depend on the cache that is already present in that R session. Our integer
restore instead clears the spare deterministically. This is a documented
restoration policy, not a claim that R's assignment also always clears it.
For restarting from a seed, use set_seed and replay the same calls.
For exact mid-stream continuation in this binding, use checkpoint.

Checkpoint keys are `version` (1), `state` (R integer array), and `box_muller`
(cached finite double). Treat them as opaque; restore to the same uniform kind.
The normal kind is encoded in the integer header. Invalid data is rejected
before destination mutation. Reseeding, normal-kind selection, and CMRG jumps
clear cached normals. Objects never share a cache, even when their calls alternate.

| Operation | Effect on Box-Muller spare |
| --- | --- |
| Read state/checkpoint | Neither advances nor clears it. |
| Draw a normal | Uses the spare if present; otherwise generates a new pair. |
| Draw uniforms only | Leaves the spare in place while advancing the uniform state. |
| copy or restore a complete checkpoint | Preserves/restores the spare. |
| Restore integer state or Random_seed | Clears the spare; not an exact cached-state checkpoint. |
| set_seed, normal-kind selection, uniform-kind replacement, object stream/substream jump | Clears the spare. |

The upstream implementation uses zero as the "empty cache" sentinel; an exactly
zero spare is not reused. This binding preserves that convention rather than
changing R's algorithm. Inversion and the other supported built-in normal
algorithms do not use a Box-Muller spare. None of this cache handling makes
cloned streams independent: copy intentionally reproduces the same future
sequence. Use CMRG stream allocation when distinct streams are needed.

### Supplying standard normal values yourself

Use `normal_kind => 'user-supplied', normal => sub { ... }`. This callback is
distinct from `uniform => sub { ... }`: normals may be negative or zero, and
are not constrained to (0,1). Values must be finite numeric scalars.

```perl
use v5.36;
use Math::Rmath;
use Test::More;

# Deterministic fixture only: this is NOT a statistically normal generator.
my @fixture = (-1,0,1);
my $i = 0;
my $r = Math::Rmath::RNG->new(
    seed=>123, normal_kind=>'user-supplied',
    normal=>sub { $fixture[$i++ % @fixture] },
);
is_deeply(rnorm(3,mean=>10,sd=>2,rng=>$r)->to_arrayref,[8,10,12]);
is(runif(2,rng=>$r)->length,2);  # still uses built-in uniform generator
ok(!$r->supports('state'));
ok(!$r->supports('checkpoint'));
eval { $r->copy };
isa_ok($@,'X::Rmath::Unsupported');
done_testing;
```

The callback takes no arguments and must supply a standard normal variate;
rnorm handles mean/SD. Its external state and statistical validity are your
responsibility. Seeding a built-in uniform component does not reset a closure's
normal state. Automatic state/checkpoint/copy is unavailable for either callback
type. Reseeding or mutating/jumping/restoring RNG state from inside callbacks and
recursive Mathlib entry are rejected. Exceptions and invalid returns propagate
after kernel cleanup; partial output and external side effects are not rolled back.
Zero draws do not invoke callbacks; degenerate kernels may not need a normal.
Install or change a callback with
`$r->normal_kind('user-supplied', normal => sub { ... })`.
There is no general `sample()` function in this module.
Other R modes or different call orders are not promised identical results.
This is a compatibility target, not a promise that all additional statistics
reproduce R's floating-point artifacts.

### Available generator kinds

```perl
use v5.36;
use Math::Rmath;

say RNGkind();                   # query the currently resolved kind
RNGkind("L'Ecuyer-CMRG");         # select before seeding
set_seed(123);
say rnorm(5);
```

| Kind | Native state words, including header | Stream jumps |
| --- | ---: | --- |
| `Mersenne-Twister` | 626 | No |
| `L'Ecuyer-CMRG` | 7 | Yes |
| `Wichmann-Hill` | 4 | No |
| `Marsaglia-Multicarry` | 3 | No |
| `Super-Duper` | 3 | No |
| `Knuth-TAOCP` | 102 | No |
| `Knuth-TAOCP-2002` | 102 | No |
| `user-supplied` | Managed by your callback | No |

Full names are case-insensitive; abbreviations are not supported.
Mersenne-Twister is the default; historical kinds are useful for reproducing
older work. CMRG is the choice here when you need stream/substream allocation.
Changing kind performs R's old-uniform-to-new-seed transition: changing kind
alone is not a substitute for an explicit reproducibility seed.
Custom callbacks require an object, not `RNGkind('user-supplied')`.

## Generator objects and scoping

### Keep separate parts of a program from sharing state

Use explicit objects in reusable libraries and simulations:

```perl
use v5.36;
use Math::Rmath;

my $rng = Math::Rmath::RNG->new(kind => 'Mersenne-Twister', seed => 42);
say $rng->kind;
my $heights = rnorm(8, mean => 170, sd => 10, rng => $rng);
my $events = rpois(8, lambda => 3, rng => $rng); # continues the SAME stream
my $next = runif(8, rng => $rng);
say $heights;
say $events;
say $next;

$rng->set_seed(42);               # mutates and returns this object
say rnorm(8, mean => 170, sd => 10, rng => $rng); # repeats heights
```

Two objects do not share mutable state. However, two objects with the same kind
and seed produce the same sequence: **separate objects are not automatically
different statistical streams**. Distinct scalar seeds also do not provide the
explicit stream-spacing guarantee of CMRG jumps.

### Scope a generator without passing it to every function

Resolution is: non-undefined `rng =>` argument, then `$Math::Rmath::RNG`,
then the interpreter's default.

```perl
use v5.36;
use Math::Rmath;

my $scoped = Math::Rmath::RNG->new(seed => 100);
my $explicit = Math::Rmath::RNG->new(seed => 200);
{
    local $Math::Rmath::RNG = $scoped;
    say runif(3);                         # consumes $scoped
    say rnorm(3, rng => $explicit);        # consumes $explicit instead
    set_seed(100);                        # resets resolved $scoped
    say runif(3);                         # repeats the first scoped uniforms
}
# The previous scope binding is restored; $scoped itself remains advanced.
```

Global-style controls (`set_seed`, `RNGkind`, `Random_seed`) use the resolved
scope too; use object methods when you specifically mean one object.
`RNGkind($name)` replaces the resolved binding with a new generator; existing
references to the old object are not converted to the new kind.
`Math::Rmath::RNG` is the only RNG class. The module also provides `Rmath`
as a compatibility namespace for function imports only.

## Save, restore, and copy a stream

### Seed versus complete state

A scalar seed starts a stream. A complete state describes the **current
position** after any previous draws. Save state to resume exactly where you
stopped, rather than replaying the whole simulation.

```perl
use v5.36;
use Math::Rmath;

RNGkind('Mersenne-Twister');
set_seed(123);
runif(10);                              # pretend this is earlier work
my $saved = Random_seed();              # arrayref in scalar context
my $first = rnorm(4);
Random_seed($saved);                    # restore; kind is in the header
my $repeat = rnorm(4);
die 'state restore failed' unless
    join(',', $first->to_list) eq join(',', $repeat->to_list);

my @words = Random_seed();              # list context returns signed words
Random_seed(@words);                    # list form also restores
say scalar(@words);                     # 626 for this MT state
```

State words are signed 32-bit integers. Do not convert negative words to unsigned
values, change the header, truncate them, or round them in a storage format.
The header is `10000 + 100 * normal_id + kind_id` (default `10400 + kind_id`);
normal IDs are 0=Buggy Kinderman-Ramage, 1=Ahrens-Dieter, 2=Box-Muller,
4=Inversion, 5=Kinderman-Ramage. Callback-normal and non-Rejection headers are
rejected. Prefer public state APIs to editing individual words.

### Object checkpoint and JSON persistence

```perl
use v5.36;
use Math::Rmath;
use JSON::PP qw(encode_json decode_json); # core Perl module

my $rng = Math::Rmath::RNG->new(kind => "L'Ecuyer-CMRG", seed => 123);
runif(10, rng => $rng);
my $saved = $rng->state;                 # new arrayref snapshot
my $json = encode_json($saved);          # write this string to your checkpoint
my $decoded = decode_json($json);        # or read the string from that file
my $restored = Math::Rmath::RNG->new(seed => $decoded); # infers the kind

my $first = rnorm(5, rng => $rng);
my $again = rnorm(5, rng => $restored);
die 'checkpoint mismatch' unless
    join(',', $first->to_list) eq join(',', $again->to_list);
$rng->state($saved);                     # restore existing object
# state($saved) returns an ARRAYREF, not the RNG: do not chain ->next_stream.
```

For durable checkpoints, store the generator kind and software version alongside
the state, plus whatever simulation data is needed to resume consistently.
Native state serialization is not available for user-supplied callbacks.

### Clone a stream deliberately

```perl
use v5.36;
use Math::Rmath;

my $original = Math::Rmath::RNG->new(seed => 123);
my $clone = $original->copy;
my $a = runif(5, rng => $original);
my $b = runif(5, rng => $clone);
die 'clone mismatch' unless join(',', $a->to_list) eq join(',', $b->to_list);
runif(1, rng => $original);              # does not advance $clone
```

Copies are useful for controlled comparisons, **not independent replicates**:
they initially generate identical sequences.

## Independent streams and substreams

CMRG provides jumps of `2^127` uniform-generator steps for streams and `2^76`
for substreams. These units are internal generator steps, not a guaranteed
number of normal, gamma, or other distribution observations.

### Allocate a different stream to each worker

Prepare plain state arrays in a stable worker/task order:

```perl
use v5.36;
use Math::Rmath;

my $allocator = Math::Rmath::RNG->new(kind => "L'Ecuyer-CMRG", seed => 123);
my @worker_state;
for my $worker (0..3) {
    push @worker_state, $allocator->state;
    $allocator->next_stream;             # mutates allocator, returns self
}

# This loop stands in for workers. Pass only each worker's state array to it,
# and construct the native RNG inside the worker process/thread.
for my $worker (0..3) {
    my $rng = Math::Rmath::RNG->new(seed => $worker_state[$worker]);
    my $result = rnorm(1000, rng => $rng)->mean->to_scalar;
    say "Worker $worker: $result";
}
```

Do not assign the same saved state to every worker unless identical output is
intentional. Associate states with stable **task IDs**, not whichever worker
happens to ask first, if scheduling-independent reproducibility matters.
Keep each task within its allocated stream/substream interval.

### Give each replication a substream

```perl
use v5.36;
use Math::Rmath;

my $base = Math::Rmath::RNG->new(kind => "L'Ecuyer-CMRG", seed => 123);
for my $replication (1..3) {
    my $trial = $base->copy;
    say rnorm(1000, rng => $trial)->mean->to_scalar;
    $base->next_substream;
}
die 'unexpected capability' unless $base->supports('streams')
    && $base->supports('substreams') && $base->supports('state');
```

### Functional jumps do not change the source or global generator

```perl
use v5.36;
use Math::Rmath;

RNGkind("L'Ecuyer-CMRG");
set_seed(123);
my @source = Random_seed();
my @stream = nextRNGStream(@source);     # new state, original untouched
my $substream = nextRNGSubStream(\@stream); # arrayref in scalar context
my $rng = Math::Rmath::RNG->new(seed => $substream);
say runif(4, rng => $rng);

my $mt = Math::Rmath::RNG->new(seed => 123);
unless ($mt->supports('streams')) {
    eval { $mt->next_stream };
    die 'expected Unsupported' unless ref($@) && $@->isa('X::Rmath::Unsupported');
}
```

Object jumps mutate and return the object; functional jumps return new state.
Only CMRG supports either kind of jump. Unknown capability names return false.

## Every random-distribution function

Every expression in the following tables returns a MathVector. The count is a
nonnegative scalar integer, **not** R's alternative vector-length convention.
`rnorm(0)` returns an empty vector. Most functions support positional count or
`n => 5`; hypergeometric and rank distributions instead use `nn => 5` to avoid
colliding with a distribution parameter named `n`.
All these random functions accept `rng => $rng` and `out => $destination`.

### Continuous random distributions

| Function and complete example | Meaning / parameter guidance |
| --- | --- |
| `rnorm(5, mean => 10, sd => 2)` | Normal: `sd` is standard deviation, not variance. Defaults 0 and 1. |
| `runif(5, min => -2, max => 2)` | Uniform on the requested interval. Defaults 0 and 1. |
| `rgamma(5, shape => 2, rate => 3)` | Gamma; `scale => 1/3` is equivalent. Never supply both. |
| `rbeta(5, shape1 => 2, shape2 => 5)` | Beta on `[0,1]`; both shape parameters required. |
| `rlnorm(5, meanlog => 0, sdlog => .5)` | Lognormal: parameters describe the logarithm, not the original observations. |
| `rchisq(5, df => 4)` | Chi-squared. |
| `rf(5, df1 => 5, df2 => 20)` | F distribution. |
| `rt(5, df => 8)` | Student t. |
| `rcauchy(5, location => 0, scale => 2)` | Cauchy; population mean and variance do not exist. |
| `rexp(5, rate => 2)` | Exponential, mean `1/rate`; no `scale` option here. |
| `rweibull(5, shape => 2, scale => 3)` | Weibull. |
| `rlogis(5, location => 0, scale => 1)` | Logistic. |

### Discrete and rank random distributions

Although integer-valued, results still use the native double vector storage.

| Function and complete example | Meaning / parameter guidance |
| --- | --- |
| `rbinom(5, size => 10, prob => .3)` | Successes in 10 Bernoulli trials. |
| `rgeom(5, prob => .3)` | **Failures before** the first success; can return 0. |
| `rhyper(nn => 5, m => 12, n => 8, k => 4)` | Successes when drawing 4 without replacement from 12 successes and 8 failures. |
| `rnbinom(5, size => 3, prob => .4)` | Failures before the requested number of successes. |
| `rnbinom(5, size => 3, mu => 6)` | Negative binomial with mean 6 and dispersion `size`; do not also give `prob`. |
| `rpois(5, lambda => 4)` | Poisson with mean/rate 4 over the chosen observation interval. |
| `rwilcox(nn => 5, m => 4, n => 6)` | Wilcoxon rank-sum statistic on R's `0..m*n` scale. |
| `rsignrank(nn => 5, n => 8)` | Wilcoxon signed-rank statistic for sample size 8. |

Equivalent positional examples are `rhyper(5,m=>12,n=>8,k=>4)`,
`rwilcox(5,m=>4,n=>6)`, and `rsignrank(5,n=>8)`.
There is no `rtukey`, `dtukey`, `dmultinom`, `pmultinom`, or `qmultinom` API.

### Multinomial: counts for several categories at once

`rmultinom` is the extra random helper. Its count is positional, `size` is one
integer, and `prob` is one category-weight vector. Nonnegative finite weights
are normalized internally; at least one must be positive.

```perl
use v5.36;
use Math::Rmath;

my $rng = Math::Rmath::RNG->new(seed => 123);
my $counts = rmultinom(4, size => 10, prob => [2,3,5], rng => $rng);
# Four draws, three categories each: flat length 12, not a Perl matrix.
for my $sample (0..3) {
    my $start = 3*$sample;
    my $row = $counts->slice($start,$start+1,$start+2);
    die 'bad total' unless $row->sum->to_scalar == 10;
    say $row;
}
```

Large finite weights do not need manual rescaling to prevent total overflow:

```perl
use v5.36;
use Math::Rmath;

my $rng = Math::Rmath::RNG->new(seed => 987);
my $counts = rmultinom(2, size => 10, prob => [1e308,1e308], rng => $rng);
die 'bad first sample' unless $counts->slice('0:1')->sum->to_scalar == 10;
die 'bad second sample' unless $counts->slice('2:3')->sum->to_scalar == 10;
say $counts;
```

The fallback scales by the largest weight only when accumulation overflows;
the ordinary finite-total path is unchanged. All weights must still be finite
and nonnegative, with at least one positive value. Tiny relative probabilities
may underflow, and arbitrary extreme-weight seeded results need not be identical
across platforms. For reproducible, self-checking contributor examples of this
fix and the remainder/log-sum regression work, run
`perl -Mblib examples/NUMERICAL_CONTRIBUTIONS.pl` from the distribution root
after building; see [the worked guide](docs/CONTRIBUTOR_EXAMPLES.md).

Sample `j` occupies `j*k .. (j+1)*k-1` with zero-based indexing and `k`
categories. This is R's categories-by-samples matrix flattened column-major.
`size` must be at most `2147483647`.

### Noncentral random distributions

The ordinary name plus `ncp` selects the noncentral algorithm:

```perl
use v5.36;
use Math::Rmath;

my $rng = Math::Rmath::RNG->new(seed => 123);
say rchisq(5, df => 4, ncp => 2, rng => $rng);
say rt(5, df => 8, ncp => 1, rng => $rng);
say rf(5, df1 => 5, df2 => 20, ncp => 2, rng => $rng);
say rbeta(5, shape1 => 2, shape2 => 3, ncp => 2, rng => $rng);
```

Omitting `ncp` uses the central path. Explicit `ncp => 0` selects the
noncentral path even when the mathematical distributions coincide, and may
consume state differently. Noncentral `rt`, `rf`, and `rbeta` use native-vector
compositions matching R's batch draw order. Do not assume splitting those calls
into batches reproduces one large call's exact observations.

## Vectorized parameters and output buffers

### Different parameters for different observations

```perl
use v5.36;
use Math::Rmath;

my $rng = Math::Rmath::RNG->new(seed => 123);
say rnorm(4, mean => [0,10,20,30], sd => [1,2,1,2], rng => $rng);
say rbinom(6, size => 10, prob => [.1,.5,.9], rng => $rng);
say rgamma(4, shape => mv(1,2), rate => 3, rng => $rng);
```

The second call uses probabilities `.1,.5,.9,.1,.5,.9`, not three groups.
Every parameter length must divide the requested output length exactly.
`rnorm(5, mean => [0,1])` throws rather than silently doing fractional recycling.
For zero count, length compatibility is not used to generate any observations;
do not use empty calls as a substitute for testing parameter validity.

### Reuse an output allocation

```perl
use v5.36;
use Math::Rmath;

my $rng = Math::Rmath::RNG->new(seed => 123);
my $buffer = MathVector->zeros(1000);
my $address = $buffer->as_native->{data_ptr};
for (1..3) {
    runif(1000, rng => $rng, out => $buffer);
    say $buffer->mean->to_scalar;
}
die 'buffer changed' unless $address == $buffer->as_native->{data_ptr};

my $samples = rnorm(1000, rng => $rng);
my $probabilities = $samples->dnorm->pnorm; # new native outputs by default
$samples->inplace->dnorm->pnorm;           # overwrites the sample buffer
$samples->not_inplace;                    # restore default allocation behavior
```

Output buffers must have exactly the required length. `out` takes precedence
over sticky inplace mode. Overlap restrictions are checked: see [API](docs/API.md).
Using native input vectors avoids conversion back and forth through Perl arrays,
but ordinary output transforms allocate. Concatenation and array import/export
copy numeric data. Not every operation is allocation-free.

## Custom generators and concurrency

### Supply your own uniform callback

```perl
use v5.36;
use Math::Rmath;

# Interface demonstration only: not a recommendation of statistical quality.
my $state = 1;
my $rng = Math::Rmath::RNG->new(
    kind => 'user-supplied', seed => 123,
    init => sub ($seed) { $state = $seed },
    uniform => sub {
        $state = (16807*$state) % 2147483647;
        return $state/2147483647;
    },
);
say runif(5, rng => $rng);
say rnorm(5, rng => $rng);               # transforms your uniform stream
die 'unexpected state support' if $rng->supports('state');
```

`uniform` is required and must return a finite numeric scalar strictly between
0 and 1. Optional `init` receives the scalar seed. You own callback state;
native `state`, restoration, automatic `copy`, and stream jumps are unsupported.
Do not recursively invoke Mathlib from the uniform callback.

If a callback throws or returns an invalid value, the kernel finishes necessary
scratch cleanup before raising the error. It does not keep invoking your failed
callback. This is **not a transaction**: callback side effects, RNG position, and
earlier writes to an output buffer may already have changed. Discard the affected
output and restore your own checkpoint if your application requires rollback.

### Threads and forked processes

Construct native vectors and generators **inside** the ithread that uses them;
native objects are not cloned into child interpreters. Child defaults are reset.
Mathlib kernel calls are serialized because of upstream static state/caches,
so ithreads are not a promise of parallel kernel throughput.

After `fork`, do not let all children continue the inherited RNG state.
Pass distinct CMRG state arrays to children and construct a generator there,
as in the worker example. State allocation and process scheduling are the
application's responsibility.

## Every density, probability, and quantile function

The following expressions use `use Math::Rmath;`. Each row demonstrates every
available `d*`, `p*`, and `q*` function for that family.
For continuous distributions `d*` is a density, not a point probability.

| Family | Density / mass | Cumulative probability | Quantile |
| --- | --- | --- | --- |
| Normal | `dnorm(0)` | `pnorm(1.96)` | `qnorm(.975)` |
| Uniform | `dunif(.5,min=>0,max=>2)` | `punif(.5,min=>0,max=>2)` | `qunif(.75,min=>0,max=>2)` |
| Gamma | `dgamma(1,shape=>2,rate=>3)` | `pgamma(1,shape=>2,rate=>3)` | `qgamma(.5,shape=>2,rate=>3)` |
| Beta | `dbeta(.3,shape1=>2,shape2=>5)` | `pbeta(.3,shape1=>2,shape2=>5)` | `qbeta(.5,shape1=>2,shape2=>5)` |
| Lognormal | `dlnorm(1,meanlog=>0,sdlog=>1)` | `plnorm(1,meanlog=>0,sdlog=>1)` | `qlnorm(.5,meanlog=>0,sdlog=>1)` |
| Chi-squared | `dchisq(2,df=>4)` | `pchisq(2,df=>4)` | `qchisq(.95,df=>4)` |
| F | `df(1,df1=>5,df2=>20)` | `pf(1,df1=>5,df2=>20)` | `qf(.95,df1=>5,df2=>20)` |
| Student t | `dt(0,df=>8)` | `pt(2,df=>8)` | `qt(.975,df=>8)` |
| Binomial | `dbinom(3,size=>10,prob=>.3)` | `pbinom(3,size=>10,prob=>.3)` | `qbinom(.5,size=>10,prob=>.3)` |
| Cauchy | `dcauchy(0)` | `pcauchy(1)` | `qcauchy(.75)` |
| Exponential | `dexp(1,rate=>2)` | `pexp(1,rate=>2)` | `qexp(.5,rate=>2)` |
| Geometric | `dgeom(2,prob=>.3)` | `pgeom(2,prob=>.3)` | `qgeom(.5,prob=>.3)` |
| Hypergeometric | `dhyper(2,m=>12,n=>8,k=>4)` | `phyper(2,m=>12,n=>8,k=>4)` | `qhyper(.5,m=>12,n=>8,k=>4)` |
| Negative binomial | `dnbinom(3,size=>2,mu=>4)` | `pnbinom(3,size=>2,mu=>4)` | `qnbinom(.5,size=>2,mu=>4)` |
| Poisson | `dpois(3,lambda=>4)` | `ppois(3,lambda=>4)` | `qpois(.5,lambda=>4)` |
| Weibull | `dweibull(1,shape=>2,scale=>3)` | `pweibull(1,shape=>2,scale=>3)` | `qweibull(.5,shape=>2,scale=>3)` |
| Logistic | `dlogis(0)` | `plogis(1)` | `qlogis(.75)` |
| Rank sum | `dwilcox(5,m=>4,n=>6)` | `pwilcox(5,m=>4,n=>6)` | `qwilcox(.5,m=>4,n=>6)` |
| Signed rank | `dsignrank(5,n=>8)` | `psignrank(5,n=>8)` | `qsignrank(.5,n=>8)` |
| Studentized range | Not available | `ptukey(3,nmeans=>4,df=>20)` | `qtukey(.95,nmeans=>4,df=>20)` |

Tukey additionally accepts `nranges`, default 1. Negative binomial accepts
either `prob` or `mu`. Noncentral `dchisq/pchisq/qchisq`, `dbeta/pbeta/qbeta`,
`df/pf/qf`, and `dt/pt/qt` accept `ncp`:

```perl
use v5.36;
use Math::Rmath;

for my $entry (
    [\&dchisq,\&pchisq,\&qchisq,2,df=>4,ncp=>2],
    [\&dbeta,\&pbeta,\&qbeta,.3,shape1=>2,shape2=>3,ncp=>2],
    [\&df,\&pf,\&qf,1,df1=>5,df2=>20,ncp=>2],
    [\&dt,\&pt,\&qt,1,df=>8,ncp=>1],
) {
    my ($density,$cdf,$quantile,$x,@parameters) = @$entry;
    say $density->($x,@parameters);
    say $cdf->($x,@parameters);
    say $quantile->(.5,@parameters);
}
```

### Tails, log probabilities, and method calls

```perl
use v5.36;
use Math::Rmath;

say pnorm(2, lower_tail => false);       # P(X > 2)
say pnorm(10, lower_tail => false, log_p => true); # stable log upper tail
say dnorm(0, log => true);               # log density, not log_p
say qnorm(log(.025), lower_tail => false, log_p => true);
say dnorm(x => [0,1], mean => 0, sd => 1); # entirely named form
say pnorm(q => [0,1]);
say qnorm(p => [.025,.5,.975]);
say mv(0,1,2)->dnorm(mean=>1)->pnorm;
```

With `log_p => true`, pass the **logarithm of a probability** (nonpositive),
not `.975`. Without it, quantile probabilities must be in `[0,1]`.

## Vectors, statistics, and special functions

### Construction, sequences, and conversion

```perl
use v5.36;
use Math::Rmath;

my $v = MathVector->from(1,2,3);
my $combined = mv($v,[4,5],6);            # concatenation into new storage
my $empty = mv();
my $zeroes = MathVector->zeros(4);
say seq(0,1,length=>5);
say seq(0,1,length_out=>5);              # synonym; choose one sequence option
say seq(0,1,by=>.25);
say $v->length;
say $v->at(-1);
my @list = $v->to_list;
my $array = $v->to_arrayref;
my $scalar = mv(42)->to_scalar;
my $copy = $v->copy;                     # independent allocation
my $native = $v->as_native;              # owning descriptor, no payload copy
say Math::Rmath::include_dir();          # installed Native.h directory for XS
```

`as_native` is for trusted native interoperability, not a Perl array view.
Keep the descriptor/owner alive while borrowing data; do not dereference raw
pointers from ordinary Perl. See [NATIVE](docs/NATIVE.md).

### Indexing, assignment, missing values, and filtering

```perl
use v5.36;
use Math::Rmath;

my $v = mv(10,20,30,40,50);
say $v->slice(0,2,4);
say $v->slice([0,2,4]);
say $v->slice(mv(0,2,4));
say $v->slice('1:3');                    # inclusive contiguous SHARED view
say $v->slice('0:-1:2');                 # gathered copy
say $v->slice('-1:0');                   # reversed copy
$v->set(indices=>mv(1,3),values=>mv(100,300));
say $v->where(($v>25)&($v<200));
say $v->select(sub ($value,$index) { $value>25 });
say $v->select_map(sub ($value,$index) { $value/10 });

my $missing = mv(1,NA,NaN,Inf,-Inf);
say $missing->is_na;                     # 0,1,1,0,0
say $missing->is_nan;                    # 0,0,1,0,0
say $missing->sum(na_rm=>true);          # infinities remain; result NaN
say mv(10,NaN,NA,40)->where(mv(10,NaN,NA,40)>25); # NA,NA,40
```

All indices, including `order` and `argsort`, are zero-based. Negative indices count from
the end. Colon ranges must be **quoted** to be valid Perl.
Contiguous views share storage, so parent and view mutations are visible to
each other; use `->copy` when isolation is required.
`select` keeps elements selected by a Perl callback; `select_map` maps all
elements using a callback (it is not a conditional filter).

### Arithmetic and statistics

Addition, subtraction, and multiplication between two vectors are elementwise.
Multiplication is not a dot product or matrix product. Scalar operands broadcast;
shorter vectors recycle only when their lengths divide the longer length exactly.
These operators return new vectors, even if a receiver has `inplace` enabled.

```perl
use v5.36;
use Math::Rmath;
use Test::More;

my $a = mv(1,2,3);
my $b = mv(10,20,30);
is_deeply(($a+$b)->to_arrayref,[11,22,33]);
is_deeply(($a-$b)->to_arrayref,[-9,-18,-27]);
is_deeply(($a*$b)->to_arrayref,[10,40,90]);
is_deeply((10-$a)->to_arrayref,[9,8,7]);  # reverse scalar operand
is_deeply((2*$a)->to_arrayref,[2,4,6]);
is_deeply((mv(1,2,3,4)*mv(10,100))->to_arrayref,[10,200,30,400]);
is_deeply((mv()+$a)->to_arrayref,[]);    # an empty input makes output empty
is_deeply((mv(1,NA)+1)->to_arrayref,[2,NA]);
ok((mv(Inf)*0)->is_nan->to_scalar);     # IEEE exceptional result
eval { my $invalid = mv(1,2)+mv(1,2,3) }; # no partial recycling
isa_ok($@,'X::Rmath::InvalidArgument');
is_deeply($a->to_arrayref,[1,2,3]);     # ordinary arithmetic did not mutate
done_testing;
```

```perl
use v5.36;
use Math::Rmath;

my $v = mv(1,2,3,4);
say $v+5; say 10-$v; say $v*2; say $v/10; say $v**2; say $v%2;
say -$v;
say $v<3; say $v<=3; say $v>3; say $v>=3; say $v==3; say $v!=3;
say (($v>1)&($v<4));
say (($v<2)|($v>3));
say $v->sum; say $v->mean; say $v->min; say $v->max;
say $v->median; say $v->var; say $v->sd;
say mv(-1000,-1001)->logspace_sum;
say $v->quantile(.5);
say $v->quantiles(probs=>[.1,.5,.9],type=>7);
say $v->IQR;
say mv(1,NA,NaN,4)->mean(na_rm=>true);
```

Free-function equivalents: `sum(mv(1,2))`, `mean(mv(1,2))`,
`min(mv(1,2))`, `max(mv(1,2))`, `median(mv(1,2))`, `var(mv(1,2))`,
`sd(mv(1,2))`, `logspace_sum(mv(-1,-2))`, `quantile(mv(1,2),.5)`,
`quantiles(mv(1,2),probs=>[.25,.75])`, `IQR(mv(1,2))`,
`select(mv(1,2),sub ($x,$i) { $x>1 })`.

Variance and SD use the sample denominator `n-1`. Missing values propagate
unless `na_rm=>true`, which removes both NA and NaN, not infinities.
Only quantile type 7 is supported. Large-offset variance favors mathematical
accuracy: `[1e16,1e16+2,1e16+2]` yields `4/3`, rather than R 4.6.2's rounded-center
result 2. This reduction is additional vector functionality, not a Mathlib kernel.
Do not use `if ($v)` as a whole-vector test; extract or reduce the mask explicitly.

### Sorting and ordering

```perl
use v5.36;
use Math::Rmath;

my $v = mv(3,NA,6,NaN,2,1);
say $v->sort;                           # 1,2,3,6 (missing dropped)
say Math::Rmath::sort($v,na_last=>true);  # 1,2,3,6,NA,NaN
say $v->sort(decreasing=>true,na_last=>false);
say $v->argsort(na_last=>true);          # 5,4,0,2,1,3 (zero-based)
say argsort($v,na_rm=>true);
say $v->order(na_last=>true);            # 5,4,0,2,1,3 (zero-based)
say order($v,na_last=>true);
```

Sorting is native; use vector methods or `Math::Rmath::sort`, not Perl's
built-in sort. `sort` is intentionally not exported. Numeric order is
`-Inf < finite values < Inf`; retained missing entries are NA then NaN.
`na_rm=>true` drops both and overrides `na_last`.
`order` and `argsort` both return zero-based original positions, usable directly
with `slice`. `sort` returns sorted values, not indices.

### Every special function and numeric utility

Each table expression is a complete call after `use Math::Rmath;`.
Methods use the first argument as the receiver, for example `mv(5)->gamma`.
These functions are deterministic and do not consume random state.

| Purpose | Example calls |
| --- | --- |
| Gamma and log gamma | `gamma(5)`; `lgamma(5)` |
| Gamma derivatives | `digamma(2)`; `trigamma(2)`; `psigamma(2,deriv=>2)` |
| Beta and log beta | `beta(2,b=>3)`; `lbeta(2,b=>3)` |
| Binomial coefficient and its log | `choose(10,k=>3)`; `lchoose(10,k=>3)` |
| Modified Bessel | `besselI(1,nu=>0,expon_scaled=>true)`; `besselK(1,nu=>0,expon_scaled=>true)` |
| Ordinary Bessel | `besselJ(1,nu=>0)`; `besselY(1,nu=>0)` |
| Decimal rounding | `round(1.2345,digits=>2)`; `signif(123.45,digits=>3)` |
| Integer-like transforms | `trunc(-1.9)`; `floor(-1.9)`; `ceiling(-1.9)` |
| Sign | `sign([-3,0,3])` |
| Trigonometry of pi times x | `sinpi(.5)`; `cospi(1)`; `tanpi(.25)` |
| Stable small/large-value formulas | `log1pmx(.01)`; `log1pexp(1000)`; `log1mexp(2)`; `lgamma1p(.01)` |
| Log-domain addition/subtraction | `logspace_add(log(.2),logy=>log(.3))`; `logspace_sub(log(.5),logy=>log(.2))` |
| Power near one | `pow1p(.01,y=>2)` |
| Stable elementary functions | `log1p(1e-12)`; `expm1(1e-12)` |
| Elementary vector methods | `mv(-2,3)->abs`; `mv(1,4)->sqrt`; `mv(0,1)->exp`; `mv(1,2)->log` |

`log1pmx(x)` is `log(1+x)-x`; `log1pexp(x)` is `log(1+exp(x))`;
`log1mexp(x)` is `log(1-exp(-x))` for nonnegative x (the upstream Mathlib
convention, not the negative-log-probability convention); `lgamma1p(x)` is
`lgamma(1+x)`; `pow1p(x,y)` is `(1+x)**y`.
`logspace_sub` requires the represented minuend to be at least the subtrahend
for a real finite result.
`gamma(5)` evaluates the gamma function; `rgamma(5,shape=>2)` draws five values.

Perl already has scalar `abs`, `sqrt`, `exp`, and `log`. The module does not
replace them on a default import. Use vector methods or fully qualified calls:

```perl
use v5.36;
use Math::Rmath;

say log(2);                             # ordinary Perl number
say Math::Rmath::log(2);                 # length-one MathVector
say mv(1,2,3)->log;                      # vector transform
```

Optional imports are available with `use Math::Rmath qw(abs sqrt exp log);`
or `use Math::Rmath ':all';`; those imports change what unqualified calls mean
in that scope. Prefer methods if you also need Perl's scalar built-ins.
Constants `NA`, `NaN`, `Inf`, `true`, and `false` are provided by the default
import (`NA` is `undef`, and true/false are 1/0).

## Edge cases and intentional R differences

### What is covered, and what is not

Every registered numerical dispatch variant has automated contract tests.
The [coverage inventory](docs/COVERAGE.md) identifies the tests for each function
and public vector/RNG method. The sections below document the known boundaries:
empty and missing inputs; count/domain/option/length validation; exact recycling;
probability endpoints and log tails; NA/NaN/infinities; extreme SD and large-offset
variance; Wilcoxon cache changes and rank limits; derivative integer bounds;
slice ownership and overlapping mutation; RNG state, callbacks and stream limits.
Archive path/link validation and vendor checksum/source-selection boundaries are
maintainer-tool tests, documented in [RELEASING](docs/RELEASING.md) and
[VENDORING](docs/VENDORING.md), rather than numerical function behavior.

Tests establish the asserted cases, not correct output for every possible input.
Shared-contract checks are supplemented by analytical fixtures and R comparisons.
Known R defects use corrected reference calculations, not blind equality with R.
Allocation failures, all floating-point values, all platforms, and arbitrary
callback quality are not exhaustively covered. See [verification limits](docs/VERIFICATION.md).

The following are **runnable regression examples**, not pseudocode. The
[coverage inventory](docs/COVERAGE.md) maps every public function, vector
method, and RNG method to tests. The shared contracts apply to every registered
function, including optional noncentral and negative-binomial `mu` paths.
These are the supported boundary policies and known numerical traps—not a
claim that every possible floating-point input has been exhaustively tested.

### Finite uniform bounds whose width overflows

Two finite endpoints can have an unrepresentable double-width difference.
For min=-1e308 and max=1e308, the midpoint is still 0, the CDF there is .5,
and the density is the representable subnormal 5e-309.
R 4.6.2's direct uniform routines overflow that width: its midpoint quantile
and random draws can be Inf, while its CDF/density at zero are incorrectly 0.
The binding uses scaled differences and convex weights for this case only,
without editing vendored sources. Ordinary intervals retain upstream behavior;
the random adapter consumes the same uniform draws.

```perl
use v5.36;
use Math::Rmath;
use Test::More;

my @bounds = (min=>-1e308,max=>1e308);
is(qunif(.5,@bounds)->to_scalar,0);
is(punif(0,@bounds)->to_scalar,.5);
cmp_ok(abs(dunif(0,@bounds)->to_scalar/5e-309-1),'<',1e-14);
my $r = Math::Rmath::RNG->new(kind=>'user-supplied',uniform=>sub { .5 });
is(runif(1,@bounds,rng=>$r)->to_scalar,0);
is(qunif(-Inf,@bounds,log_p=>true)->to_scalar,-1e308);
is(qunif(0,@bounds,log_p=>true)->to_scalar,1e308);
done_testing;
```

### Zero draws, missing parameters, and invalid requests

#### Sequence direction, interpolation, and zero-output cross checks

Tiny sequence steps must point toward the endpoint even when multiplying the
step by the endpoint difference would underflow to signed zero. Vector
interpolation supports surrounding text without enabling ambiguous vector truth.
Zero random draws and empty observations still validate nonempty named-parameter
combinations, including uniform bounds, hypergeometric sample size, and rank limits.
When output is empty, nonempty cross-parameter vectors must recycle exactly to
their longest length; an empty parameter vector supplies no pairs to cross-check.

```perl
use v5.36;
use Math::Rmath;
use Test::More;

eval { seq(1e-300,0,by=>1e-300) };
isa_ok($@,'X::Rmath::InvalidArgument');
is_deeply(seq(0,2e-300,by=>1e-300)->to_arrayref,[0,1e-300,2e-300]);
my $v = mv(1,2,3);
is("values=$v!",'values=MathVector(1, 2, 3)!');
for my $invalid (
    sub { runif(0,min=>2,max=>1) },
    sub { rhyper(0,m=>1,n=>1,k=>3) },
    sub { dunif([],min=>2,max=>1) },
) {
    eval { $invalid->() };
    isa_ok($@,'X::Rmath::InvalidArgument');
}
done_testing;
```

#### Callback parameters stay fixed throughout composite calls

Noncentral rt, rf, and rbeta combine multiple random kernels and arithmetic.
When using either callback type, their parameters are copied once before the
first callback, so later internal draws and divisions use the same input values.
Caller-visible callback side effects still occur; they do not change this call's
parameter snapshot. Built-in generators retain the ordinary non-copying input path.

```perl
use v5.36;
use Math::Rmath;
use Test::More;

# Fixed normal values are a test fixture, not a statistical generator.
my $df = mv(8);
my $r = Math::Rmath::RNG->new(seed=>123,normal_kind=>'user-supplied',
    normal=>sub { $df->set(indices=>0,values=>100); return .25 });
my $control = Math::Rmath::RNG->new(seed=>123,normal_kind=>'user-supplied',
    normal=>sub { .25 });
is_deeply(rt(2,df=>$df,ncp=>1,rng=>$r)->to_arrayref,
    rt(2,df=>8,ncp=>1,rng=>$control)->to_arrayref);
is($df->at(0),100,'callback side effect remains visible to caller');
done_testing;
```

Every `r*` takes a nonnegative finite **integer** count. Zero produces an empty
vector. Parameters are still validated: zero draws do not make an invalid
parameter acceptable. Ordinary random kernels propagate missing parameters
without drawing for those elements; the multinomial function instead rejects
missing category weights.

```perl
use v5.36;
use Math::Rmath;
use Test::More;

my $rng = Math::Rmath::RNG->new(seed=>42);
my $before = $rng->state;
is(rnorm(0,rng=>$rng)->length,0);
is_deeply(rnorm(2,mean=>NA,rng=>$rng)->to_arrayref,[NA,NA]);
is_deeply($rng->state,$before);             # neither call consumed a draw
for my $bad (-1,1.5,NA,NaN,Inf) {
    eval { rnorm($bad,rng=>$rng) };
    isa_ok($@,'X::Rmath::InvalidArgument');
}
eval { rnorm(0,sd=>-1,rng=>$rng) };          # still invalid
isa_ok($@,'X::Rmath::Domain');
is_deeply($rng->state,$before);
done_testing;
```

Empty observation vectors give empty elementwise results. Exact recycling is
required; unlike R, a partial recycle throws instead of warning and continuing.
Unknown keys, duplicate keys, nonnumeric text, nonscalar flags, wrong-sized
outputs, and incompatible lengths throw before ordinary kernel execution.

```perl
use v5.36;
use Math::Rmath;
use Test::More;

is(dnorm([])->length,0);
is_deeply(dnorm([0,1,0,1],mean=>[0,1])->to_arrayref,
    dnorm([0,0,0,0])->to_arrayref);
for my $call (
    sub { dnorm([0,1,2],mean=>[0,1]) },
    sub { dnorm(0,sd=>1,sd=>2) },
    sub { pnorm(0,lower_tail=>2) },
    sub { qnorm(1.01) },
    sub { qnorm(.5,log_p=>true) },           # log probabilities must be <= 0
    sub { rgamma(2,shape=>2,rate=>1,scale=>1) },
    sub { rnbinom(2,size=>3,prob=>.5,mu=>3) },
) {
    eval { $call->() };
    ok(ref($@) && $@->isa('X::Rmath'));
}
done_testing;
```

### Distribution boundaries and multinomial shape

Density is not the same as point probability for continuous families. Discrete
noninteger observations have zero mass; parameter constraints are separate from
observation-domain results. Zero SD is a point mass: random normals are constant
and density at the mass is infinite. Do not assume that scale zero, probability
zero, or shape zero have interchangeable meanings across families.

```perl
use v5.36;
use Math::Rmath;
use Test::More;

is_deeply(rnorm(3,mean=>7,sd=>0)->to_arrayref,[7,7,7]);
is(dnorm(7,mean=>7,sd=>0)->to_scalar,Inf);
is(dpois(.5,lambda=>2)->to_scalar,0);
is(qnorm(0)->to_scalar,-Inf);
is(qnorm(1)->to_scalar,Inf);
is_deeply(rmultinom(2,size=>0,prob=>[1,0])->to_arrayref,[0,0,0,0]);
is_deeply(rmultinom(2,size=>3,prob=>[1])->to_arrayref,[3,3]);
for my $weights ([],[0,0],[-1,2],[1,NA],[1,NaN],[Inf,1]) {
    eval { rmultinom(1,size=>3,prob=>$weights) };
    ok(ref($@) && $@->isa('X::Rmath'));
}
done_testing;
```

`rmultinom` normalizes finite nonnegative weights with a positive total.
Storage is flat, draw by draw, with one element per category; size must be a
scalar integer from 0 through 2,147,483,647. There is no `sample()` API.
`rhyper`, `rwilcox`, and `rsignrank` use `nn` for a **named draw count**.

### Stable tails and special-function conventions

Use the upper-tail and log-probability interfaces rather than subtracting a CDF
rounded to 1. `log1mexp` uses upstream Mathlib's **positive** argument convention:
`log1mexp(x) = log(1-exp(-x))`. Earlier prose showing a negative argument was
incorrect. Named `deriv` must be a finite nonnegative integer no larger than
`INT_MAX`; upstream currently computes orders only through 100, returning NaN
for larger accepted orders. That computational limit is not an integer-safety
guarantee supplied by R itself.

```perl
use v5.36;
use Math::Rmath;
use Test::More;

ok(pnorm(40,lower_tail=>false,log_p=>true)->to_scalar < -800);
ok(abs(qnorm(-1000,log_p=>true)->to_scalar) > 40);
is(log1pexp(1000)->to_scalar,1000);          # no exp(1000) intermediate
is(log1mexp(0)->to_scalar,-Inf);
is(log1mexp(Inf)->to_scalar,0);
ok(abs(log1mexp(2)->to_scalar-log(1-exp(-2))) < 1e-14);
ok(log1mexp(-2)->is_nan->to_scalar);        # invalid observation => NaN
ok(Math::Rmath::sqrt(-1)->is_nan->to_scalar);
ok(gamma(0)->is_nan->to_scalar);            # gamma pole follows Mathlib
ok(tanpi(.5)->is_nan->to_scalar);           # R pole rule: NaN, not system-libm Inf
for my $deriv (-1,.5,2147483648,1e100) {
    eval { psigamma(1,deriv=>$deriv) };
    isa_ok($@,'X::Rmath::Domain');
}
done_testing;
```

### Wilcoxon history must not change probabilities

For `m=1,n=4`, outcomes 0 through 4 are equally likely. The binding invalidates
upstream's cache whenever the dimension pair changes, including **within one
vectorized call**. R 4.6.2 frees its cache after each R-level call, so separate
scalar calls are correct, but its mixed-size vector call returns an incorrect
second mass of 0.4. We deliberately return the mathematical value 0.2.

```perl
use v5.36;
use Math::Rmath;
use Test::More;

dwilcox(2,m=>4,n=>4);                       # prime cache with larger dimensions
ok(abs(dwilcox(2,m=>1,n=>4)->to_scalar-.2) < 1e-14);
ok(abs(pwilcox(2,m=>1,n=>4)->to_scalar-.6) < 1e-14);
my $mass = dwilcox([2,2],m=>[4,1],n=>4);
ok(abs($mass->at(1)-.2) < 1e-14);
is_deeply(qwilcox([.5,.5],m=>[4,1],n=>4)->to_arrayref,[8,2]);
done_testing;
```

Wilcoxon sizes must be finite nonnegative integers, each and their sum at most
`INT_MAX`; density/CDF/quantile additionally require `m*n <= INT_MAX`.
Signed-rank random `n` must fit `INT_MAX`; density/CDF/quantile require
`n <= 46340`. Passing the integer checks does **not** promise a large exact
distribution is practical: caches can require substantial time and memory.

### Reductions, accuracy, missing values, and indexing

Empty sum is 0; empty mean is NaN; empty min/max are positive/negative infinity.
Empty median/quantiles and variance/SD with fewer than two retained observations
are NA. `na_rm` removes both NA and NaN, not infinities. Quantiles support only
type 7; NA/NaN probabilities inside a probability vector are invalid. Omitting
`probs`, or passing undefined `probs`, selects the default five probabilities.

```perl
use v5.36;
use Math::Rmath;
use Test::More;

is(mv()->sum->to_scalar,0);
ok(mv()->mean->is_nan->to_scalar);
is(mv()->min->to_scalar,Inf);
is(mv()->max->to_scalar,-Inf);
ok(mv()->median->is_na->to_scalar);
ok(mv(1)->sd->is_na->to_scalar);
is(mv(1,NA,NaN,3)->mean(na_rm=>true)->to_scalar,2);
ok(abs(mv(1e16,1e16+2,1e16+2)->var->to_scalar-4/3) < 1e-14);
say mv(-1e200,1e200)->sd;                   # about 1.414213562373095e200
say mv(0,1e-200)->sd;                      # about 7.071067811865475e-201
is_deeply(seq(-1e308,1e308,by=>1e308)->to_arrayref,[-1e308,0,1e308]);
my $v = mv(30,10,20);
is_deeply($v->order->to_arrayref,[1,2,0]);    # NOT R's 2,3,1
is_deeply($v->argsort->to_arrayref,[1,2,0]);
is_deeply($v->slice($v->order)->to_arrayref,[10,20,30]);
is_deeply($v->sort->to_arrayref,[10,20,30]);  # values, not positions
my $owned = mv(1,2)->inplace;
$owned->not_inplace;                        # disable explicit mutation mode
is_deeply($owned->to_arrayref,[1,2]);
done_testing;
```

The large-offset variance example is analytically `4/3`; R 4.6.2 returns 2.
For a full explanation of the double-based API, the history of long-double
fixes, each current algorithm, remaining long-double paths and their limits,
see [Numerical precision](docs/NUMERICAL_PRECISION.md).
The vector reductions are additional binding algorithms, not Rmath functions.
An SD is computed directly from scaled moments, not from an already rounded
variance result:

```perl
use v5.36;
use Math::Rmath;

my $huge = mv(-1e200, 1e200);
say $huge->var->to_scalar;  # Inf (variance is approximately 2e400)
say $huge->sd->to_scalar;   # about 1.414213562373095e200
my $tiny = mv(0, 1e-200);
say $tiny->var->to_scalar;  # 0 (variance approximately 5e-401 rounds to zero)
say $tiny->sd->to_scalar;   # about 7.071067811865475e-201
```

This does not give vectors extra precision or remove every long-double
dependency: logspace_sum, floor-remainder correction, multinomial weight
normalization and selected upstream Mathlib internals still use long double.
Its width is platform-dependent. The linked guide includes the automatic
multinomial overflow fallback and the narrow-probe's exact testing scope.

Sum/mean and even medians now use an integer accumulator, and variance/SD use
power-of-two-scaled double-precision moments. They no longer depend on a wider
`long double`. Genuine final overflow/underflow still returns Inf/zero: a
variance can be unrepresentable while its SD is finite. Actual macOS/Windows
build results must still come from their own CI, not inferred from Linux or
the narrow-long-double probe. These vector algorithms do not promise bitwise
R parity.

```perl
use v5.36;
use Math::Rmath;
use Test::More;

is(mv(1e308,1e308)->mean->to_scalar,1e308);
is(mv(1e308,1e308,-1e308)->sum->to_scalar,1e308);
is(mv(1e308,1e-308,-1e308)->sum->to_scalar,1e-308);
is(mv(1e308,1.5e308)->median->to_scalar,1.25e308);
is(mv(5e-324,1e-323)->median->to_scalar,1e-323); # midpoint ties to even
my $sd = mv(-1e308,1e308)->sd->to_scalar;
cmp_ok(abs($sd/(sqrt(2)*1e308)-1),'<',5e-15);
is(mv(-1e308,1e308)->var->to_scalar,Inf);        # truly too large
my $tiny = mv(0,1e-308)->sd->to_scalar;
cmp_ok(abs($tiny/(sqrt(.5)*1e-308)-1),'<',5e-15);
is(mv(0,1e-308)->var->to_scalar,0);             # truly too small
done_testing;
```

All indices are zero-based, negatives count from the end, and ties are stable.
Slices with unit forward stride share storage; gathers/reversed/strided slices
copy. Shared storage cannot be an inplace/output target. `set` snapshots an
aliased RHS. Unknown filter masks select NA rather than silently dropping rows.
Boolean use of an entire vector throws; reduce or extract it explicitly.

### Callback and stream limits

User uniform callbacks must return a finite number **strictly between** 0 and 1.
Exceptions propagate; recursive Mathlib entry is rejected rather than allowed
to deadlock. Random-kernel parameter vectors are snapshotted for custom
callbacks, so callback mutations cannot bypass validated bounds. Callback side
effects themselves are not rolled back; output buffers and RNG state are not
transactional after callback/allocation failure. Built-in generators retain
the ordinary native zero-copy parameter path.

Only CMRG has stream/substream jumps. `copy` clones a built-in stream's current
position, not an independent substream. Callback state/copy operations are
unsupported. Scalar seeds must be signed 32-bit integers excluding
`-2147483648` (R's missing-integer sentinel). Full-state arrays must match the
kind, length, supported-normal/Rejection-sampling header, and nonzero state
constraints. Never share native RNG/vector objects across Perl interpreters:
serialize states into workers and reconstruct locally.

```perl
use v5.36;
use Math::Rmath;
use Test::More;

my $mt = Math::Rmath::RNG->new(seed=>123);
ok(!$mt->supports('streams'));
eval { $mt->next_stream };
isa_ok($@,'X::Rmath::Unsupported');
eval { $mt->set_seed(-2147483648) };
isa_ok($@,'X::Rmath::InvalidArgument');
my $callback = Math::Rmath::RNG->new(kind=>'user-supplied',uniform=>sub { 1 });
eval { runif(1,rng=>$callback) };
ok(ref($@) && $@->isa('X::Rmath'));
is(runif(1,rng=>$mt)->length,1);             # lock released after error
done_testing;
```

## Installation and maintenance

End users need **Perl 5.36+ with matching development headers, a C11 compiler
(GCC or Clang), the matching make tool, and the platform C/math libraries**.
On Windows, use Strawberry Perl and its bundled compiler/make, not an unrelated
MSVC installation. You do not need R, libRmath, Fortran, Node.js, or non-core CPAN
runtime modules. Downloading from CPAN needs network access; building a complete
source archive can be offline.

Once a release is actually available and you have namespace permission, users
can install using the core CPAN client:

```sh
cpan Math::Rmath
```

For a downloaded release, change into the extracted source directory:

```sh
perl maint/ci.pl
# Then install using the make program configured for this Perl:
make install
```

`make` is usually correct on Linux/macOS; Strawberry Perl may use `gmake` or
`dmake`. Local installation, platform prerequisites, troubleshooting, PAUSE/CPAN
upload steps, versioning, changelog examples, and an archive install smoke test
are in [RELEASING](docs/RELEASING.md). The reproducible source-selection,
checksum, licensing, regeneration, and reference-R upgrade procedure is in
[VENDORING](docs/VENDORING.md). A module version bump and an R source upgrade
are separate decisions. Nothing in these instructions publishes automatically.

## Troubleshooting

| Symptom / question | Explanation and correction |
| --- | --- |
| “The same numbers appear every iteration.” | Move `set_seed` outside the loop; do not recreate the same seeded object inside each iteration. |
| “I need each worker to differ reproducibly.” | Allocate distinct CMRG states by stable task ID; do not clone one starting state into all workers. |
| “An unrelated random call changed my result.” | It consumed the shared stream. Pass your own `rng` or use a separate scoped object. |
| “My saved seed restarts instead of resuming.” | Save full `state`/`Random_seed`, not just the initial scalar seed. |
| “My `@values` has one item.” | Call `->to_list`; all numerical calls return MathVector. |
| “The geometric distribution is off by one.” | R's geometric distribution counts failures before success, starting at 0. |
| “`rhyper(n=>100,...)` asks for another argument.” | Count is `nn`; `n` is the number of failures in the population. |
| “My `rnorm(..., mean=>[0,1])` fails.” | Count must be divisible by 2, or supply a compatible parameter vector. |
| “`qnorm(.975,log_p=>true)` fails.” | Use `qnorm(log(.975),log_p=>true)` or omit `log_p`. |
| “I need discrete category labels.” | Multinomial returns category counts, not a `sample()` replacement. No general sampling API is supplied. |
| “`$rng->state(...)->next_stream` fails.” | State setter returns an arrayref; call the object methods separately. |
| “`if ($mask)` throws.” | Reduce/extract: for example `$mask->sum->to_scalar > 0`, handling unknown values explicitly. |
| “Why did a parent vector change?” | A contiguous slice is shared storage, or inplace mode/output aliasing was used. Copy when needed. |

### Catch a bad request without terminating the program

```perl
use v5.36;
use Math::Rmath;

eval { rnorm(5, sd => -1) };
my $error = $@;
die 'expected domain exception' unless ref($error)
    && $error->isa('X::Rmath::Domain');
say "$error";
say rnorm(2);                           # interpreter remains usable
```

`X::Rmath::InvalidArgument` covers bad counts, types, names, lengths, indices,
and states. `X::Rmath::Domain` covers rejected named distribution parameters.
`X::Rmath::Unsupported` covers unavailable operations such as MT stream jumps.
All inherit from `X::Rmath`; callback exceptions retain their original form.
Ordinary exceptional numeric results can be NaN instead of exceptions.
Parameter checks normally precede output writes/random consumption, but callback
or allocation failures are not a general rollback mechanism.
Rank kernels have explicit integer safety limits; large exact-rank requests can
also require substantial memory. See [API](docs/API.md) for these boundaries.
