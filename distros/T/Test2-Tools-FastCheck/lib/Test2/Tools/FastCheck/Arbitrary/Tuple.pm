package Test2::Tools::FastCheck::Arbitrary::Tuple;

use v5.36;

# Ported from src/arbitrary/_internals/TupleArbitrary.ts and src/arbitrary/tuple.ts

use parent 'Test2::Tools::FastCheck::Arbitrary';
use Exporter ();
use Test2::Tools::FastCheck::Arbitrary qw(is_arbitrary);
use Test2::Tools::FastCheck::Stream;
use Test2::Tools::FastCheck::Util qw(fail);
use Test2::Tools::FastCheck::Value qw(clone_if_needed set_clone_method);

our @EXPORT_OK = qw(tuple tuple_shrink);

BEGIN {
    *import = \&Exporter::import
}

use constant {
    Value  => 'Test2::Tools::FastCheck::Value',
    Stream => 'Test2::Tools::FastCheck::Stream'
};

sub new ($class, @arbs) { bless { arbs => \@arbs }, $class }

sub _to_value (@items) {
    my @vs   = map { $_->value } @items;
    my @ctxs = map { $_->context } @items;
    _make_it_cloneable(\@vs, \@items) if grep { $_->has_to_be_cloned } @items;
    return Value->new(\@vs, \@ctxs);
}

sub _make_it_cloneable ($vs, $items) {
    return set_clone_method(
        $vs,
        sub {
            _make_it_cloneable([ map { $_->value } @$items ], $items);
        }
    );
}

sub tuple_shrink ($arbs, $value, $context) {
    my $ctxs = ref $context eq 'ARRAY' ? $context : [];

    return Stream->join_all(
        map {
            my $index = $_;

            Stream->lazy(sub {
                $arbs->[$index]->shrink($value->[$index], $ctxs->[$index])->map(sub ($v) {
                    _to_value(
                        map {
                            $_ == $index
                                ? $v
                                : Value->new(clone_if_needed($value->[$_]), $ctxs->[$_])
                        } 0 .. $#$arbs
                    );
                });
            });
        } 0 .. $#$arbs
    );
}

sub generate ($self, $mrng, $bias_factor) {
    return _to_value(map { $_->generate($mrng, $bias_factor) } @{ $self->{arbs} });
}

sub can_shrink_without_context ($self, $value) {
    my $arbs = $self->{arbs};
    return !!0 unless ref $value eq 'ARRAY' && @$value == @$arbs;
    $arbs->[$_]->can_shrink_without_context($value->[$_]) || return !!0 for 0 .. $#$arbs;
    return !!1;
}

sub shrink ($self, $value, $context) { tuple_shrink($self->{arbs}, $value, $context) }

sub tuple (@arbs) {
    is_arbitrary($_) || fail('fc->tuple expects to receive only arbitraries') for @arbs;
    return __PACKAGE__->new(@arbs);
}

1;
