package Test2::Tools::FastCheck::Arbitrary::Subarray;

use v5.36;

# Ported from src/arbitrary/_internals/SubarrayArbitrary.ts,
# src/arbitrary/_internals/helpers/IsSubarrayOf.ts and src/arbitrary/{subarray,shuffledSubarray}.ts

use parent 'Test2::Tools::FastCheck::Arbitrary';
use Exporter ();
use Test2::Tools::FastCheck::Arbitrary::Integer;
use Test2::Tools::FastCheck::Stream;
use Test2::Tools::FastCheck::Util qw(fail floor_log2 parse_options value_key);
use Test2::Tools::FastCheck::Value;

our @EXPORT_OK = qw(subarray shuffled_subarray);

BEGIN {
    *import = \&Exporter::import
}

use constant {
    Value  => 'Test2::Tools::FastCheck::Value',
    Stream => 'Test2::Tools::FastCheck::Stream'
};
use constant Integer => 'Test2::Tools::FastCheck::Arbitrary::Integer';

sub _build ($label, $is_ordered, $original_array, @args) {
    fail("$label expects an array reference") unless ref $original_array eq 'ARRAY';

    my $c          = parse_options($label, [ qw(min_length max_length) ], \@args);
    my $length     = @$original_array;
    my $min_length = $c->{min_length} // 0;
    my $max_length = $c->{max_length} // $length;
    fail("$label expects the minimal length to be between 0 and the size of the original array")
        if $min_length < 0 || $min_length > $length;
    fail("$label expects the maximal length to be between 0 and the size of the original array")
        if $max_length < 0 || $max_length > $length;
    fail("$label expects the minimal length to be inferior or equal to the maximal length")
        if $min_length > $max_length;

    my $length_arb = Integer->new($min_length, $max_length);

    my $biased_length_arb =
        $min_length == $max_length
        ? $length_arb
        : Integer->new($min_length, $min_length + floor_log2($max_length - $min_length));

    return bless {
        original_array    => $original_array,
        is_ordered        => $is_ordered,
        min_length        => $min_length,
        length_arb        => $length_arb,
        biased_length_arb => $biased_length_arb,
    }, __PACKAGE__;
}

sub generate ($self, $mrng, $bias_factor) {
    my $is_biased = defined $bias_factor && $mrng->next_int(1, $bias_factor) == 1;
    my $size      = $self->{ $is_biased ? 'biased_length_arb' : 'length_arb' }->generate($mrng, undef);
    my @remaining = 0 .. $#{ $self->{original_array} };
    my @indexes   = map { splice @remaining, $mrng->next_int(0, $#remaining), 1 } 1 .. $size->value;

    @indexes = sort { $a <=> $b } @indexes if $self->{is_ordered};
    return Value->new([ @{ $self->{original_array} }[@indexes] ], $size->context);
}

sub can_shrink_without_context ($self, $value) {
    return !!0
        unless ref $value eq 'ARRAY'
        && $self->{length_arb}->can_shrink_without_context(scalar @$value);

    my %count;
    $count{ value_key($_) }++ for @{ $self->{original_array} };
    $count{ value_key($_) }-- || return !!0 for @$value;

    return !!1;
}

sub shrink ($self, $value, $context) {
    my $length = @$value;
    return Stream->nil if $length == 0;

    my $by_length = $self->{length_arb}->shrink($length, $context)->map(sub ($new_size) {
        return Value->new(
            [ @$value[ $length - $new_size->value .. $length - 1 ] ],
            $new_size->context
        );
    });

    return $by_length unless $length > $self->{min_length};

    my $by_tail = Stream->lazy(sub {
        $self->shrink([ @$value[ 1 .. $length - 1 ] ], undef)
            ->filter(sub ($v) { $self->{min_length} <= @{ $v->value } + 1 })
            ->map(sub ($v) { Value->new([ $value->[0], @{ $v->value } ]) });
    });

    return Stream->join_all($by_length, $by_tail);
}

sub subarray ($original_array, @args) { _build('fc->subarray', !!1, $original_array, @args) }

sub shuffled_subarray ($original_array, @args) {
    _build('fc->shuffled_subarray', !!0, $original_array, @args);
}

1;
