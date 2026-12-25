package Test2::Tools::FastCheck::Arbitrary::Wrappers;

use v5.36;

# Arbitraries altering the behaviour of another one. Ported from:
#   src/arbitrary/noBias.ts, src/arbitrary/noShrink.ts, src/arbitrary/limitShrink.ts,
#   src/arbitrary/_internals/{AlwaysShrinkable,Adapter,Lazy,LimitedShrink,WithShrinkFromOther}Arbitrary.ts

use Exporter 'import';
use Scalar::Util qw(refaddr);

our @EXPORT_OK = qw(
    no_bias no_shrink limit_shrink adapter restricted_integer no_undef_as_context
    remove_undef_context
);

use constant {
    Value  => 'Test2::Tools::FastCheck::Value',
    Stream => 'Test2::Tools::FastCheck::Stream'
};

use Test2::Tools::FastCheck::Arbitrary;
use Test2::Tools::FastCheck::Arbitrary::Integer qw(integer);
use Test2::Tools::FastCheck::Stream;
use Test2::Tools::FastCheck::Value;

# Prevents from confusing "no context" with "context set to undef by the arbitrary"
my $UNDEF_CONTEXT_PLACEHOLDER = \'undef context placeholder';

sub no_undef_as_context ($value) {
    return $value if defined $value->context;
    return Value->new($value->value_, $UNDEF_CONTEXT_PLACEHOLDER, sub { $value->value })
        if $value->has_to_be_cloned;
    return Value->new($value->value_, $UNDEF_CONTEXT_PLACEHOLDER);
}

sub remove_undef_context ($context) {
    return
        ref $context && refaddr($context) == refaddr($UNDEF_CONTEXT_PLACEHOLDER) ? undef : $context;
}

sub no_bias ($arb) {
    return $arb if ref $arb eq 'Test2::Tools::FastCheck::Arbitrary::NoBias';
    return Test2::Tools::FastCheck::Arbitrary::NoBias->new($arb);
}

sub no_shrink ($arb) {
    return $arb if ref $arb eq 'Test2::Tools::FastCheck::Arbitrary::NoShrink';
    return Test2::Tools::FastCheck::Arbitrary::NoShrink->new($arb);
}

sub limit_shrink ($arb, $max_shrinks) {
    return Test2::Tools::FastCheck::Arbitrary::LimitedShrink->new($arb, $max_shrinks);
}

# $adapter->($value) returns undef to keep the value, or [ $adapted_value ]
sub adapter ($arb, $adapter) { Test2::Tools::FastCheck::Arbitrary::Adapter->new($arb, $adapter) }

# Generates in [$min, $max_generated] but is able to shrink any value in [$min, $max]
sub restricted_integer ($min, $max_generated, $max) {
    my $generator = integer(min => $min, max => $max_generated);
    return $generator if $max_generated == $max;
    return Test2::Tools::FastCheck::Arbitrary::WithShrinkFromOther->new(
        $generator,
        integer(min => $min, max => $max)
    );
}

# Everything gets forwarded to the wrapped arbitrary by default
package Test2::Tools::FastCheck::Arbitrary::Wrapper;

our @ISA = ('Test2::Tools::FastCheck::Arbitrary');

sub new ($class, $arb) { bless { arb => $arb }, $class }

sub generate ($self, $mrng, $bias_factor) { $self->{arb}->generate($mrng, $bias_factor) }

sub can_shrink_without_context ($self, $value) { $self->{arb}->can_shrink_without_context($value) }

sub shrink ($self, $value, $context) { $self->{arb}->shrink($value, $context) }

package Test2::Tools::FastCheck::Arbitrary::NoBias;

our @ISA = ('Test2::Tools::FastCheck::Arbitrary::Wrapper');

sub generate ($self, $mrng, $bias_factor) { $self->{arb}->generate($mrng, undef) }

package Test2::Tools::FastCheck::Arbitrary::NoShrink;

our @ISA = ('Test2::Tools::FastCheck::Arbitrary::Wrapper');

sub shrink ($self, $value, $context) { Test2::Tools::FastCheck::Stream->nil }

package Test2::Tools::FastCheck::Arbitrary::AlwaysShrinkable;

our @ISA = ('Test2::Tools::FastCheck::Arbitrary::Wrapper');

use constant Wrappers => 'Test2::Tools::FastCheck::Arbitrary::Wrappers';

sub generate ($self, $mrng, $bias_factor) {
    return Wrappers->can('no_undef_as_context')->($self->{arb}->generate($mrng, $bias_factor));
}

sub can_shrink_without_context ($self, $value) { !!1 }

sub shrink ($self, $value, $context) {
    return Test2::Tools::FastCheck::Stream->nil
        if !defined $context && !$self->{arb}->can_shrink_without_context($value);
    return $self->{arb}->shrink($value, Wrappers->can('remove_undef_context')->($context))
        ->map(Wrappers->can('no_undef_as_context'));
}

package Test2::Tools::FastCheck::Arbitrary::LimitedShrink;

our @ISA = ('Test2::Tools::FastCheck::Arbitrary::Wrapper');

sub new ($class, $arb, $max_shrinks) { bless { arb => $arb, max_shrinks => $max_shrinks }, $class }

sub generate ($self, $mrng, $bias_factor) {
    _limited($self->{arb}->generate($mrng, $bias_factor), 0);
}

sub shrink ($self, $value, $context) {
    my ($original_context, $length) =
        ref $context eq 'HASH' && exists $context->{limited_length}
        ? @$context{ qw(original_context limited_length) }
        : (undef, 0);

    my $remaining = $self->{max_shrinks} - $length;
    return Test2::Tools::FastCheck::Stream->nil if $remaining <= 0;

    return $self->{arb}->shrink($value, $original_context)
        ->take($remaining)
        ->map(sub ($v) { _limited($v, ++$length) });
}

sub _limited ($v, $length) {
    return Test2::Tools::FastCheck::Value->new(
        $v->value,
        { original_context => $v->context, limited_length => $length }
    );
}

package Test2::Tools::FastCheck::Arbitrary::Adapter;

our @ISA = ('Test2::Tools::FastCheck::Arbitrary::Wrapper');

use Scalar::Util qw(refaddr);

my $ADAPTED_VALUE = \'adapted value';

sub new ($class, $arb, $adapter) { bless { arb => $arb, adapter => $adapter }, $class }

sub _adapt_value ($self, $raw_value) {
    my $adapted = $self->{adapter}->($raw_value->value_) or return $raw_value;
    return Test2::Tools::FastCheck::Value->new($adapted->[0], $ADAPTED_VALUE);
}

sub generate ($self, $mrng, $bias_factor) {
    $self->_adapt_value($self->{arb}->generate($mrng, $bias_factor));
}

sub can_shrink_without_context ($self, $value) {
    return !!($self->{arb}->can_shrink_without_context($value) && !$self->{adapter}->($value));
}

sub shrink ($self, $value, $context) {
    if (ref $context && refaddr($context) == refaddr($ADAPTED_VALUE)) {
        return Test2::Tools::FastCheck::Stream->nil
            unless $self->{arb}->can_shrink_without_context($value);
        $context = undef;
    }

    return $self->{arb}->shrink($value, $context)->map(sub ($v) { $self->_adapt_value($v) });
}

package Test2::Tools::FastCheck::Arbitrary::Lazy;

our @ISA = ('Test2::Tools::FastCheck::Arbitrary');

sub new ($class, $name) { bless { name => $name, underlying => undef }, $class }

sub _underlying ($self) {
    return $self->{underlying}
        // die qq{Lazy arbitrary "$self->{name}" not correctly initialized\n};
}

sub generate ($self, $mrng, $bias_factor) { $self->_underlying->generate($mrng, $bias_factor) }

sub can_shrink_without_context ($self, $value) {
    $self->_underlying->can_shrink_without_context($value);
}

sub shrink ($self, $value, $context) { $self->_underlying->shrink($value, $context) }

package Test2::Tools::FastCheck::Arbitrary::WithShrinkFromOther;

our @ISA = ('Test2::Tools::FastCheck::Arbitrary');

sub new ($class, $generator, $shrinker) {
    bless { generator => $generator, shrinker => $shrinker }, $class;
}

sub _tagged ($v, $tag) {
    my $context = { $tag => $v->context };
    return Test2::Tools::FastCheck::Value->new($v->value_, $context, sub { $v->value })
        if $v->has_to_be_cloned;
    return Test2::Tools::FastCheck::Value->new($v->value_, $context);
}

sub generate ($self, $mrng, $bias_factor) {
    return _tagged($self->{generator}->generate($mrng, $bias_factor), 'generator_context');
}

sub can_shrink_without_context ($self, $value) {
    $self->{shrinker}->can_shrink_without_context($value);
}

sub shrink ($self, $value, $context) {
    if (defined $context && exists $context->{generator_context}) {
        return $self->{generator}->shrink($value, $context->{generator_context})
            ->map(sub ($v) { _tagged($v, 'generator_context') });
    }

    return $self->{shrinker}
        ->shrink($value, defined $context ? $context->{shrinker_context} : undef)
        ->map(sub ($v) { _tagged($v, 'shrinker_context') });
}

1;
