package Test2::Tools::FastCheck::Arbitrary::Clone;

use v5.36;

# Ported from src/arbitrary/_internals/CloneArbitrary.ts and src/arbitrary/clone.ts

use parent 'Test2::Tools::FastCheck::Arbitrary';
use Exporter ();
use Test2::Tools::FastCheck::Arbitrary::Tuple;
use Test2::Tools::FastCheck::Stream;
use Test2::Tools::FastCheck::Util qw(same_value);

our @EXPORT_OK = qw(clone);

BEGIN {
    *import = \&Exporter::import
}

# Several times the same value, generated independently: the instances differ
sub clone ($arb, $num_values) { bless { arb => $arb, num_values => $num_values }, __PACKAGE__ }

sub _wrapper (@items) { Test2::Tools::FastCheck::Arbitrary::Tuple::_to_value(@items) }

sub generate ($self, $mrng, $bias_factor) {
    my $last = $self->{num_values} - 1;
    return _wrapper(map { $self->{arb}->generate($_ == $last ? $mrng : $mrng->clone, $bias_factor) }
        0 .. $last);
}

sub can_shrink_without_context ($self, $value) {
    return !!0 unless ref $value eq 'ARRAY' && @$value == $self->{num_values};
    return !!1 unless @$value;
    same_value($value->[0], $_) || return !!0 for @$value;
    return $self->{arb}->can_shrink_without_context($value->[0]);
}

sub shrink ($self, $value, $context) {
    return Test2::Tools::FastCheck::Stream->nil unless @$value;

    my @streams =
        map { $self->{arb}->shrink($value->[$_], $context ? $context->[$_] : undef) } 0 .. $#$value;

    return Test2::Tools::FastCheck::Stream->new(sub {
        my @items = map { $_->next } @streams;
        return defined $items[0] ? _wrapper(@items) : undef;
    });
}

1;
