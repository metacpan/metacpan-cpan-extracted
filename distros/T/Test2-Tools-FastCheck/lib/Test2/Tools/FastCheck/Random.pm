package Test2::Tools::FastCheck::Random;

use v5.36;

# Ported from src/random/generator/Random.ts and from pure-rand v8.4.2:
# src/distribution/uniformInt.ts, src/distribution/uniformBigInt.ts

use Math::BigInt;
use Test2::Tools::FastCheck::Util qw(to_double);

use constant UINT64_MAX => ~0;

sub new ($class, $source_rng) { bless { rng => $source_rng->clone }, $class }

sub clone ($self) { (ref $self)->new($self->{rng}) }

sub get_state ($self) { $self->{rng}->can('get_state') ? $self->{rng}->get_state : undef }

# [0, $range_size[ with $range_size <= 2**32
sub _uniform ($rng, $range_size) {
    my $max_allowed = $range_size > 2 ? int(4294967296 / $range_size) * $range_size : 4294967296;
    my $delta       = $rng->next + 2147483648;
    $delta = $rng->next + 2147483648 while $delta >= $max_allowed;
    return $delta % $range_size;
}

# Integer in [$min, $max], for ranges as large as 2**54
sub next_int ($self, $min, $max) {
    my $rng        = $self->{rng};
    my $range_size = $max - $min;
    return _uniform($rng, $range_size + 1) + $min if $range_size <= 0xffffffff;

    my $num_values = $range_size + 1;
    my ($max_high, $max_low) = ($num_values >> 32, $num_values & 0xffffffff);
    my ($high, $low);

    do {
        $high = _uniform($rng, $max_high + 1);
        $low  = _uniform($rng, 4294967296);
    } while $high >= $max_high && ($high != $max_high || $low >= $max_low);

    # The original computes with doubles: it rounds after each addition
    return to_double(to_double(($high << 32) + $low) + $min);
}

# Same as next_big_int but computing with 64-bit integers only. The size of the
# range must fit into 64 bits.
sub next_int64 ($self, $min, $max) {
    my $rng  = $self->{rng};
    my $diff = $max - $min + 1;

    if ($diff <= 4294967296) {
        my $value = $rng->next + 2147483648;
        return $value + $min if $value < $diff;
        return $value % $diff + $min if $value + $diff < 4294967296;

        my $max_accepted = 4294967296 - 4294967296 % $diff;
        $value = $rng->next + 2147483648 while $value >= $max_accepted;

        return $value % $diff + $min;
    }

    my $draw = sub {
        my $high = $rng->next + 2147483648;
        ($high << 32) | ($rng->next + 2147483648);
    };

    my $value = $draw->();
    return $value + $min if $value < $diff;
    return $value % $diff + $min if $value <= UINT64_MAX - $diff;

    my $num_rejected = (UINT64_MAX % $diff + 1) % $diff;
    $value = $draw->() while $value > UINT64_MAX - $num_rejected;

    return $value % $diff + $min;
}

# Math::BigInt in [$min, $max]
sub next_big_int ($self, $min, $max) {
    my $rng            = $self->{rng};
    my $diff           = $max - $min + 1;
    my $num_values     = Math::BigInt->new(4294967296);
    my $num_iterations = 1;

    while ($num_values < $diff) {
        $num_values = $num_values * 4294967296;
        ++$num_iterations;
    }

    my $draw = sub {
        my $hex = join '', map { sprintf '%08x', $rng->next + 2147483648 } 1 .. $num_iterations;
        return Math::BigInt->from_hex($hex);
    };

    my $value = $draw->();
    return $value + $min if $value < $diff;
    return $value % $diff + $min if $value + $diff < $num_values;

    my $max_accepted = $num_values - $num_values % $diff;
    $value = $draw->() while $value >= $max_accepted;

    return $value % $diff + $min;
}

1;
