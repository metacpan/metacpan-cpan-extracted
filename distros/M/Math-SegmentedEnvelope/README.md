# NAME

Math::SegmentedEnvelope - create/manage/evaluate segmented (curved) envelope

[![CI](https://github.com/vividsnow/Math-SegmentedEnvelope/actions/workflows/ci.yml/badge.svg)](https://github.com/vividsnow/Math-SegmentedEnvelope/actions/workflows/ci.yml)

# SYNOPSIS

    use Math::SegmentedEnvelope qw(env adsr perc asr concat bundle);

    # Create with explicit definition: [levels, durations, curves]
    my $e = env(
        [
            [0, 1, 0.8, 0.7, 0],      # N+1 level values
            [0.1, 0.2, 0.4, 0.3],     # N segment durations
            [2, -2, 1, -3]            # N curve values
        ],
        is_morph => 1,
    );

    # Evaluate at one or many times
    my $value  = $e->at(0.5);
    my @values = $e->at(0.1, 0.2, 0.3);

    # Frozen copy as a plain code reference, the fastest way to evaluate one by one
    my $s = $e->static;
    my $value = $s->(0.5);

    # Generate 1024 samples as a list, or as packed 32-bit floats
    my @table  = $e->table(1024);
    my $buffer = $e->packed_table('f32', 1024);

    # Standard envelope constructors
    my $note   = adsr(0.01, 0.1, 0.7, 0.3);
    my $kick   = perc(0.001, 0.2);
    my $pad    = asr(0.5, 2.0, 1.0);
    my $chain  = concat($kick, $pad);

    # Let go of a held note after 1.7 seconds
    my $played = $note->release_at(1.7);

    # Evaluate several envelopes together
    my $pose = bundle(x => $e, y => $note);
    my ($x, $y) = $pose->at(0.5);

# DESCRIPTION

Math::SegmentedEnvelope creates and evaluates segmented envelopes with curved
segments. Useful for audio synthesis, animation, or any application requiring
smooth interpolation between control points.

Each envelope is defined by N+1 **levels** (breakpoint values), N **durations**
(time for each segment), and N **curves** controlling the interpolation shape.

## Curve values

The curve parameter controls the shape of interpolation within each segment:

- **Positive curves** (e.g. 2, 3) produce ease-in (slow start, fast end)
- **Negative curves** (e.g. -2, -3) produce ease-out (fast start, slow end)
- **Curve = 1 or -1** produces linear interpolation
- **Larger absolute values** produce more extreme curvature

# CONSTRUCTOR

## new

    my $e = Math::SegmentedEnvelope->new($def, %options);
    my $e = Math::SegmentedEnvelope->new(%options);
    my $e = Math::SegmentedEnvelope->new();  # random envelope

If no definition is provided, a random envelope is generated (respects Perl's
`srand` for reproducibility).

Options:

- def => \[$levels, $durations, $curves\]

    Envelope definition. Can also be passed as the first positional argument.

- is\_morph => $bool

    Apply a smoothing morpher function to the interpolation curve.
    Default morpher is `sin(t * PI/2)^2`. See ["morpher"](#morpher) and ["morpher\_formula"](#morpher_formula).

- is\_hold => $bool

    Clamp time to \[0, duration\]. Without this, time beyond the envelope duration
    wraps around. With it, the envelope holds at its final value.

- is\_fold\_over => $bool

    When time exceeds duration, mirror/fold instead of wrapping. Creates a
    ping-pong effect.

- is\_wrap\_neg => $bool

    Invert the fold direction for negative time values.

- morpher => $coderef

    Custom morpher function as a Perl code reference. Called with a single argument
    `t` in \[0,1\], must return a value in \[0,1\]. Has Perl callback overhead.

- morpher\_formula => $string

    A morpher specified as a math expression or predefined name. Compiled to native
    code via JIT (TCC or x86-64) or evaluated via tinyexpr -- much faster than a
    Perl callback. Enables `is_morph` unless `is_morph` is given explicitly. See
    ["morpher\_formula"](#morpher_formula).

- border\_level => $scalar | \[$start, $end\]

    Default border levels for random envelope generation.

# EVALUATION METHODS

## at

    my $value  = $e->at($t);
    my @values = $e->at(@times);

Evaluate the envelope at each of the given times and return the values in the
same order.

Passing many times in one call is several times faster than calling `at` for
each. Ascending times are found quickest. For evenly spaced times use ["table"](#table).

## static

Returns a copy of the envelope as a plain code reference, blessed into
["Math::SegmentedEnvelope::Static"](#math-segmentedenvelope-static). Later changes to the envelope do not affect
it. Calling it is faster than calling ["at"](#at) when values are needed one at a
time:

    my $s = $e->static;
    my $value  = $s->(0.5);
    my @values = $s->(0.1, 0.2, 0.3);

## table

    my @values = $e->table($size, $cycles, $from, $to);

Generate a lookup table as a list of `$size` evenly spaced values, starting at
`$from` and stopping one step short of `$to`, so that the table can be looped.

- `$size` - Number of samples (default: 1024)
- `$cycles` - Number of envelope cycles to fit (default: 1)
- `$from` - Start time (default: 0)
- `$to` - End time (default: total duration)

    my @lfo = $e->table(1024, 4);       # 4 cycles in 1024 samples
    my @seg = $e->table(256, 1, 0, 0.5); # first 0.5 seconds only

## packed\_table($format, $size, $cycles, $from, $to)

The same samples as ["table"](#table), packed into a string in native byte order. Use it
to hand samples to OpenGL, audio devices, files or shared memory without
building a Perl list. `$format` is one of:

- `f32` - 32-bit float
- `f64` - 64-bit float
- `s16` - signed 16-bit integer: levels from -1 to 1 are scaled to
-32767..32767 and anything outside is clipped

    my $vertices = $e->packed_table('f32', 512);

## segment\_at($t)

Returns the segment index (0-based) at time `$t`. Useful for triggering
events on segment boundaries.

    my $seg = $e->segment_at(0.15);  # which segment is active at t=0.15?

## area, integral

Returns the definite integral (total area under the envelope curve) as a scalar number.
Exact for plain curves, numerical when a morpher is active.

    my $total = $e->area;
    my $total = $e->integral;

# ACCESSOR METHODS

All accessors work as getters when called with no extra arguments, and as
setters when called with values.

## level($idx, \[$value\])

Get/set level at index. Supports negative indices (`-1` = last level).

## levels(\[@values\])

Get/set all levels.

## dur($idx, \[$value\])

Get/set duration at segment index. Supports negative indices.

## durs(\[@values\])

Get/set all durations.

## curve($idx, \[$value\])

Get/set curve at segment index. Supports negative indices.

## curves(\[@values\])

Get/set all curves.

## duration

Returns total duration (sum of all segment durations).

## segments

Returns number of segments (N).

## def

Returns the envelope definition as `[$levels, $durations, $curves]`.

## border\_level(\[$value\])

Get/set border levels for random generation. Returns `[$start, $end]`.

## is\_morph(\[$bool\]), is\_hold(\[$bool\]), is\_fold\_over(\[$bool\]), is\_wrap\_neg(\[$bool\])

Get/set flag values. See ["CONSTRUCTOR"](#constructor) for descriptions.

## morpher(\[$coderef\])

Get/set custom Perl morpher callback.

## morpher\_formula(\[$formula\])

Get/set the morpher formula. Accepts a predefined name or a math expression
string with variable `t`. Pass `undef` to reset to the default sine morpher.

    $env->morpher_formula('smoothstep');
    $env->morpher_formula('sin(t * 1.5708) ^ 2');
    $env->morpher_formula(undef);  # reset to default

Supported operators: `+ - * / ^ %`. Functions: `abs acos asin atan atan2
ceil cos cosh exp fac floor ln log log10 ncr npr pow sin sinh sqrt tan tanh`.
Constants: `pi e`. `log` is base 10, like `log10`; use `ln` for the natural
logarithm.

Setting a formula automatically enables `is_morph`. The expression is
JIT-compiled to native code if possible (via TCC or a built-in x86-64
emitter), falling back to tinyexpr tree interpretation.

## morpher\_formulas()

Returns the list of predefined morpher names (26 functions):

    linear sine smoothstep smootherstep welch tanh
    quad_in quad_out quad_inout
    cubic_in cubic_out cubic_inout
    circ_in circ_out circ_inout
    exp_in exp_out
    back_in back_out back_inout
    elastic_in elastic_out elastic_inout
    bounce_in bounce_out bounce_inout

## morpher\_jit\_backend

Returns the morpher backend: `"tcc"` (TCC JIT), `"x86"` (hand-rolled JIT),
`"builtin"` (predefined C function), or `"none"` (default/tinyexpr).

# UTILITY METHODS

## normalize\_duration

Normalize durations so they sum to 1.0. Returns `$self`.

## clean

Reset internal cached state. The setters already do this when it is needed.

# TRANSFORMATION METHODS

Transformations leave the original unchanged and return a new envelope, except
when there is nothing to do: `loop(1)`, `delay(0)` and `concat` of a single
envelope return that envelope itself.

## scale($factor)

Multiply all levels by `$factor` (default: 1.0).

    my $louder  = $e->scale(2.0);
    my $quieter = $e->scale(0.5);

## offset($value)

Add `$value` to all levels (default: 0).

    my $shifted = $e->offset(0.5);  # shift entire envelope up by 0.5

## invert

Flip all levels: `1 - level`. Useful for inverting an envelope shape.

    my $inv = $e->invert;

## stretch($factor)

Scale all durations by `$factor` (default: 1.0). Levels and curves are preserved.

    my $slow = $e->stretch(2.0);   # twice as long
    my $fast = $e->stretch(0.5);   # half duration

## with\_duration($duration)

Scale durations so the envelope has the specified total duration. Returns a new envelope.

    my $two_sec = $e->with_duration(2.0);

## clone, copy

Create a fast deep copy of the envelope in C.

    my $dup = $e->clone;

## reverse

Reverse the envelope direction. Durations are reversed and curve signs are
flipped.

## delay($time)

Prepend a hold at the initial level for `$time` seconds.

    my $delayed = $e->delay(0.5);

## add($other, %opts)

Add two envelopes sample-by-sample. Returns a resampled envelope with
straight segments and no morpher.

    my $sum = $e1->add($e2, segments => 32);

## multiply($other, %opts)

Multiply two envelopes sample-by-sample (ring modulation, AM).

    my $am = $carrier->multiply($modulator, segments => 64);

## normalize($lo, $hi)

Scale levels to fit within `[$lo, $hi]` (default \[0, 1\]). Uses `min_value`
and `max_value` to determine current range.

    my $n = $e->normalize;           # [0, 1]
    my $n = $e->normalize(-1, 1);    # bipolar

## loop($n)

Repeat the envelope `$n` times end-to-end. Uses `concat` internally.

    my $lfo = $cycle->loop(16);      # 16 repetitions

## map\_levels($coderef)

Apply a function to every level. Durations and curves are preserved.

    my $gamma = $e->map_levels(sub { $_[0] ** 2.2 });
    my $clamp = $e->map_levels(sub { $_[0] > 0.5 ? 0.5 : $_[0] });

## quantize($steps)

Snap all levels to `$steps` discrete values. Returns a new envelope with the
same curves and morpher.

    my $lofi = $e->quantize(4);   # levels snapped to 0, 0.25, 0.5, 0.75, 1.0

## trim($from, $to, %opts)

Extract a time slice as a new envelope by resampling.

    my $attack_only = $e->trim(0, 0.2);
    my $hires = $e->trim(0.1, 0.5, segments => 64);

## lerp($other, $mix)

Interpolate between two envelopes with the same segment count. Unlike
`blend`, this interpolates levels, durations, and curves directly without
resampling -- much cheaper. Flags and morpher are taken from the invocant.

    my $mid = $bright->lerp($soft, 0.5);

Croaks if segment counts differ (use `blend` for that case).

## resample($n)

Re-approximate the envelope with exactly `$n` evenly spaced straight segments.
Curves and the morpher are baked into the levels. To drop only the segments that
do not matter, use ["simplify"](#simplify).

    my $simple = $complex->resample(8);

## simplify

    my $small = $e->simplify($tolerance);

Merge runs of straight segments as long as no breakpoint moves by more than
`$tolerance` (default 0.001). Suits envelopes with many segments, such as those
made by `from_samples` or `add`. Curved and zero-length segments are kept as
they are, and so is every segment while a morpher is active; `resample` first to
simplify those.

    my $recorded = from_samples(\@values, 2.0)->simplify(0.01);

## release\_at

    my $played = $e->release_at($t, %opts);

The envelope of a note let go at time `$t`: the envelope up to `$t`, followed by
its release starting from the level reached. If `$t` is past the held part, the
level before the release is sustained until then.

    my $note = adsr(0.01, 0.1, 0.7, 0.3);
    my $long = $note->release_at(2.5);     # sustains, 2.8 s in total
    my $stab = $note->release_at(0.005);   # let go during the attack

Options:

- `release` - Number of segments at the end that form the release
(default: 1)
- `segments` - Number of straight pieces that replace a curve which cannot
be cut exactly (default: 32). This happens when `$t` falls inside a segment with a
negative curve, or inside any sloped segment while a morpher is active. In the
latter case all curves are replaced and the result has no morpher.

## clamp($lo, $hi)

Clamp all levels to `[$lo, $hi]`, keeping curves and morpher. An overshooting
morpher (`back_*`, `elastic_*`) can still leave the range between levels.

    my $safe = $e->clamp(0, 1);

## smooth($passes)

Apply moving-average smoothing to levels. Endpoints, curves and morpher are
preserved.
`$passes` defaults to 1; higher values produce smoother results.

    my $soft = $noisy->smooth(3);

## derivative

Returns a new envelope of the rate of change (slope) at each segment
boundary.

    my $slope = $e->derivative;

## integrate

Returns the cumulative integral (area under the curve). Starts at 0 and ends at
[area](#area-integral); each level is the area up to that breakpoint.

Values between breakpoints are interpolated linearly. For a finer result,
`resample` to more segments first: `$e->resample(64)->integrate`.

    my $area = $e->integrate;

## from\_samples(\\@values, $duration)

Create an envelope from raw sample data (the inverse of `table`).
Each value becomes a level; segments are evenly spaced across `$duration`. Works as class method or exported function.

    my $e = Math::SegmentedEnvelope->from_samples([0, 0.5, 1, 0.5, 0], 1.0);

## to\_svg(%opts)

Returns an SVG string of the envelope shape.

Options: `width` (400), `height` (150), `padding` (10),
`stroke` (color), `fill` (color), `samples` (width - 2\*padding).

    my $svg = $e->to_svg(width => 600, height => 200);

## to\_css(%opts)

Returns a CSS `linear()` easing function that follows the envelope, morpher
included, for use in transitions and animations.

    my $css = env([[0, 1], [1], [1]], morpher_formula => 'bounce_out')->to_css;
    print ".box { transition: transform 0.6s $css }\n";

Options: `samples` (512) is the number of points tried per curved segment,
`tolerance` (0.001) is how far the levels may be off after dropping the points
that are not needed. Raise `tolerance` for shorter output.

## to\_supercollider(%opts)

Returns a SuperCollider `Env()` definition string.
Option: `name` (variable name, default: `"env"`).

    print env([[0, 1, 0.7, 0], [0.1, 0.3, 0.5], [2, -2, 1]])->to_supercollider(name => 'ampEnv');
    # var ampEnv = Env([0, 1, 0.7, 0], [0.1, 0.3, 0.5], [2.197, -2.197, 0]);

Curves are converted to SuperCollider's curvature values, which bend slightly
differently: segments agree at both ends and in the middle. The morpher is not
exported; `resample` first to bake it in.

## to\_csound

Returns a Csound `linseg` statement string. Segments become straight lines;
`resample` first to keep the shape of curves and the morpher.

    print $e->to_csound;
    # linseg 0, 0.1, 1, 0.3, 0.7, 0.5, 0

## to\_glsl(%opts)

Returns a GLSL function that evaluates the envelope on the GPU.
Samples the envelope into a float array with linear interpolation.
Options: `name` (function name, default `"envelope"`), `samples` (default 64).

    print $e->to_glsl(name => 'ampEnv', samples => 32);

## as\_pdl

Returns the breakpoint levels as a [PDL](https://metacpan.org/pod/PDL) piddle (N+1 elements). No sampling
\-- direct binary copy from the internal C array. Requires PDL (loaded on demand).

    my $levels = $e->as_pdl;   # fast, no resampling

## to\_pdl($samples)

Returns `$samples` (default 1024) evenly-sampled envelope values as a PDL
piddle, without building a Perl list. Requires PDL (loaded on demand).

    my $sig = $e->to_pdl(4096);

## from\_pdl($piddle, $duration)

Create an envelope from a PDL piddle. Class method.

    my $e = Math::SegmentedEnvelope->from_pdl($piddle, 2.0);

## blend($other, $mix, %opts)

Blend with another envelope by resampling both.

    my $blended = $e1->blend($e2, 0.3);  # 70% e1, 30% e2

Options: `segments` (default 32), `duration` (default: self's duration).

## concat(@envelopes)

Concatenate envelopes end-to-end. Works as function or class method.
The result inherits configuration options (such as `is_hold`, `is_fold_over`, etc.)
from the first envelope.

    my $chain = concat($e1, $e2, $e3);

## min\_value($samples)

Returns the minimum value of the envelope. Exact for plain curves; estimated by
sampling about `$samples` points (default 1024) when a morpher is active.

## max\_value($samples)

Returns the maximum value, in the same way as [min\_value](#min_value-samples).

## to\_hash

Serialize the envelope to a hash reference containing `def`, flags, and
`morpher_formula`. Suitable for JSON encoding. A Perl `morpher` callback is not
included.

    my $h = $e->to_hash;
    # { def => [...], is_morph => 1, morpher_formula => 'smoothstep', ... }

## from\_hash

Reconstruct an envelope from a hash reference (as produced by ["to\_hash"](#to_hash)):

    my $e = Math::SegmentedEnvelope->from_hash($h);

# SERIALIZATION & STORABLE

`Math::SegmentedEnvelope` supports [Storable](https://metacpan.org/pod/Storable) serialization natively via
`STORABLE_freeze` and `STORABLE_thaw` hooks:

    use Storable qw(freeze thaw dclone);

    my $frozen = freeze($e);
    my $thawed = thaw($frozen);
    my $cloned = dclone($e);

For JSON or custom storage, use ["to\_hash"](#to_hash) and ["from\_hash"](#from_hash).

A Perl `morpher` callback cannot be serialized and is dropped: the restored
envelope falls back to the default morpher until you set the callback again.
Use `morpher_formula` for envelopes that need to be stored.

# EXPORTED FUNCTIONS

## env(...)

Shortcut for `Math::SegmentedEnvelope->new(...)`.

## adsr($attack, $decay, $sustain, $release, %opts)

ADSR envelope. `$sustain` is a fraction of peak (0-1). Options: `peak`,
`sustain_time`, `attack_curve`, `decay_curve`, `release_curve`, plus
standard envelope options.

## perc($attack, $decay, %opts)

Percussive envelope (attack to peak, decay to zero). Options: `peak`,
`attack_curve`, `decay_curve`.

## asr($attack, $sustain\_time, $release, %opts)

Attack-Sustain-Release envelope. Options: `peak`, `attack_curve`,
`release_curve`.

## concat(@envelopes)

Concatenate envelopes. See ["TRANSFORMATION METHODS"](#transformation-methods).

## morpher\_formulas()

Returns predefined morpher names. See ["ACCESSOR METHODS"](#accessor-methods).

## spline(\\@times, \\@values, %opts)

Create a smooth Catmull-Rom spline envelope through control points. Each
control point is a (time, value) pair. The spline passes exactly through
all control points.

    use Math::SegmentedEnvelope 'spline';

    my $e = spline(
        [0, 0.3, 0.7, 1.0],    # times
        [0, 1.0, 0.2, 0.8],    # values
        resolution => 16,        # segments per span (default: 8)
        tension    => 0.0,       # 0=Catmull-Rom, 1=flat at each point (default: 0)
    );

Also works as a class method: `Math::SegmentedEnvelope->spline(...)`.
Accepts standard envelope options (`is_morph`, `morpher_formula`, etc.).

## from\_samples(\\@values, $duration)

Create an envelope from sampled values. See ["TRANSFORMATION METHODS"](#transformation-methods).

## bundle($name => $envelope, ...)

Group envelopes to evaluate them together. See
["Math::SegmentedEnvelope::Bundle"](#math-segmentedenvelope-bundle).

# EXAMPLES

More than 120 example scripts, from audio synthesis to OpenGL, are in the `eg`
directory of the distribution.

## Audio note envelope

    use Math::SegmentedEnvelope qw(adsr);

    # A key held for 1.5 seconds, as amplitudes for 44100 Hz audio
    my $sr   = 44100;
    my $env  = adsr(0.01, 0.1, 0.7, 0.3)->release_at(1.5);
    my @amps = $env->table(int($env->duration * $sr));

## LFO wavetable

    use Math::SegmentedEnvelope 'env';

    my $lfo = env(
        [[0, 1, 0, -1, 0], [0.25, 0.25, 0.25, 0.25], [2, -2, 2, -2]],
        is_morph => 1,
    );
    my @wavetable = $lfo->table(1024, 1);  # one cycle, 1024 samples

## Ping-pong envelope

    use Math::SegmentedEnvelope qw(perc concat);

    my $up   = perc(0.01, 0.5);
    my $down = $up->reverse;
    my $pingpong = concat($up, $down);

## Animating several properties

    use Math::SegmentedEnvelope qw(env bundle);

    my $pose = bundle(
        x       => env([[0, 300], [0.5], [1]], morpher_formula => 'back_out', is_hold => 1),
        opacity => env([[0, 1], [0.2], [1]], is_hold => 1),
    );
    for my $frame (0 .. 30) {
        my ($x, $opacity) = $pose->at($frame / 60);
        # ... draw the frame ...
    }

## Custom morpher formula

    my $e = env(
        [[0, 1, 0], [0.5, 0.5], [1, 1]],
        is_morph => 1,
        morpher_formula => 't * t * (3 - 2 * t)',  # smoothstep
    );
    printf "Backend: %s\n", $e->morpher_jit_backend;  # "tcc", "x86", or "builtin"

# Math::SegmentedEnvelope::Static

The code reference returned by ["static"](#static).

    my $s = $e->static;
    my $value = $s->(0.5);
    my $value = $s->call(0.5);    # the same as a method

# Math::SegmentedEnvelope::Bundle

Several named envelopes evaluated together: the coordinates of a path, the
channels of a color, the parameters of a voice. Made by [bundle](#bundle-name-envelope)
or `Math::SegmentedEnvelope::Bundle->new(...)`.

    my $path = bundle(x => $ex, y => $ey, z => $ez);

    my ($x, $y, $z) = $path->at(0.5);
    my $vertices    = $path->packed_table('f32', 256);    # x y z x y z ...

A bundle refers to the envelopes it was given, so later changes to them show up
in it. Each keeps its own duration and flags: set `is_hold` on those that should
stay at their last level while longer ones go on.

- at(@times)

    Values of all envelopes, in the order they were given, for each time in turn.

- at\_hash($t)

    The values at one time as a hash reference keyed by name.

- table($size, $cycles, $from, $to)
- packed\_table($format, $size, $cycles, $from, $to)

    Like ["table"](#table) and ["packed\_table($format, $size, $cycles, $from, $to)"](#packed_table-format-size-cycles-from-to), with
    `$size` rows of one value per envelope. `$to` defaults to the longest duration.

- duration

    The longest duration.

- names

    The names, in order.

- envelope($name)

    The envelope with that name, or `undef`.

# OPERATOR OVERLOADING

`Math::SegmentedEnvelope` overloads the following operators:

- **&{}** - Callable as a code reference:

        my $val = $e->(0.5);   # equivalent to $e->at(0.5)

- **+** - Offset or addition:

        my $shifted = $e + 0.5;   # equivalent to $e->offset(0.5)
        my $sum     = $e1 + $e2;  # equivalent to $e1->add($e2)

- **-** - Subtraction or negation:

        my $shifted = $e - 0.2;   # equivalent to $e->offset(-0.2)
        my $diff    = $e1 - $e2;  # equivalent to $e1->add($e2->scale(-1))
        my $inv     = 1 - $e;     # invert envelope shape

- **\*** - Scaling or multiplication:

        my $louder  = $e * 1.5;   # equivalent to $e->scale(1.5)
        my $ringmod = $e1 * $e2;  # equivalent to $e1->multiply($e2)

- **neg** - Invert sign:

        my $neg = -$e;            # equivalent to $e->scale(-1)

- **""** - Stringification:

        print "$e\n";  # Math::SegmentedEnvelope(segments=4, duration=1.2s)

# THREADS

Envelopes, static evaluators and bundles are not copied into new threads. Create the ones
a thread needs inside that thread, and do not return them from it, share them or
put them in a [Thread::Queue](https://metacpan.org/pod/Thread%3A%3AQueue): pass [to\_hash](#to_hash) data instead.

# AUTHOR

Yegor Korablev <egor@cpan.org>

# LICENSE

This is free software; you can redistribute it and/or modify it under
the same terms as Perl itself.
