package Test2::Tools::FastCheck::Util;

use v5.36;
no warnings 'experimental::builtin';

# Small helpers standing in for the JavaScript primitives fast-check relies on
# (Object.is, Number.isInteger, ToInt32, ...).

use Config ();
use Exporter 'import';
use Scalar::Util qw(blessed refaddr);

our @EXPORT_OK = qw(
    MAX_SAFE_INTEGER INFINITY NEG_ZERO
    is_number is_string is_boolean is_big_int is_integer is_nan is_neg_zero
    same_value value_key to_int32 to_double floor_log2 min max
    parse_options fail assert_unmappable ordered_pairs
);

die "Test2::Tools::FastCheck requires a perl built with 64-bit integers\n"
    if $Config::Config{ivsize} < 8;

use constant {
    MAX_SAFE_INTEGER => 9007199254740991,
    INFINITY         => 9 ** 9 ** 9,
    NEG_ZERO         => unpack('d>', "\x80" . "\0" x 7),
};

sub is_boolean ($v) { defined $v && builtin::is_bool($v) }

sub is_number ($v) {
    defined $v && !ref $v && !builtin::is_bool($v) && builtin::created_as_number($v);
}

sub is_string ($v) {
    defined $v && !ref $v && !builtin::is_bool($v) && !builtin::created_as_number($v);
}

sub is_big_int ($v) { blessed($v) && $v->isa('Math::BigInt') && !$v->isa('Math::BigFloat') }

sub is_nan ($v) { is_number($v) && $v != $v }

sub is_neg_zero ($v) { is_number($v) && $v == 0 && unpack('Q', pack('d', $v)) != 0 }

# Number.isInteger
sub is_integer ($v) {
    return !!0 unless is_number($v);
    return $v == $v && $v != INFINITY && $v != -INFINITY && $v == int($v);
}

# A string identifying a value the way Object.is does: two values have the same
# key if and only if they are of the same kind and equal.
sub value_key ($v) {
    return 'u' unless defined $v;

    if (ref $v) {
        return 'i' . $v->bstr if is_big_int($v);
        return 'r' . refaddr($v);
    }

    return $v ? 'b1' : 'b0' if builtin::is_bool($v);
    return "s$v" unless builtin::created_as_number($v);
    return 'nNaN' if $v != $v;

    return abs($v) <= MAX_SAFE_INTEGER ? 'n' . unpack('H*', pack('d>', $v)) : "n$v";
}

# Object.is
sub same_value ($x, $y) { value_key($x) eq value_key($y) }

# ToInt32: what `n | 0` does in JavaScript
sub to_int32 ($n) {
    return 0 if $n != $n || abs($n) == INFINITY;

    my $u = int($n);
    $u -= int($u / 4294967296) * 4294967296 if abs($u) >= 9.2e18;
    $u  = int($u) & 0xffffffff;

    return $u >= 0x80000000 ? $u - 4294967296 : $u;
}

# Rounds a 64-bit integer to the closest double, as any JavaScript number is
sub to_double ($n) { int(unpack('d', pack('d', $n))) }

# Math.floor(Math.log(v) / Math.log(2)), rounding errors included
sub floor_log2 ($v) {
    my $l = log($v) / log(2);
    my $i = int($l);
    return $i > $l ? $i - 1 : $i;
}

sub min ($x, $y) { $x < $y ? $x : $y }

sub max ($x, $y) { $x > $y ? $x : $y }

# Reports the misuse at the first line of code outside of this library
sub fail ($message) {
    my $level = 0;

    while (my @frame = caller($level++)) {
        next if $frame[0] =~ /^Test2::Tools::FastCheck(?:::|\z)/;
        die "$message at $frame[1] line $frame[2].\n";
    }

    die "$message\n";
}

# Options are received as a list of pairs or as one hash reference. An option
# set to undef is the same as an option not provided, except for those listed in
# $keep_undef. Unknown options are rejected, to detect typos.
sub parse_options ($label, $allowed, $args, $keep_undef = undef) {
    my %options;

    if (@$args == 1 && (ref $args->[0] eq 'HASH' || !defined $args->[0])) {
        %options = %{ $args->[0] // {} };
    } elsif (@$args % 2 == 0) {
        %options = @$args;
    } else {
        fail("$label expects its constraints to be a hash reference or a list of pairs");
    }

    my %known = map { $_ => 1 } @$allowed;

    for my $key (sort keys %options) {
        fail("$label received an unknown constraint '$key'") unless $known{$key};
        delete $options{$key} if !defined $options{$key} && !($keep_undef && $keep_undef->{$key});
    }

    return \%options;
}

# Unmappers throw whenever they receive a value which cannot have been produced
# by the corresponding mapper. The prototype forces the scalar context, otherwise
# a match with captures would be received as a list.
sub assert_unmappable : prototype($) {
    my ($condition) = @_;    # not a signature: Camello 0.2.5 does not parse both together
    die "unmappable value\n" unless $condition;
    return;
}

# Hashes have no order in Perl, but the order matters to get reproducible runs.
# Accept either { key => value } (sorted by key) or [ key => value, ... ].
sub ordered_pairs ($label, $source) {
    return map { [ $_, $source->{$_} ] } sort keys %$source if ref $source eq 'HASH';
    fail("$label expects a hash reference or an array reference of pairs")
        unless ref $source eq 'ARRAY' && @$source % 2 == 0;

    my @pairs;
    my %seen;

    for (my $i = 0; $i < @$source; $i += 2) {
        fail("$label received the key '$source->[$i]' twice") if $seen{ $source->[$i] }++;
        push @pairs, [ $source->[$i], $source->[ $i + 1 ] ];
    }

    return @pairs;
}

1;
