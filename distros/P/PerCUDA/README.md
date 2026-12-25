# NAME

PerCUDA - Write GPU kernels in Perl and run them with CUDA or in pure Perl

# SYNOPSIS

    use PerCUDA qw(configure array);

    # A kernel is a sub: its body runs once per element of the grid, on the GPU.
    sub matmul :GPU ($a, $b, $c, $n) {
        my ($i, $j) = thread_index();    # this thread's element
        my $sum = 0.0;
        for (my $k = 0; $k < $n; $k++) {
            $sum += $a->[$i][$k] * $b->[$k][$j];
        }
        $c->[$i][$j] = $sum;
    }

    my $m = [ [ 1 .. 3 ], [ 4 .. 6 ], [ 7 .. 9 ] ];
    my $product = matmul($m, $m, [], 3);                # [ [ 30, 36, 42 ], ... ]
    my $same    = matmul(a => $m, b => $m, n => 3);     # named; outputs may be omitted

Nothing else needs saying: the types (float arrays, `$n` an int as a loop
bound), the grid (2-dimensional because `thread_index()` gives two values, the shape of
`$a`), the result (the written `$c`) and the engine (the GPU when there is
one, otherwise perl, with the same results) all have defaults. Options go in
a hash after the types, if any:

    sub blur :GPU(float, float, { check => 1 }) ($in, $out) { ... }

Options known only at run time apply to all the `:GPU` subs of a package,
and device arrays keep data on the GPU between calls:

    configure(engine => $ARGV[0], precision => 'double');

    sub decay :GPU ($u, $rate) { my ($i, $j) = thread_index(); $u->[$i][$j] *= 1.0 - $rate }

    my $u = array([ map { [ (1) x 512 ] } 1 .. 512 ]);    # double, on the device
    decay($u, 0.01) for 1 .. 100;
    my $total = $u->sum;

# DESCRIPTION

PerCUDA lets you write GPU kernels in Perl. The kernel source is translated
into CUDA C++, compiled with NVRTC for the device's own architecture, and
launched through [CUDA::DriverAPI](https://metacpan.org/pod/CUDA%3A%3ADriverAPI). Compiled code is cached on disk. The
same kernel can also run in the perl interpreter, with the same results, so
scripts can be developed and tested on machines without a GPU.

    kernel (Perl) -> AST -> CUDA C++ -> NVRTC -> cubin (cached) -> CUDA::DriverAPI -> GPU
                         -> Perl (thread loops, GPU semantics) -> perl interpreter

The kernel body runs once per thread, like the body of nested loops over
the grid that runs in parallel. Each thread reads its index with
`my ($i, $j) = thread_index();` and may read the grid size with
`my ($ni, $nj) = grid_size();` (see ["Thread index"](#thread-index)). The grid has as many
dimensions (1 to 3) as `thread_index()` gives values, and its size is
given by the `size` option (by default the shape of an array argument).

This is a rebuild of the framework described in "PerCUDA: CUDA Binding
Framework for Perl" (Fukumoto and Ishiura, IEICE Technical Report, 2014) and
"Perl meets GPU" (Perl Advent Calendar 2013).

# METHODS

- `PerCUDA->new(%args)`

    Every option is checked when it is given (here, in `configure` and in a
    `:GPU` attribute, not at the first call), and a wrong value or an unknown
    option name dies with a `PerCUDA:` message (listing the valid options). An
    undefined value counts as not given. Removed options are reported by name.

    - `source` (required): the kernel, a sub (`\&name` or
    `sub (...) { ... }`; see ["KERNEL SUBS"](#kernel-subs)). A string also works (see
    ["STRING KERNELS"](#string-kernels)).
    - `argument`: `[ name => type, ... ]`, the types of some
    parameters (any order); the others get defaults (see ["Types"](#types)). Types are
    `int`, `float` and `double` (or `i`, `f` and `d` for short). A
    parameter used with subscripts in the kernel is an array (up to 3
    dimensions); otherwise it is a scalar.
    - `size`: the grid size. Either the name of the array argument whose
    shape it is, the name of an `int` scalar argument (a 1-dimensional grid of
    that size), or a list of sizes, each an integer or the name of an `int`
    scalar argument, e.g. `size => [ 'n', 3 ]`. The scalar and list forms
    let every array start empty, e.g. a kernel that only generates data. A
    list must have as many sizes as `thread_index()` gives values (a kernel
    without `thread_index()` or `grid_size()` takes its dimensions from the
    list, otherwise it is 1-dimensional).

        By default, each `run` takes the shape of the first array passed non-empty
        among: the arrays the kernel reads that have at least as many dimensions as
        the grid, the other arrays with that many (in declaration order within
        each group; arrays with fewer dimensions only when no array has enough).
        When all of them are empty, `run` dies instead of running no thread.
        So the output can come first and be passed empty, as in `run([], $in)`.
        Give `size` when the grid is not the shape of the first input, e.g. a
        kernel whose first input is a lookup table.

    - `returns`: array arguments returned by `run` (default: every array
    the kernel writes, in declaration order; `returns => []` returns
    nothing). On the GPU, each nested array or ndarray in `returns` is copied
    back after the run. When every array in `returns` is a device array, `run` returns
    without waiting for the kernel, and a kernel error surfaces at the next
    `get` or reduction instead (with `returns => []`, `run` waits).
    - `constant`: `{ NAME => number, ... }`, constants of the kernel
    in addition to those of the sub's package (`use constant NAME =` ...>),
    which a kernel sub sees as barewords; `constant` takes precedence. Each
    `NAME` (or `$NAME`) in the kernel is replaced by the number: an integer in
    32-bit range becomes an int literal, anything else a float literal (of the
    `precision`): a constant keeps the number it is in Perl, so 3000000000 is
    not wrapped as the same literal in the kernel would be. Give a 32-bit pattern
    such as a hash constant as the negative int it stands for (`0x9e3779b9 -
    2**32`). A different value compiles a different kernel.
    - `engine`: `gpu` or `perl`. When omitted, `$ENV{PERCUDA_ENGINE}`
    if set and not empty (as Taichi's `TI_ARCH`; a value other than `gpu` or
    `perl` dies, naming the variable), otherwise the GPU if [CUDA::DriverAPI](https://metacpan.org/pod/CUDA%3A%3ADriverAPI)
    and a CUDA device are available, else perl. `gpu` dies without a usable GPU.
    - `precision`: `single` (default) or `double`, on both engines. The
    type of float literals and of locals inferred as floating point (`float` and
    `double` data keep their declared type). `single` is faster on the GPU.
    - `mode`: how closely the two engines agree (see
    ["DIFFERENCES BETWEEN ENGINES"](#differences-between-engines)):
        - `fast`: each engine as fast as it can be. The perl engine skips single
        precision rounding and 32-bit integer wrapping, so results differ slightly.
        Device arrays still hold the values given to `array`, `set` and `fill` as
        the GPU stores them (kernels of every mode share them), but what a `fast`
        kernel stores into one is not rounded.
        - `compat` (default): the GPU stays as fast as `fast`; the perl engine
        follows the GPU semantics, which makes it several times slower. Results are
        identical unless the kernel calls `exp`, `log`, `sin`, `cos`, `atan2` or
        `**` with a non-integer exponent: the GPU uses CUDA's functions and perl its
        own, which can differ by about 1 ulp per call.
        - `exact`: identical results, including those functions: both engines
        compute them with PerCUDA's own implementation ([PerCUDA::Math](https://metacpan.org/pod/PerCUDA%3A%3AMath)), accurate to
        about 1 to 3 ulp (more for `**` with large results; see [PerCUDA::Math](https://metacpan.org/pod/PerCUDA%3A%3AMath)).
        Kernels using them run slower on the GPU (about 1.4 times in single
        and 2.7 times in double precision for a kernel made of little else).
    - `perl_processes`: number of processes for the perl engine, or `max` for
    one per CPU the process may use (default 1); on Linux, `max` follows the
    CPUs the process may run on (as set by `taskset`) and a container's CPU
    limit. The rows of the grid (the first value of
    `thread_index()`) are dealt out to forked processes, which send back their
    rows of the arrays in `returns`; results are the same as with one process. Only
    kernels whose stores all use that value, unchanged, as the first index, and
    that read the arrays they write only at that index, are split; others run in
    one process, as does every kernel on a system without a real `fork`
    (Windows). Forking and sending the rows back take
    time, so quick kernels, and kernels that do little per element of large
    arrays, run slower than in one process.
    - `check`: true to check every array index (default off). An index out
    of range on either engine makes `run` die with the array, the dimension, the
    index, the valid range, the kernel line and the thread (by the names
    `thread_index()` gives it, or `(thread index 0, 1)` for a kernel
    without `thread_index()`), e.g.

            PerCUDA: index out of range at kernel line 3: $in, dimension 1, index 3 is not in 0 .. 2 (thread $i=0, $j=1)

        Indices are truncated toward zero first, as in C. When several accesses are
        out of range, the GPU reports one of them (threads run in parallel) and perl
        the first in its order; the contents of the arrays in `returns` are then
        unspecified. Checking slows kernels down (about 3 times for a stencil on the
        GPU, 4 times on the perl engine) and costs nothing when off.

    - `cache_dir`: directory of compiled kernels. When omitted (or empty),
    `$ENV{PERCUDA_CACHE_DIR}` if set, otherwise `$ENV{XDG_CACHE_HOME}/percuda`
    if set, otherwise `~/.cache/percuda` (the home directory is `$ENV{HOME}`,
    else the one in the password database); an empty variable counts as unset.
    Without any of these there is no disk cache: kernels are compiled every time
    rather than kept in a directory shared with other users, who could plant
    kernels there. A broken entry is compiled again on the first run.
    - `device`: CUDA device ordinal, a non-negative integer (default 0).
    Runners on the same device share one CUDA context. With the engine left to
    automatic selection, a `device` that is given but does not exist dies when
    CUDA is usable (a typo is not a reason to run on the CPU). Only when there is
    no usable CUDA at all (no [CUDA::DriverAPI](https://metacpan.org/pod/CUDA%3A%3ADriverAPI), no driver, no device) does the
    perl engine run whatever the `device`, so that the same script works on a
    machine without a GPU. `engine => 'perl'` ignores the device.

- `$runner->run(@values)`
- `$runner->run(name => $value, ...)`

    Runs the kernel with one value per declared argument, in order, or with
    named values in any order. With names, an array the kernel never reads (and
    that is not the `size`) may be left out: it starts empty. Array
    arguments are array references; an empty array reference takes the shape of
    the grid and is filled with zeros. Returns the arrays in `returns`
    (the first one in scalar context). The caller's arrays in `returns` are also updated
    in place.

    An array the kernel stores to at the thread index, unconditionally (as in
    `$o->[$i][$j] = ...` at the top level of the kernel), must have at least
    as many elements as the grid along the dimensions indexed by thread index,
    or `run` dies, naming the array (a smaller one would be written out of
    bounds). Larger arrays are fine, and so are empty ones, which take the shape
    of the grid. Arrays indexed in any other way (lookup tables, stores under a
    condition) are not checked: with `check` they are reported when accessed.

    When calling `run` repeatedly, passing the same output array every time is
    faster than a new `[]`: the GPU engine fills it in place, reusing its rows
    and scalars.

    Any array argument can also be a [PDL](https://metacpan.org/pod/PDL) ndarray, mixed freely with nested
    arrays. Dimensions are listed outermost first in PerCUDA, which is the
    reverse of `$ndarray->dims`: `$a->[$i][$j]` in a kernel is
    `$ndarray->at($j, $i)`. The GPU engine copies ndarrays without any
    per-element conversion, which makes it many times faster than nested arrays
    (see ["PERFORMANCE"](#performance)); an input ndarray of another type is converted as a
    nested array would be, except that PDL itself converts it (a `float` or
    `double` ndarray for an `int` argument is cut toward zero by PDL's `convert`,
    and PerCUDA does not look at the values; keep them within the int range). A
    returned ndarray is filled in place, fastest when it has the
    type of its argument (`long`, `float` or `double` for `int`, `float` or
    `double`); one of another type receives the values converted to its own
    type, and a view (a `slice` or `xchg`) writes through to its parent. An
    empty one takes the shape of the grid. Bad values are not supported: an
    ndarray holding one makes `run` croak. The perl engine
    accepts ndarrays too, but unpacks them into nested arrays. PDL is never
    loaded by PerCUDA itself.

    Nested arrays must be rectangular: rows of different lengths, or a different
    number of dimensions than the kernel uses, make `run` croak on both engines.
    An array without elements (`[]`, `[[], []]`) counts as empty.

- `$runner->array($nested_or_ndarray, type => $type)`
- `$runner->array(type => $type, dims => \@dims)`

    Returns a [PerCUDA::Array](https://metacpan.org/pod/PerCUDA%3A%3AArray) that stays with the runner's engine between runs:
    in device memory on the GPU, as a nested array already converted to `$type`
    on the perl engine. It is made from a nested array or ndarray (copied), or
    filled with zeros in the shape `@dims` (outermost first). Any runner on the
    same engine accepts it in place of an array argument of the same type and
    number of dimensions. `type` is optional: an ndarray of an integer type
    (`byte`, `long`, `indx`, ...) makes an `int` array, one of `float` or
    `double` keeps its type, and anything else is a `float` (a `double` with
    `precision => 'double'`), like the default type of a kernel sub's arrays.
    Only `type` and `dims` are accepted. With data, `dims` is optional and must
    equal the shape of the data (outermost first), or the call dies; it never
    reshapes.

    Runs use it in place: nothing is copied, a kernel that writes it changes it
    (whether or not it is in `returns`), and `run` returns it when it is in `returns`
    without copying the result back. On the GPU, `run` then returns before the
    kernel finishes, and errors surface at the next `$array->get` or
    `synchronize`. Copy the contents back with `$array->get`. This removes
    the transfers from repeated runs on the same data:

        my $cur  = $life->array($board, type => 'int');
        my $next = $life->array(type => 'int', dims => [ 1024, 1024 ]);
        for (1 .. 1000) {
            $life->run($cur, $next);
            ($cur, $next) = ($next, $cur);
        }
        my $final = $cur->get;

    The same array cannot be passed for two arguments when the kernel writes
    either of them. `$array->set($data)` replaces its contents,
    `$array->fill($value)` sets every element, `$array->copy_from($other)`
    copies another array (on the GPU, without leaving the device) and
    `$array->clone` makes a copy; see [PerCUDA::Array](https://metacpan.org/pod/PerCUDA%3A%3AArray).

    Device arrays also reduce all their elements, on the engine that holds
    them: `$array->sum`, `$array->min`, `$array->max`,
    `$array->argmin` and `$array->argmax` (the index of the first
    minimum or maximum, outermost first, e.g. `[ $i, $j ]`). The order of the
    operations is fixed, so even floating point sums are identical on both
    engines (except with `mode => 'fast'`, where perl sums in its own
    order). Integer sums are exact up to 64 bits; `min` and `max` ignore nan
    unless every element is nan; reductions of an empty array give 0 (`sum`)
    or undef.

        my $hit = $runner->array(type => 'int', dims => [$samples]);
        $runner->run($hit, $seed);              # $hit->[$i] = random(...) < ... ? 1 : 0
        my $pi = 4 * $hit->sum / $samples;

- `PerCUDA->context(%args)`

    Returns a [PerCUDA::Context](https://metacpan.org/pod/PerCUDA%3A%3AContext): `$context->kernel(%more)` is
    `PerCUDA->new(%args, %more)`, and `$context->array(...)` makes device
    arrays without a kernel. The engine is chosen once, so every kernel and
    array of a context is on the same engine.

- `$runner->arguments`

    The arguments in the order of `run`, with their types:
    `(name => type, ...)`, e.g. to check the default types of a kernel sub.

- `$runner->engine`, `$runner->cuda_source`, `$runner->perl_source`

    The engine in use, and the generated CUDA C++ and Perl code.

- `$runner->device`

    The GPU the runner uses, or undef on the perl engine:
    `{ ordinal => 0, name => 'NVIDIA GeForce RTX 4070 SUPER', compute_capability => '8.9', total_memory => $bytes, free_memory => $bytes }`.

- `PerCUDA->devices`

    Every usable CUDA device, described as by `device`, e.g. to choose the
    `device` option; empty without CUDA::DriverAPI or a GPU. Listing opens the
    CUDA context of every device (kept for later runners).

- `$runner->synchronize`

    Waits until the GPU has finished all the work queued so far (runs on device
    arrays, `fill`, `copy_from`), and reports a kernel error. Use it before
    reading a clock. On the perl engine it does nothing, since runs finish before
    they return. All runners on a device share it, so any of them waits for all.

# FUNCTIONS

For `:GPU` subs, called as `PerCUDA::name(...)` or imported, like
[Getopt::Long](https://metacpan.org/pod/Getopt%3A%3ALong)'s `Configure` (`use PerCUDA qw(configure array runner synchronize)`):

- `configure(%args)`
- `use PerCUDA { %args }`

    Options of `new` (but the per-kernel `source`, `argument`,
    `size` and `returns`) for every `:GPU` sub of the calling package, decided
    at run time, e.g. `configure(engine => $engine, precision => 'double')`
    (the global settings of Taichi's `ti.init`, per package). The options are
    checked, and the engine is chosen, once, here. The options in a sub's attribute take precedence (except
    `engine` and `device`). A `:GPU` sub builds its runner at its first call,
    and again after the next `configure`. The import form configures when the
    module is compiled, as `use Getopt::Long qw(:config ...)` does. Returns the
    [PerCUDA::Context](https://metacpan.org/pod/PerCUDA%3A%3AContext) it makes (or takes, as `configure($context)`).

- `array(...)`

    A device array (as `$runner->array`) on the engine and with the
    precision of the calling package's configuration, so that its `:GPU` subs
    accept it.

- `runner(\&name)`

    The runner of a `:GPU` sub, e.g. for `->arguments`, `->engine` or
    `->cuda_source`.

- `synchronize()`

    `$runner->synchronize` on the engine of the calling package's
    configuration.

# KERNEL SUBS

A kernel can be written as a Perl sub with a signature of plain scalars,
whose body is in the kernel language. The signature gives the arguments and
the order of `run`. Pass the sub to `new` as `source => \&name` or
`source => sub (...) { ... }`:

    use PerCUDA;

    sub saxpy ($a, $xs, $ys, $out) {
        my $i = thread_index();
        $out->[$i] = $a * $xs->[$i] + $ys->[$i];
    }
    my $runner = PerCUDA->new(source => \&saxpy);
    my $result = $runner->run(2, [ 1, 2 ], [ 10, 20 ], []);    # [ 12, 24 ]

or give it the `:GPU` attribute, and calling it runs the kernel (calling it
is `$runner->run(@_)`):

    sub saxpy :GPU ($a, $xs, $ys, $out) {
        my $i = thread_index();
        $out->[$i] = $a * $xs->[$i] + $ys->[$i];
    }
    my $result = saxpy(2, [ 1, 2 ], [ 10, 20 ], []);

## Types

A kernel sub needs no types: each parameter without one gets a default.
Arrays are `float` (`double` with `precision => 'double'`), and so are
scalars, except those used where CUDA needs an integer, which are `int`: in
an array index, as an operand of `%` or a bit operation, as an argument of
`random()`, as the bound of a loop over an int, or as a `size`. A scalar
only compared with the thread index (`return if $i >= $n`) stays a
float, which is exact up to 2\*\*24 in single precision: declare it `int` for
larger sizes. Parameters are
told apart from variables of the kernel by scope, not by name: a `my $s`
that has the name of a parameter does not change the parameter's type. Single
precision is the default because consumer GPUs run `double` many times
slower. `$runner->arguments` lists the types in use. Give the others in
`argument => [ name => type, ... ]` (any order, any subset), or all of
them, in order, in the `:GPU` attribute:

    my $assign = PerCUDA->new(source => \&assign, argument => [ label => 'int', changed => 'int' ]);

    sub add :GPU(float, float, float) ($a, $b, $out) { ... }

## Options

The `:GPU` attribute takes the types, if any, then a hash of the options of
`new`, written as for `new` (`argument`, `size`, `returns`,
`constant`, `precision`, `mode`, `engine`, `check`, `perl_processes`,
`cache_dir` and `device`), like a function signature followed by keyword
arguments in Numba's `@cuda.jit`:

    use constant SCALE => 0.5;

    sub scale :GPU({ precision => 'double' }) ($in, $out) {
        my $i = thread_index();
        $out->[$i] = $in->[$i] * SCALE;
    }
    sub table :GPU(int, int, { size => [ 'n', 3 ] }) ($out, $n) {
        my ($i, $j) = thread_index();
        $out->[$i][$j] = $i * 10 + $j;
    }

    my $scaled = scale([ 1, 2, 3 ], []);    # [ 0.5, 1, 1.5 ]
    my $t      = table([], 2);              # [ [ 0, 1, 2 ], [ 10, 11, 12 ] ]

The hash is evaluated when the sub is compiled, so its values are literals
(barewords are strings, including the type names `int`, `float` and `double`, as in
`:GPU({ argument => [ n => int ] })`), not variables. Options known only at run time (an
engine from `@ARGV`, say) go to `configure`, which sets them
for all the `:GPU` subs of the package; `array` makes device
arrays to match:

    my ($engine, $n) = @ARGV;
    configure(engine => $engine, precision => 'double');

    sub step :GPU ($u, $v, $r) { ... }

    my ($u, $v) = map { array(dims => [ $n, $n ]) } 1 .. 2;
    for (1 .. 100) { step($u, $v, 0.24); ($u, $v) = ($v, $u) }

Anything not given (`size`, `returns`) is inferred as for `new`.
Constants are best written with `use constant`, as barewords: `$NAME`
from `constant => { ... }` would need `our $NAME` to compile under
`strict`.

## Notes

In both forms, the sub is not sent to the GPU as a whole: its body is a
kernel, run once per element of the grid, in the kernel language (see
["KERNEL LANGUAGE"](#kernel-language)). It is read from the source file (when it is passed to
`new` or a `:GPU` sub is compiled), so it must be in a real file: a sub
declared in `perl -e` or a string `eval` cannot be a kernel (see
["STRING KERNELS"](#string-kernels)). It never runs as
Perl, so it cannot see variables outside the sub (pass them as arguments, or
use constants). `use PerCUDA` enables the `:GPU` attribute in the calling
package and imports `thread_index` and `grid_size` into it, so that the
body compiles under `strict` (called outside a kernel, they die). A sub
the package defines by either name before `use PerCUDA` is kept; one
defined after it replaces the import, with Perl's usual "Subroutine
redefined" warning. `use PerCUDA ()` does neither. The runner of a `:GPU` sub is built on the first
call; kernel line numbers in errors are lines of the file.
`runner(\&scale)` returns it, e.g. for `->array`,
`->arguments` or `->cuda_source`, and
`PerCUDA->new(source => \&scale, ...)` makes another one from the
attribute and the options given (which take precedence).

The declaration may be written as Perl allows: comments and line breaks
between the name, the attributes, the signature and the block (and inside the
parentheses of `:GPU(...)`), more attributes with or without a colon
(`sub f :GPU lvalue (...)`), and a package-qualified name (`sub Other::f
:GPU (...)` installs the sub in `Other`, which must `use PerCUDA` too). A
prototype given with `:prototype(...)` stays on the sub.

# THREADS, FORKS AND KERNEL FAULTS

- ithreads

    ithreads are not supported. A runner, a `:GPU` sub or a context used inside
    a thread (the interpreter clones them there) dies with
    `PerCUDA: ithreads are not supported: use PerCUDA in the main thread ...`;
    the main thread is not affected. Run kernels in the main thread, or use
    `perl_processes` (processes, not threads) for parallel work on the perl
    engine.

- fork

    A forked child cannot use the GPU once the parent has used it (a CUDA
    limitation): it dies with `CUDA objects cannot be used in a forked child
    process; call CUDA::DriverAPI-`device there>. Fork before the first use of the
    GPU, and let each child make its own runners, or use the perl engine in the
    children. The perl engine can be used after a fork. `perl_processes` manages
    its own workers and is not affected.

- kernel faults

    A GPU kernel that faults (an illegal memory access, say, which `check => 1`
    turns into an ordinary error) leaves CUDA in a sticky error state: `run`
    dies, and so does every later call on the GPU in that process, in every runner
    and device array of the device, because all runners for a device share one
    CUDA context. Only a new process recovers; the perl engine is not affected.

# STRING KERNELS

Where a kernel sub cannot be read from a file (`perl -e`, a string
`eval`, a REPL) or the kernel is generated by a program, `source` can be
the body as a string. `argument` is then required and gives every
parameter with its type, in the order of `run`, since nothing else names
them:

    my $runner = PerCUDA->new(
        argument => [ in => 'float', out => 'float', s => 'float' ],
        source   => 'my $i = thread_index(); $out->[$i] = $in->[$i] * $s;',
    );

Everything else works as for a kernel sub; constants are only those of
`constant`.

# KERNEL LANGUAGE

## Thread index

    my ($i, $j) = thread_index();    # this thread's index, one value per axis
    my ($ni, $nj) = grid_size();     # the grid size
    my $i = thread_index();          # 1-dimensional

No variable is declared for the kernel: it reads its index with `thread_index()` and
the grid size with `grid_size()`, as Numba's `cuda.grid(2)` and
`cuda.gridsize(2)` or Warp's `wp.tid()` do. The number of variables
(1 to 3) is the number of dimensions of the grid; when both appear, they
must give the same number. Each may appear once, as a statement of its own
at the top level of the kernel (not inside a block or the first part of a C-style `for`),
and the variables exist from there on. Any names will do, but not those of
arguments, and each name is declared once (a later `my` of the same name,
or the same name in both declarations, is an error); the last one runs along CUDA's x axis
(consecutive threads, coalesced access).

## Statements and expressions

- Scalars declared with `my`, scalar and array arguments
(`$a->[$i]->[$j]` or `$a->[$i][$j]`, up to 3 dimensions). Kernels
cannot declare arrays, hashes or strings. A scalar argument is a copy for each
thread, as on the GPU: assigning to it changes neither the caller's value nor
what other threads see.
- Operators: `+ - * / % **`, `++ --`,
`& | ^ ~ << >>`, `&& || ! and or not`, `== != < > <= >=`,
`?:` and assignment operators. As in Perl, `&&` and `||` (also `and` and
`or`) give the deciding operand, not 0 or 1, whatever the operands change
(`7 || $k++` is 7); the left operand is evaluated once. The regex operators
`=~` and `!~` are rejected, and so is `my` with a statement modifier
(`my $x = 5 if $i > 2`, undefined in Perl). An expression may not change a variable or
an array in one operand and use it in another (`$x + $x++`, `atan2($y++, $y)`),
since the GPU evaluates operands in no defined order; `&& || and or` and the
condition of `?:` come first, and an assignment may use its own target on
its right side (`$x = $x + 1`). `?:` cannot be assigned to.
- Control: `if`/`elsif`/`else`, `unless`, `for (;;)`,
`for my $i (A .. B)`, `while`, `until`, `last`, `next`, `return`
(ends the thread), and statement modifiers `if`/`unless`.
- Constants: a bareword such as `PI` (or `$PI`) is a constant from
`constant`, or from `use constant` in the package of a kernel sub.
- Functions: `sqrt`, `abs`, `int`, `exp`, `log`, `sin`, `cos`,
`atan2($y, $x)`, and POSIX's `floor` and `ceil`. As on the GPU, `sqrt`
of a negative number is nan and `log` of 0 is -inf instead of an error.
`**` with an integer exponent is repeated multiplication (identical on both
engines in every mode); with another exponent it is `pow`. A power of two
integer literals is evaluated by the compiler and read as the literal of its
value: `2 ** 31` is the int that the literal 2147483648 gives (a bit mask),
and a value beyond 32 bits (`2 ** 32`, `10 ** 10`) is a float literal
instead of an error. A power with a variable base wraps at 32 bits like any
int arithmetic.
- `random($seed, $k1, $k2, $k3)` (1 to 4 integer arguments): a uniform
random number in \[0, 1), with 24 random bits in single and 53 in double
precision. It is a counter-based generator: the same arguments always give
the same number, so pass what makes each draw distinct, e.g.
`random($seed, $i, $j, $step)`. It uses 32-bit integer arithmetic only (a
chain of Chris Wellons' triple32 hash), so both engines give the same numbers
for the same int arguments in every mode. A float argument is converted to an
int as on the GPU (truncated, saturated at the int range, nan as 0) on both
engines; with `mode => 'fast'`, a float argument computed by the kernel
(`random($x * 1.5)`) skips single precision rounding on perl, so it may
become another int and give another number. It is meant for simulations, not
for cryptography.

Local variables are typed by inference: a variable is an int unless a float
value is ever assigned to it. `/` always divides as floating point, as in
Perl.

Integer literals are 32-bit integers: from 2\*\*31 to 2\*\*32 - 1 (e.g. `0xFFFFFFFF`
for a hash constant) they wrap around to negative values, and larger ones are
an error. This holds even where the literal is used as a float: `$x / 2147483648`
divides by -2147483648, flipping the sign. Write `2147483648.0` (a decimal
point or an exponent makes a float literal) to get the number itself.
A leading zero means octal, as in Perl. Chained comparisons
(`$a < $b < $c`, which Perl evaluates as `$a < $b && $b < $c`) are
rejected; join them with `&&`.

# DIFFERENCES BETWEEN ENGINES

The perl engine runs Perl code generated from the same kernel and follows the
GPU semantics where Perl would differ:

- Single precision values (`float` data and, by default, float locals) are
rounded to single precision after every operation. The GPU code is compiled
without fused multiply-add, so floating point results match exactly in both
precisions.
- Integers wrap around at 32 bits, on the GPU too: the CUDA code avoids
C++'s undefined signed overflow, which the compiler could otherwise exploit.
- Division by zero gives inf, -inf or nan, and modulus by zero gives 0.
- Comparisons and `!` yield 0 or 1.
- Bit operations work on 32-bit signed integers. Shift amounts outside 0
to 31 shift every bit out: `<<` gives 0, and `>>` gives 0, or -1
for a negative value.
- Values are converted like C casts as the GPU performs them: in a
kernel, a float converted to int is truncated and saturated at the int range,
nan giving 0; an int compared with a float is converted to float first.
- The arrays and scalars passed to `run` (and to `array`, `set` and
`fill`) are converted as the GPU stores them, and a value that cannot be
stored is an error on both engines, reported at the caller. `int` values
are cut toward zero (3.7 gives 3, -0.5 gives 0) and must then fit in 32
bits: nan, inf, and numbers beyond -2147483648 .. 2147483647 croak, with the
message of [CUDA::DriverAPI](https://metacpan.org/pod/CUDA%3A%3ADriverAPI) (for example `Invalid i32 element [1]: 3000000000
(outside -2147483648..2147483647)`; a scalar says `value`, and an argument is
named). `float` and `double` values must be numbers: text that is not one
(`abc`, `12x`, an empty string) croaks too, and `float` values are rounded
to single precision. Only undef still counts as 0, in arrays and scalars. An
integer beyond 2\*\*53 (or a string of digits) is rounded to the nearest float
in one step, as the GPU engine does, not through a double first.
- The GPU engine indexes arrays with 32-bit integers, so an array (or device
array) with more than 2147483647 elements is refused with an error; the perl
engine has no such limit.
- Empty arrays are filled with zeros, and only the arrays in `returns` (by
default, every array the kernel writes) are changed for the caller (other
arrays are copied first when needed).
- `exp`, `log`, `sin`, `cos`, `atan2` and `**` with a non-integer
exponent: with
`mode => 'exact'`, both engines use [PerCUDA::Math](https://metacpan.org/pod/PerCUDA%3A%3AMath), which is built from
the operations above only, so results are bit for bit identical. Otherwise the
GPU uses CUDA's functions (`expf` relies on a hardware approximation that
cannot be reproduced elsewhere), and perl its own, about 1 ulp apart.

With `mode => 'fast'`, the perl engine skips the single precision
rounding, the 32-bit wrap and the saturating float to int conversions (the
GPU always saturates), so nan, inf and out of range values convert differently
there; loop bounds of `foreach` and `check` indices are still saturated.

Remaining differences:

- Without `check => 1`, out of range or negative array indices are
not checked: the GPU reads garbage and may overwrite other data, while perl
reads 0 (or counts negative indices from the end) and grows the array on
writes. Use `check` while developing a kernel.
- Perl keeps integral values as integers, so it loses the sign of a
negative zero. In `compat` and `exact` mode the perl engine gives the sign
of a zero result as the GPU does (`-0.0 * 1.0`, `-0.0 + -0.0`, `-$x`,
`0.0 / -2.0`, `**`, the sum of a reduction), at the cost of one test per
float operation; with `mode => 'fast'` it does not, and dividing by such
a zero gives inf instead of -inf.

# PERFORMANCE

On a GeForce RTX 4070 SUPER with a Core i7-14700F, a 1024 x 1024 single
precision matrix multiplication (`eg/benchmark.pl`) takes per `run` on the
GPU about 20 ms with nested arrays (13 ms when the output array is reused),
most of it converting the Perl arrays, and 2.2 ms with ndarrays, close to
hand-written CUDA. The perl engine takes 17 s with `perl_processes => 'max'`
(11 s with `mode => 'fast'`).

Repeated runs on the same data gain the most from device arrays. For
Conway's Game of Life on a 1024 x 1024 board (`author/bench-life.pl`), a
step takes 7.5 ms with nested arrays, 0.95 ms with ndarrays and 0.08 ms with
device arrays (`$runner->array`); the perl engine takes 250 ms with
`perl_processes => 'max'`.

The GPU engine skips work it can prove unnecessary: an output that every
thread overwrites (`$out->[$i][$j] = ...` with `thread_index()`'s
variables, at the top level of the kernel, before any `return`) is neither uploaded nor zero filled, and the
same array passed for two read-only arguments is uploaded once. Compiled
kernels and the CUDA context are reused, so only the first `new` and `run`
of a process pay for the CUDA initialization (about 0.15 s).

# EXAMPLES

`eg/` has samples of computations common in research, each checked against
a known answer (`eg/README.md` lists their methods, parameters and
references):

    perl eg/heat.pl [gpu|perl] [n] [steps]              # heat equation, FTCS
    perl eg/poisson-cg.pl [gpu|perl] [n] [tolerance]    # Poisson, conjugate gradient
    perl eg/gray-scott.pl [gpu|perl] [n] [steps] [image.pgm] [F] [k]    # reaction-diffusion
    perl eg/nbody.pl [gpu|perl] [bodies] [steps] [dt]   # gravity, leapfrog
    perl eg/ising.pl [gpu|perl] [L] [sweeps] [T ...]    # Ising model, Metropolis
    perl eg/black-scholes.pl [gpu|perl] [options] [seed]    # option pricing, closed form
    perl eg/mc-option.pl [gpu|perl] [paths] [seed]      # option pricing, Monte Carlo
    perl eg/kmeans.pl [gpu|perl] [points] [K] [seed]    # k-means clustering

Others:

    perl eg/matmul.pl [gpu|perl]
    perl eg/mandelbrot.pl [gpu|perl] [width] [max_iterations] > mandelbrot.pgm
    perl eg/benchmark.pl [gpu|perl] [n]
    perl eg/pi.pl [gpu|perl] [samples] [seed]       # Monte Carlo: random() and sum
    perl author/bench-life.pl [--size N] [--steps N] [--perl-processes N|max] [nested|ndarray|device|perl ...]
    perl author/bench-math.pl [--size N] [--perl-size N] [--runs N]    # every mode

# DEPENDENCIES

Perl 5.40 or later. The GPU engine needs [CUDA::DriverAPI](https://metacpan.org/pod/CUDA%3A%3ADriverAPI) with NVRTC (CUDA
12.0 or later) and an NVIDIA GPU; without them, kernels run on the perl
engine (`engine => 'gpu'` croaks with the reason). CUDA::DriverAPI
v0.1.0 or later is required for the GPU engine (its object API,
`CUDA::DriverAPI->device`, and the strict check of the values it is given);
older versions are reported as such. [PDL](https://metacpan.org/pod/PDL) is optional.

The perl engine needs a perl with 64-bit integers (`perl -V:ivsize` gives 8;
PerCUDA dies when loaded on any other perl). Its exact match with the GPU also
assumes that Perl numbers are doubles, as in a default build: on a perl built
with `-Duselongdouble` or `-Dusequadmath`, its results may differ from the
GPU in the last digits.

# VERSIONING

Versions follow [Semantic Versioning](https://semver.org/), written as
dotted versions (`v0.0.1`). Before `v1.0.0` the interface may still
change: a release that breaks compatibility raises the minor version
(`v0.1.0`), other releases the patch version. From `v1.0.0` on, only the
major version marks incompatible changes. Changes in the results of the perl
engine that make it agree with the GPU, as the engines are meant to, are
fixes. `Changes` marks every incompatible change with `Incompatible:`.

# SEE ALSO

[CUDA::DriverAPI](https://metacpan.org/pod/CUDA%3A%3ADriverAPI), [https://github.com/papix/CUDA-DriverAPI](https://github.com/papix/CUDA-DriverAPI),
[https://qiita.com/papix/items/fee3e60e21f2ab1f1c76](https://qiita.com/papix/items/fee3e60e21f2ab1f1c76),
[https://ist.ksc.kwansei.ac.jp/~ishiura/publications/T2014-01b.pdf](https://ist.ksc.kwansei.ac.jp/~ishiura/publications/T2014-01b.pdf)

# LICENSE

Copyright (C) papix.

This library is free software; you can redistribute it and/or modify
it under the same terms as Perl itself.

# AUTHOR

papix <mail@papix.net>
