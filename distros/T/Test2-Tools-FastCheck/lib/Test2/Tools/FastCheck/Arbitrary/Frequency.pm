package Test2::Tools::FastCheck::Arbitrary::Frequency;

use v5.36;

# Ported from src/arbitrary/_internals/FrequencyArbitrary.ts and
# src/arbitrary/{oneof,option}.ts

use parent 'Test2::Tools::FastCheck::Arbitrary';
use Exporter ();
use Test2::Tools::FastCheck::Arbitrary qw(is_arbitrary);
use Test2::Tools::FastCheck::Arbitrary::Constant qw(constant);
use Test2::Tools::FastCheck::Size qw(depth_bias_from_size get_depth_context_for);
use Test2::Tools::FastCheck::Stream;
use Test2::Tools::FastCheck::Util qw(INFINITY MAX_SAFE_INTEGER fail is_integer min parse_options);
use Test2::Tools::FastCheck::Value;

our @EXPORT_OK = qw(oneof option);

BEGIN {
    *import = \&Exporter::import
}

use constant {
    Value  => 'Test2::Tools::FastCheck::Value',
    Stream => 'Test2::Tools::FastCheck::Stream'
};

# $warbs: list of { arbitrary, weight, fallback_value => [ $value ] }
sub from ($class, $warbs, $constraints, $label) {
    fail("$label expects at least one weighted arbitrary") unless @$warbs;

    my $total_weight = 0;
    my @cumulated_weights;

    for my $warb (@$warbs) {
        my $weight = $warb->{weight};
        fail("$label expects to receive only arbitraries") unless is_arbitrary($warb->{arbitrary});
        fail("$label expects weights to be integer values")
            unless defined $weight && is_integer($weight + 0);
        fail("$label expects weights to be superior or equal to 0") if $weight < 0;

        $total_weight += $weight;
        push @cumulated_weights, $total_weight;
    }

    fail("$label expects the sum of weights to be strictly superior to 0") if $total_weight <= 0;

    return bless {
        warbs             => $warbs,
        cumulated_weights => \@cumulated_weights,
        total_weight      => $total_weight,
        depth_bias        =>
            depth_bias_from_size($constraints->{depth_size}, defined $constraints->{max_depth}),
        max_depth         => $constraints->{max_depth} // INFINITY,
        with_cross_shrink => !!$constraints->{with_cross_shrink},
        depth_context     => get_depth_context_for($constraints->{depth_identifier}),
    }, $class;
}

sub generate ($self, $mrng, $bias_factor) {
    return $self->_generate_for_index($mrng, 0, $bias_factor) if $self->_must_generate_first;

    my $selected = $mrng->next_int($self->_neg_depth_benefit, $self->{total_weight} - 1);
    my $weights  = $self->{cumulated_weights};

    for my $index (0 .. $#$weights) {
        return $self->_generate_for_index($mrng, $index, $bias_factor)
            if $selected < $weights->[$index];
    }

    die "Unable to generate from fc->oneof\n";
}

sub can_shrink_without_context ($self, $value) { $self->_shrinkable_index($value) != -1 }

sub shrink ($self, $value, $context) {
    if (defined $context) {
        my ($index, $bias) = @$context{ qw(selected_index original_bias) };

        my $original_shrinks =
            $self->{warbs}[$index]{arbitrary}->shrink($value, $context->{original_context})
            ->map(sub ($v) { _map_into_value($index, $v, undef, $bias) });

        if (my $mrng = $context->{cloned_mrng_for_fallback_first}) {
            $context->{cached_generated_for_first} //= $self->_generate_for_index($mrng, 0, $bias);
            return Stream->join_all(
                Stream->of($context->{cached_generated_for_first}),
                $original_shrinks
            );
        }

        return $original_shrinks;
    }

    my $index = $self->_shrinkable_index($value);
    return Stream->nil if $index == -1;

    return Stream->join_all(
        $self->_default_shrink_for_first($index),
        $self->{warbs}[$index]{arbitrary}->shrink($value, undef)
            ->map(sub ($v) { _map_into_value($index, $v, undef, undef) }),
    );
}

sub _default_shrink_for_first ($self, $index) {
    my $fallback = $self->{warbs}[0]{fallback_value};
    return Stream->nil unless $self->_must_fallback_to_first_in_shrink($index) && $fallback;
    return Stream->of(_map_into_value(0, Value->new($fallback->[0]), undef, undef));
}

sub _shrinkable_index ($self, $value) {
    my $warbs = $self->{warbs};

    if ($self->_must_generate_first) {
        return $warbs->[0]{arbitrary}->can_shrink_without_context($value) ? 0 : -1;
    }

    local $self->{depth_context}{depth} = $self->{depth_context}{depth} + 1;

    for my $index (0 .. $#$warbs) {
        return $index
            if $warbs->[$index]{weight} != 0
            && $warbs->[$index]{arbitrary}->can_shrink_without_context($value);
    }

    return -1;
}

sub _map_into_value ($index, $value, $cloned_mrng_for_fallback_first, $bias_factor) {
    return Value->new(
        $value->value,
        {
            selected_index                 => $index,
            original_bias                  => $bias_factor,
            original_context               => $value->context,
            cloned_mrng_for_fallback_first => $cloned_mrng_for_fallback_first,
        }
    );
}

sub _generate_for_index ($self, $mrng, $index, $bias_factor) {
    local $self->{depth_context}{depth} = $self->{depth_context}{depth} + 1;
    my $value                           = $self->{warbs}[$index]{arbitrary}->generate($mrng, $bias_factor);
    my $cloned_mrng                     = $self->_must_fallback_to_first_in_shrink($index) ? $mrng->clone : undef;
    return _map_into_value($index, $value, $cloned_mrng, $bias_factor);
}

sub _must_generate_first ($self) { $self->{max_depth} <= $self->{depth_context}{depth} }

sub _must_fallback_to_first_in_shrink ($self, $index) {
    return $index != 0 && $self->{with_cross_shrink} && $self->{warbs}[0]{weight} != 0;
}

# The deeper, the more likely to select the first arbitrary
sub _neg_depth_benefit ($self) {
    my $depth_bias = $self->{depth_bias};
    return 0 if $depth_bias <= 0 || $self->{warbs}[0]{weight} == 0;
    my $depth_benefit = int((1 + $depth_bias) ** $self->{depth_context}{depth}) - 1;
    return -min($self->{total_weight} * $depth_benefit, MAX_SAFE_INTEGER);
}

sub oneof (@args) {
    my $constraints = {};

    if (@args && ref $args[0] eq 'HASH' && !exists $args[0]{arbitrary} && !exists $args[0]{weight}) {
        $constraints = parse_options(
            'fc->oneof',
            [ qw(depth_size max_depth with_cross_shrink depth_identifier) ],
            [ shift @args ]
        );
    }

    my @warbs = map { is_arbitrary($_) ? { arbitrary => $_, weight => 1 } : $_ } @args;
    ref $_ eq 'HASH' || fail('fc->oneof expects to receive only arbitraries') for @warbs;

    return __PACKAGE__->from(\@warbs, $constraints, 'fc->oneof');
}

sub option ($arb, @args) {
    my $c =
        parse_options('fc->option', [ qw(freq nil depth_size max_depth depth_identifier) ], \@args);

    my @warbs = (
        { weight => 1, arbitrary => constant($c->{nil}), fallback_value => [ $c->{nil} ] },
        { weight => ($c->{freq} // 6) - 1, arbitrary => $arb },
    );

    return __PACKAGE__->from(\@warbs, { %$c, with_cross_shrink => !!1 }, 'fc->option');
}

1;
