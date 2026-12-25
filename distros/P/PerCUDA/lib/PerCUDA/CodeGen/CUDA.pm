package PerCUDA::CodeGen::CUDA;
use v5.40;
use PerCUDA::Analyzer qw(is_pure error);
use PerCUDA::Math;

# expressions are walked recursively, and a long sum (a + b + c ...) is
# already deeper than perl's recursion warning
no warnings 'recursion';

# Emits the kernel as CUDA C++ for NVRTC. Arrays are flattened in row-major
# order. The last Perl axis is mapped to CUDA's x axis,
# so that neighbouring threads touch neighbouring elements (coalesced access).

our $KERNEL_NAME = 'percuda_kernel';

my %CTYPE = (i => 'int', f => 'float', d => 'double');

# Signed overflow, shifts by 32 or more and out-of-range float to int
# conversions are undefined behavior in C++, which NVRTC may exploit when it
# can see constants (it folds a + 1 > a to true). The helpers give them the
# behavior of the hardware, which PerCUDA::Runtime reproduces on the perl
# engine: ints wrap around at 32 bits, shift amounts outside 0..31 shift every
# bit out, and float to int conversions saturate, with nan as 0.
my $PRELUDE = <<'C';
static __device__ inline int percuda_add(int a, int b) { return (int)((unsigned)a + (unsigned)b); }
static __device__ inline int percuda_sub(int a, int b) { return (int)((unsigned)a - (unsigned)b); }
static __device__ inline int percuda_mul(int a, int b) { return (int)((unsigned)a * (unsigned)b); }
static __device__ inline int percuda_neg(int a) { return (int)(0u - (unsigned)a); }
static __device__ inline int percuda_inc(int *p, int d) { return *p = percuda_add(*p, d); }
static __device__ inline int percuda_postinc(int *p, int d) { int old = *p; *p = percuda_add(old, d); return old; }
static __device__ inline int percuda_shl(int a, int n) { return (unsigned)n < 32u ? (int)((unsigned)a << n) : 0; }
static __device__ inline int percuda_shr(int a, int n) { return (unsigned)n < 32u ? a >> n : (a < 0 ? -1 : 0); }
static __device__ inline int percuda_f2i(float v) {    /* no double arithmetic: slow on most GPUs */
    return v != v ? 0 : v >= 2147483648.0f ? 2147483647 : v < -2147483648.0f ? (-2147483647 - 1) : (int)v;
}
static __device__ inline int percuda_f2i(double v) {
    return v != v ? 0 : v >= 2147483647.0 ? 2147483647 : v <= -2147483648.0 ? (-2147483647 - 1) : (int)v;
}
static __device__ inline long long percuda_f2ll(double v) {
    return v != v ? 0 : v >= 9223372036854775807.0 ? 9223372036854775807LL
         : v <= -9223372036854775808.0 ? (-9223372036854775807LL - 1) : (long long)v;
}
static __device__ inline long long percuda_mod(long long a, long long b) {
    if (b == 0 || b == -1) return 0;    /* b == -1 also avoids LLONG_MIN % -1 */
    long long r = a % b;
    if (r != 0 && ((r < 0) != (b < 0))) r += b;
    return r;
}
static __device__ inline int percuda_mod_i(int a, int b) {
    if (b == 0 || b == -1) return 0;    /* b == -1 also avoids INT_MIN % -1 */
    int r = a % b;
    if (r != 0 && ((r < 0) != (b < 0))) r += b;
    return r;
}
static __device__ inline int percuda_powi_i(int x, int n) {
    int r = 1;
    while (n > 0) { if (n & 1) r = percuda_mul(r, x); x = percuda_mul(x, x); n >>= 1; }
    return r;
}
static __device__ inline float percuda_powi_f(float x, int n) {
    float r = 1.0f;
    unsigned m = n < 0 ? -(unsigned)n : (unsigned)n;
    while (m) { if (m & 1) r *= x; x *= x; m >>= 1; }
    return n < 0 ? 1.0f / r : r;
}
static __device__ inline double percuda_powi_d(double x, int n) {
    double r = 1.0;
    unsigned m = n < 0 ? -(unsigned)n : (unsigned)n;
    while (m) { if (m & 1) r *= x; x *= x; m >>= 1; }
    return n < 0 ? 1.0 / r : r;
}
static __device__ inline int percuda_abs_i(int x) { return x < 0 ? percuda_neg(x) : x; }
/* random(): a counter-based generator; PerCUDA::Runtime::random_* is the same */
static __device__ inline unsigned int percuda_mix(unsigned int x) {    /* triple32 (Chris Wellons) */
    x ^= x >> 17; x *= 0xed5ad4bbu; x ^= x >> 11; x *= 0xac4c1b51u; x ^= x >> 15; x *= 0x31848babu; x ^= x >> 14;
    return x;
}
static __device__ inline unsigned int percuda_hash(int n, int k0, int k1, int k2, int k3) {
    unsigned int h = percuda_mix(0x9e3779b9u + (unsigned int)n);
    h = percuda_mix(h ^ (unsigned int)k0);
    if (n > 1) h = percuda_mix(h ^ (unsigned int)k1);
    if (n > 2) h = percuda_mix(h ^ (unsigned int)k2);
    if (n > 3) h = percuda_mix(h ^ (unsigned int)k3);
    return h;
}
static __device__ inline float percuda_random_f(int n, int k0, int k1, int k2, int k3) {
    return (float)(percuda_hash(n, k0, k1, k2, k3) >> 8) * 5.9604644775390625e-08f;    /* 2^-24 */
}
static __device__ inline double percuda_random_d(int n, int k0, int k1, int k2, int k3) {
    unsigned int h = percuda_hash(n, k0, k1, k2, k3);
    unsigned int l = percuda_mix(h ^ 0x85ebca6bu);
    return ((double)(h >> 5) * 67108864.0 + (double)(l >> 6)) * 1.1102230246251565e-16;    /* 2^-53 */
}
C

# mode => 'exact' uses PerCUDA::Math instead of CUDA's math functions, so that
# the perl engine can reproduce the results bit for bit.
#
# check => 1 routes every array access through percuda_at, which records
# the first out-of-range index in percuda_err (read back by the GPU engine)
# and points the access at a scratch variable instead.
sub new ($class, $analyzer, %opt) {
    return bless { an => $analyzer, portable => ($opt{mode} // 'compat') eq 'exact', check => $opt{check} ? 1 : 0 },
        $class;
}

my $CHECK_PRELUDE = <<'C';
static __device__ void percuda_fail(int *err, int id, int line, int axis, int index, int x, int y, int z) {
    if (atomicCAS(err, 0, 1) == 0) {
        err[1] = id; err[2] = line; err[3] = axis; err[4] = index; err[5] = x; err[6] = y; err[7] = z;
    }
}
template <typename T>
static __device__ T *percuda_at(T *base, T *scratch, int *err, int id, int line, int x, int y, int z, int rank,
                                int i0, int i1, int i2, int d0, int d1, int d2) {
    int idx[3] = { i0, i1, i2 };
    int dim[3] = { d0, d1, d2 };
    for (int k = 0; k < rank; k++) {
        if (idx[k] < 0 || idx[k] >= dim[k]) {
            percuda_fail(err, id, line, k, idx[k], x, y, z);
            *scratch = 0;
            return scratch;
        }
    }
    int flat = i0;
    if (rank > 1) flat = flat * d1 + i1;
    if (rank > 2) flat = flat * d2 + i2;
    return base + flat;
}
C

sub generate ($self) {
    my $an   = $self->{an};
    my @axes = $an->axes;

    my @params;
    for my $p (@{ $an->kernel_params($self->{check}) }) {
        if ($p->{kind} eq 'error') {
            push @params, 'int *percuda_err';
            next;
        }
        my $ctype = $CTYPE{ $p->{type} };
        if ($p->{kind} eq 'array') {
            my $arg   = $an->args->[ $p->{arg} ];
            my $const = $arg->{written} ? '' : 'const ';
            push @params, "$const$ctype *__restrict__ v_$p->{name}";
        }
        elsif ($p->{kind} eq 'size' || $p->{kind} eq 'offset') {
            push @params, "int percuda_$p->{name}";
        }
        else {
            push @params, "$ctype " . ($p->{kind} eq 'scalar' ? "v_$p->{name}" : $p->{name});
        }
    }

    my @prologue;
    for my $i (0 .. $#axes) {
        my $cuda  = (qw(x y z))[ $#axes - $i ];
        my $block = $i < $#axes ? "(blockIdx.$cuda + percuda_offset_$axes[$i])" : "blockIdx.$cuda";
        push @prologue, "int percuda_$axes[$i] = $block * blockDim.$cuda + threadIdx.$cuda;";
    }
    push @prologue, 'if (' . join(' || ', map { "percuda_$_ >= percuda_size_$_" } @axes) . ') return;';
    push @prologue, 'int percuda_scratch_i; float percuda_scratch_f; double percuda_scratch_d;' if $self->{check};

    my $body     = join '', map { $self->_stmt($_, 1) } @{ $an->ast->{body} };
    my $prologue = join '', map { "    $_\n" } @prologue;
    my $prelude  = $PRELUDE;
    $prelude .= PerCUDA::Math::c_prelude($body) if $self->{portable};
    $prelude .= $CHECK_PRELUDE                  if $self->{check};
    return "$prelude\nextern \"C\" __global__ void $KERNEL_NAME(" . join(', ', @params) . ") {\n$prologue$body}\n";
}

sub _ind ($level) { return '    ' x $level }

sub _block ($self, $block, $level) {
    my $inner = join '', map { $self->_stmt($_, $level + 1) } @{ $block->{body} };
    return "{\n$inner" . _ind($level) . "}";
}

sub _stmt ($self, $s, $level) {
    my $ind = _ind($level);
    my $t   = $s->{t};
    return '' if $t eq 'index';    # the thread index and grid size are set before the body
    if ($t eq 'my') {
        my $type = $s->{sym}{type};
        my $init = $s->{init} ? $self->_cast($type, $s->{init}) : '0';
        return "$ind$CTYPE{$type} $s->{sym}{cname} = $init;\n";
    }
    return $ind . $self->_expr($s->{e}) . ";\n"    if $t eq 'expr';
    return $ind . $self->_block($s, $level) . "\n" if $t eq 'block';
    if ($t eq 'if') {
        my @parts = map { 'if (' . $self->_expr($_->[0]) . ') ' . $self->_block($_->[1], $level) } @{ $s->{conds} };
        my $out   = $ind . join(' else ', @parts);
        $out .= ' else ' . $self->_block($s->{else}, $level) if $s->{else};
        return "$out\n";
    }
    if ($t eq 'while') {
        return $ind . 'while (' . $self->_expr($s->{cond}) . ') ' . $self->_block($s->{body}, $level) . "\n";
    }
    if ($t eq 'for') {
        my $init = $s->{init} ? $self->_stmt($s->{init}, $level + 1) : '';
        my $cond = $s->{cond} ? $self->_expr($s->{cond})             : '1';
        my $step = $s->{step} ? $self->_expr($s->{step})             : '';
        return
              "$ind\{\n$init"
            . _ind($level + 1)
            . "for (; $cond; $step) "
            . $self->_block($s->{body}, $level + 1)
            . "\n$ind}\n";
    }
    if ($t eq 'foreach') {

        # Perl evaluates the range once and the loop variable is a copy per iteration
        my $id = $self->{an}->new_id;
        my ($lo, $hi, $it) = ("percuda_lo$id", "percuda_hi$id", "percuda_it$id");
        my ($i1, $i2) = (_ind($level + 1), _ind($level + 2));
        return
              "$ind\{\n"
            . "${i1}int $lo = "
            . $self->_cast('i', $s->{from}) . ";\n"
            . "${i1}int $hi = "
            . $self->_cast('i', $s->{to}) . ";\n"
            . "${i1}for (long long $it = $lo; $it <= $hi; $it++) {\n"    # 64 bits: A .. 2147483647 ends
            . "${i2}$CTYPE{$s->{sym}{type}} $s->{sym}{cname} = (int)$it;\n" . "$i2"
            . $self->_block($s->{body}, $level + 2) . "\n"
            . "$i1}\n$ind}\n";
    }
    return "${ind}break;\n"    if $t eq 'last';
    return "${ind}continue;\n" if $t eq 'next';
    return "${ind}return;\n"   if $t eq 'return';
    error("unsupported statement '$t'", $s);
}

sub _cast ($self, $type, $e) {
    my $c    = $self->_expr($e);
    my $from = $self->{an}->type_of($e);
    return $c if $from eq $type;
    return "percuda_f2i($c)" if $type eq 'i';    # saturating, nan as 0 (a C cast is undefined there)
    return "(($CTYPE{$type})($c))";
}

sub _num ($self, $e) {
    if (!$e->{float}) {    # an int literal, also -2147483648 (whose positive part is no int)
        return $e->{value} == -2147483648 ? '(-2147483647 - 1)' : sprintf('%d', $e->{value});
    }
    my $double = $self->{an}->real eq 'd';

    # the literal as the precision rounds it: beyond its range inf, below it 0
    my $value = $double ? $e->{value} : unpack('f', pack('f', $e->{value}));
    return $double ? '__longlong_as_double(0x7ff0000000000000LL)' : '__int_as_float(0x7f800000)' if $value == 9**9**9;
    my $s = sprintf($double ? '%.17g' : '%.9g', $value);
    $s .= '.0' unless $s =~ /[.e]/;
    return $double ? $s : "${s}f";
}

sub _expr ($self, $e) {
    my $t = $e->{t};
    return $self->_num($e)  if $t eq 'num';
    return $e->{sym}{cname} if $t eq 'var';
    return $self->_elem($e) if $t eq 'elem';
    if ($t eq 'un') {
        if ($e->{op} eq '-') {
            return 'percuda_neg(' . $self->_expr($e->{e}) . ')' if $self->{an}->type_of($e) eq 'i';
            return '(-' . $self->_expr($e->{e}) . ')';
        }
        return '(!' . $self->_expr($e->{e}) . ')' if $e->{op} eq '!';
        return '(~' . $self->_cast('i', $e->{e}) . ')';
    }
    if ($t eq 'pre' || $t eq 'post') {
        my $var = $self->_expr($e->{e});
        if ($self->{an}->type_of($e->{e}) eq 'i') {
            my $d = $e->{op} eq '++' ? 1 : -1;
            return ($t eq 'pre' ? 'percuda_inc' : 'percuda_postinc') . "(&($var), $d)";
        }
        return $t eq 'pre' ? "($e->{op}$var)" : "($var$e->{op})";
    }
    if ($t eq 'cond') {
        my $type = $self->{an}->type_of($e);
        return
              '('
            . $self->_expr($e->{c}) . ' ? '
            . $self->_cast($type, $e->{a}) . ' : '
            . $self->_cast($type, $e->{b}) . ')';
    }
    return $self->_assign($e) if $t eq 'assign';
    return $self->_call($e)   if $t eq 'call';
    return $self->_bin($e)    if $t eq 'bin';
    error("unsupported expression '$t'");
}

sub _elem ($self, $e) {
    my $name = $e->{name};
    my @idx  = map { $self->_cast('i', $_) } @{ $e->{idx} };
    if ($self->{check}) {
        my $an    = $self->{an};
        my $rank  = @idx;
        my $type  = $e->{sym}{type};
        my ($id)  = grep { $an->args->[$_]{name} eq $name } 0 .. $#{ $an->args };
        my @t     = map  { $_ < $an->dim ? "percuda_$PerCUDA::Analyzer::AXES[$_]" : '0' } 0 .. 2;
        my @i     = map  { $idx[$_] // '0' } 0 .. 2;
        my @d     = map  { $_ < $rank ? "d_${name}_$_" : '0' } 0 .. 2;
        my $ctype = $CTYPE{$type};
        return
              "(*percuda_at(($ctype *)v_$name, &percuda_scratch_$type, percuda_err, $id, "
            . ($e->{line} // 0)
            . ", @{[ join ', ', @t ]}, $rank, @{[ join ', ', @i ]}, @{[ join ', ', @d ]}))";
    }
    my $flat = shift @idx;
    my $d    = 1;
    for my $i (@idx) {
        $flat = "($flat) * d_${name}_$d + ($i)";
        $d++;
    }
    return "v_${name}[$flat]";
}

sub _assign ($self, $e) {
    my $lhs  = $self->_expr($e->{lhs});
    my $type = $self->{an}->type_of($e->{lhs});
    my $op   = $e->{op};
    return "($lhs = " . $self->_cast($type, $e->{rhs}) . ')' if $op eq '=';
    if ($op eq '||=' || $op eq '&&=') {
        my $ref  = 'percuda_ref' . $self->{an}->new_id;
        my $rhs  = $self->_cast($type, $e->{rhs});
        my $body = $op eq '||=' ? "$ref ? $ref : ($ref = $rhs)" : "$ref ? ($ref = $rhs) : $ref";
        return "([&]($CTYPE{$type} &$ref) { return $body; }($lhs))" unless _pure_place($e->{lhs});
        return $op eq '||=' ? "($lhs ? $lhs : ($lhs = $rhs))" : "($lhs ? ($lhs = $rhs) : $lhs)";
    }
    my $bin = { t => 'bin', op => ($op =~ s/=\z//r), l => $e->{lhs}, r => $e->{rhs} };
    if (!_pure_place($e->{lhs})) {    # $a->[$i++] += 1 evaluates its index once
        my $ref = 'percuda_ref' . $self->{an}->new_id;
        my $var = { t => 'var', sym => { cname => $ref, type => $type } };
        $bin->{l} = $var;
        return "([&]($CTYPE{$type} &$ref) { return $ref = " . $self->_cast($type, $bin) . "; }($lhs))";
    }
    return "($lhs = " . $self->_cast($type, $bin) . ')';
}

# An element whose indices have no side effects (it can be evaluated twice).
sub _pure_place ($e) {
    return 1 unless $e->{t} eq 'elem';
    return !grep { !is_pure($_) } @{ $e->{idx} };
}

sub _call ($self, $e) {
    my $arg  = $e->{args}[0];
    my $type = $self->{an}->type_of($e);
    if ($e->{name} eq 'sqrt') {
        return ($type eq 'd' ? 'sqrt(' : 'sqrtf(') . $self->_cast($type, $arg) . ')';
    }
    if ($e->{name} eq 'abs') {
        my $fn = { i => 'percuda_abs_i', f => 'fabsf', d => 'fabs' }->{$type};
        return "$fn(" . $self->_expr($arg) . ')';
    }
    return $self->_cast('i', $arg) if $e->{name} eq 'int';
    if ($e->{name} eq 'random') {
        my @keys = map { $self->_cast('i', $_) } @{ $e->{args} };
        push @keys, '0' while @keys < 4;
        return "percuda_random_$type(" . scalar(@{ $e->{args} }) . ', ' . join(', ', @keys) . ')';
    }

    # floor and ceil are exact; exp, log, sin, cos and atan2 come from CUDA
    # (fastest) or from PerCUDA::Math (reproducible by the perl engine)
    my $name = $e->{name};
    my $args = join ', ', map { $self->_cast($type, $_) } @{ $e->{args} };
    return "percuda_${name}_$type($args)" if $self->{portable} && grep { $_ eq $name } @PerCUDA::Math::FUNCTIONS;
    return ($type eq 'f' ? "${name}f" : $name) . "($args)";
}

sub _bin ($self, $e) {
    my $op   = $e->{op};
    my $type = $self->{an}->type_of($e);
    my ($l, $r) = ($e->{l}, $e->{r});

    return '(' . $self->_cast($type, $l) . ' / ' . $self->_cast($type, $r) . ')' if $op eq '/';
    if ($op eq '%') {

        # 64-bit division is emulated on GPUs; int operands need only 32 bits
        if ($self->{an}->type_of($l) eq 'i' && $self->{an}->type_of($r) eq 'i') {
            return 'percuda_mod_i(' . $self->_expr($l) . ', ' . $self->_expr($r) . ')';
        }
        my @ops = map {
            $self->{an}->type_of($_) eq 'i'
                ? '(long long)(' . $self->_expr($_) . ')'
                : 'percuda_f2ll('
                . $self->_expr($_) . ')'
        } $l, $r;
        return "((int)percuda_mod($ops[0], $ops[1]))";
    }
    if ($op eq '**') {
        if ($self->{an}->type_of($r) eq 'i') {    # repeated multiplication, identical on both engines
            return "percuda_powi_$type(" . $self->_cast($type, $l) . ', ' . $self->_expr($r) . ')';
        }
        my $fn = $self->{portable} ? "percuda_pow_$type" : $type eq 'f' ? 'powf' : 'pow';
        return "$fn(" . $self->_cast($type, $l) . ', ' . $self->_cast($type, $r) . ')';
    }
    if ($op eq '<<' || $op eq '>>') {
        return
              ($op eq '<<' ? 'percuda_shl(' : 'percuda_shr(')
            . $self->_cast('i', $l) . ', '
            . $self->_cast('i', $r) . ')';
    }
    if ($op eq '&' || $op eq '|' || $op eq '^') {
        return '(' . $self->_cast('i', $l) . " $op " . $self->_cast('i', $r) . ')';
    }
    if ($op eq '||' || $op eq '&&') {

        # Perl returns the deciding operand, not a boolean
        my ($lt, $rt) = ($self->_cast($type, $l), $self->_cast($type, $r));
        if (!is_pure($l)) {    # the left operand is evaluated once, whatever it changes
            my $ref  = 'percuda_ref' . $self->{an}->new_id;
            my $body = $op eq '||' ? "$ref ? $ref : $rt" : "$ref ? $rt : $ref";
            return "([&]() -> $CTYPE{$type} { $CTYPE{$type} $ref = $lt; return $body; }())";
        }
        my $lc = $self->_expr($l);
        return $op eq '||' ? "($lc ? $lt : $rt)" : "($lc ? $rt : $lt)";
    }
    if ($type eq 'i' && ($op eq '+' || $op eq '-' || $op eq '*')) {
        my $fn = { '+' => 'percuda_add', '-' => 'percuda_sub', '*' => 'percuda_mul' }->{$op};
        return "$fn(" . $self->_expr($l) . ', ' . $self->_expr($r) . ')';
    }
    return '(' . $self->_expr($l) . " $op " . $self->_expr($r) . ')';
}

1;
