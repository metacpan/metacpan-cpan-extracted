package Test2::Tools::FastCheck::Arbitrary::Float;

use v5.36;

# Ported from src/arbitrary/{double,float}.ts and
# src/arbitrary/_internals/helpers/{Double,DoubleOnly,Float,FloatOnly,FloatingOnly}Helpers.ts
#
# Floating point numbers are mapped to integers preserving their order: 0 is
# mapped to 0, the smallest positive value to 1, -0 to -1...

use Exporter 'import';
use Test2::Tools::FastCheck::Arbitrary::BigInt qw(int64);
use Test2::Tools::FastCheck::Arbitrary::Integer qw(integer);
use Test2::Tools::FastCheck::Util qw(
    INFINITY NEG_ZERO assert_unmappable fail is_integer is_neg_zero is_number max min
    parse_options
);

our @EXPORT_OK = qw(double float double_to_index index_to_double float_to_index index_to_float);

use constant NAN => INFINITY / INFINITY;

sub double_to_index ($d) {
    my $bits = unpack 'Q', pack('d', $d);
    return $bits >> 63 ? -($bits & (~0 >> 1)) - 1 : $bits;
}

sub index_to_double ($index) {
    return unpack 'd', pack('Q', $index < 0 ? (1 << 63) | (-$index - 1) : $index);
}

sub float_to_index ($f) {
    my $bits = unpack 'L', pack('f', $f);
    return $bits >> 31 ? -($bits & 0x7fffffff) - 1 : $bits;
}

sub index_to_float ($index) {
    return unpack 'f', pack('L', $index < 0 ? 0x80000000 | (-$index - 1) : $index);
}

my %DOUBLE = (
    label                          => 'fc->double',
    kind                           => 'a 64-bit float',
    is_valid                       => sub ($d) { $d == $d },
    max_value                      => 1.7976931348623157e308,
    to_index                       => \&double_to_index,
    from_index                     => \&index_to_double,
    build                          => \&int64,
    max_non_integer_value          => 4503599627370495.5,
    only_integers_after_this_value => 4503599627370496,
);

my %FLOAT = (
    label => 'fc->float',
    kind  =>
        q{a 32-bit float - you can convert any double to a 32-bit float with `unpack('f', pack('f', $double))`},
    is_valid                       => sub ($f) { $f == $f && unpack('f', pack('f', $f)) == $f },
    max_value                      => 2 ** 127 * (1 + (2 ** 23 - 1) / 2 ** 23),
    to_index                       => \&float_to_index,
    from_index                     => \&index_to_float,
    build                          => sub ($min, $max) { integer(min => $min, max => $max) },
    max_non_integer_value          => 8388607.5,
    only_integers_after_this_value => 8388608,
);

sub _any_floating ($type, $c) {
    my $label         = $type->{label};
    my $default_bound = $c->{no_default_infinity} ? $type->{max_value} : INFINITY;
    my ($min, $max) = ($c->{min} // -$default_bound, $c->{max} // $default_bound);

    $type->{is_valid}->($min) || fail("$label constraints.min must be $type->{kind}");
    $type->{is_valid}->($max) || fail("$label constraints.max must be $type->{kind}");

    my ($to_index, $from_index) = @$type{ qw(to_index from_index) };
    my $min_index = $to_index->($min) + ($c->{min_excluded} ? 1 : 0);
    my $max_index = $to_index->($max) - ($c->{max_excluded} ? 1 : 0);
    fail("$label constraints.min must be smaller or equal to constraints.max")
        if $max_index < $min_index;

    if ($c->{no_nan}) {
        return $type->{build}->($min_index, $max_index)
            ->map(
                $from_index,
                sub ($value) {
                    assert_unmappable(is_number($value));
                    $to_index->($value);
                }
            );
    }

    # NaN gets one extra index, on the side which is the furthest from zero
    my $nan_index = $max_index > 0 ? $max_index + 1 : $min_index - 1;

    return $type->{build}->(min($min_index, $nan_index), max($max_index, $nan_index))->map(
        sub ($index) { $index == $nan_index ? NAN : $from_index->($index) },
        sub ($value) {
            assert_unmappable(is_number($value));
            return $value != $value ? $nan_index : $to_index->($value);
        },
    );
}

# Avoid ranges mostly made of integers when they have to be rejected
sub _refine_constraints_for_floating_only ($type, $c) {
    my ($max_value, $max_non_integer_value, $only_integers_after) =
        @$type{ qw(max_value max_non_integer_value only_integers_after_this_value) };
    my ($min_excluded, $max_excluded) = map { !!$_ } @$c{ qw(min_excluded max_excluded) };
    my $default_bound = $c->{no_default_infinity} ? $max_value : INFINITY;
    my ($min, $max) = ($c->{min} // -$default_bound, $c->{max} // $default_bound);

    my $effective_min =
        $min_excluded
        ? (
            $min < -$max_non_integer_value
                ? -$only_integers_after
                : max($min, -$max_non_integer_value)
        )
        : $min == -INFINITY ? max($min, -$only_integers_after)
        : max($min, -$max_non_integer_value);

    my $effective_max =
        $max_excluded
        ? ($max > $max_non_integer_value ? $only_integers_after : min($max, $max_non_integer_value))
        : $max == INFINITY ? min($max, $only_integers_after)
        : min($max, $max_non_integer_value);

    return {
        min_excluded => $min_excluded || ($min != -INFINITY && is_integer($effective_min)),
        max_excluded => $max_excluded || ($max != INFINITY && is_integer($effective_max)),
        min          => is_neg_zero($effective_min) ? 0 : $effective_min,
        max          => $effective_max == 0 ? NEG_ZERO : $effective_max,
        no_nan       => $c->{no_nan},
    };
}

sub _floating ($type, @args) {
    my $c = parse_options(
        $type->{label},
        [ qw(min max min_excluded max_excluded no_default_infinity no_nan no_integer) ],
        \@args
    );

    # Not for the ones already being numbers: -0.0 + 0 is 0
    $_ = $_ + 0 for grep { defined && !is_number($_) } @$c{ qw(min max) };
    return _any_floating($type, $c) unless $c->{no_integer};

    my $only_integers_after = $type->{only_integers_after_this_value};

    return _any_floating($type, _refine_constraints_for_floating_only($type, $c))->map(
        sub ($value) {
            return
                $value == $only_integers_after ? INFINITY
                : $value == -$only_integers_after ? -INFINITY
                : $value;
        },
        sub ($value) {
            assert_unmappable(is_number($value));
            return
                $value == INFINITY ? $only_integers_after
                : $value == -INFINITY ? -$only_integers_after
                : $value;
        },
    )
        ->filter(sub ($value) { !is_integer($value) });
}

sub double (@args) { _floating(\%DOUBLE, @args) }

sub float (@args) { _floating(\%FLOAT, @args) }

1;
