package Test2::Tools::FastCheck::Arbitrary::BigInt;

use v5.36;

# Ported from src/arbitrary/_internals/BigIntArbitrary.ts,
# src/arbitrary/_internals/helpers/ShrinkBigInt.ts and src/arbitrary/bigInt.ts
#
# Two flavours:
# - big_int:  produces Math::BigInt instances,
# - int64:    internal use, same algorithm (thus same random draws) based on the
#             64-bit integers of perl. Double relies on it.

use parent 'Test2::Tools::FastCheck::Arbitrary';
use Exporter ();
use Math::BigInt;
use Test2::Tools::FastCheck::Arbitrary::Integer qw(bias_numeric_range shrink_integer);
use Test2::Tools::FastCheck::Stream;
use Test2::Tools::FastCheck::Util qw(fail is_big_int is_integer parse_options);
use Test2::Tools::FastCheck::Value;

our @EXPORT_OK = qw(big_int int64);

BEGIN {
    *import = \&Exporter::import
}

use constant {
    Value  => 'Test2::Tools::FastCheck::Value',
    Stream => 'Test2::Tools::FastCheck::Stream'
};

sub new ($class, $min, $max) { bless { min => $min, max => $max }, $class }

sub _log_like ($v) { $v == 0 ? 0 : length "$v" }

sub _next ($self, $mrng, $range) { $mrng->next_big_int(@$range) }

sub generate ($self, $mrng, $bias_factor) {
    return Value->new($self->_next($mrng, $self->_compute_generate_range($mrng, $bias_factor)));
}

sub _compute_generate_range ($self, $mrng, $bias_factor) {
    return [ @$self{ qw(min max) } ]
        if !defined $bias_factor || $mrng->next_int(1, $bias_factor) != 1;

    my @ranges = bias_numeric_range($self->{min}, $self->{max}, \&_log_like);
    return $ranges[0] if @ranges == 1;

    my $id = $mrng->next_int(-2 * (@ranges - 1), @ranges - 2);
    return $id < 0 ? $ranges[0] : $ranges[ $id + 1 ];
}

sub can_shrink_without_context ($self, $value) {
    return !!(is_big_int($value)
        && !$value->is_nan
        && $self->{min} <= $value
        && $value <= $self->{max});
}

sub shrink ($self, $current, $context) {
    if (!defined $context) {
        return $self->_shrink_towards($current, $self->_default_target, !!1);
    }

    die "Invalid context value passed to big_int\n"
        if $context != 0 && ($current > 0 && $context < 0 || $current < 0 && $context > 0);

    if ($current > 0 && $current == $context + 1 && $current > $self->{min}
        || $current < 0 && $current == $context - 1 && $current < $self->{max}) {
        return Stream->of(Value->new($context));
    }

    return $self->_shrink_towards($current, $context, !!0);
}

sub _default_target ($self) {
    return $self->{min} - $self->{min} if $self->{min} <= 0 && $self->{max} >= 0;
    return $self->{min} < 0 ? $self->{max} : $self->{min};
}

sub _shrink_towards ($self, $current, $target, $try_target_asap) {
    # btdiv: truncated division, as for BigInt in JavaScript
    my $halve     = sub ($n) { $n->copy->btdiv(2) };
    my $real_gap  = $current - $target;
    my $previous  = $try_target_asap ? undef : $target;
    my $to_remove = $try_target_asap ? $real_gap : $halve->($real_gap);

    return Stream->new(sub {
        return undef if $to_remove == 0;

        my $next  = $current - $to_remove;
        my $value = Value->new($next, $previous);

        $previous  = $next;
        $to_remove = $halve->($to_remove);

        return $value;
    });
}

sub big_int (@args) {
    my $c;

    if (@args == 2 && (ref $args[0] || $args[0] =~ /\A[-+]?[0-9]/)) {
        $c = { min => $args[0], max => $args[1] };
    } else {
        $c = parse_options('fc->big_int', [ qw(min max) ], \@args);
    }

    my ($min, $max) = map { defined $_ ? Math::BigInt->new("$_") : undef } @$c{ qw(min max) };

    for my $bound (grep { defined } $min, $max) {
        fail('fc->big_int expects min and max to be integers') if $bound->is_nan || $bound->is_inf;
    }

    my $limit    = Math::BigInt->new(2)->bpow(255);
    my $real_min = $min // (-$limit - (defined $max && $max < 0 ? $max * $max : 0));
    my $real_max = $max // ($limit - 1 + (defined $min && $min > 0 ? $min * $min : 0));
    fail('fc->big_int expects max to be greater than or equal to min') if $real_min > $real_max;

    return __PACKAGE__->new($real_min, $real_max);
}

sub int64 ($min, $max) { Test2::Tools::FastCheck::Arbitrary::Int64->new($min, $max) }

package Test2::Tools::FastCheck::Arbitrary::Int64;

our @ISA = ('Test2::Tools::FastCheck::Arbitrary::BigInt');

sub _next ($self, $mrng, $range) { $mrng->next_int64(@$range) }

sub can_shrink_without_context ($self, $value) {
    return !!(Test2::Tools::FastCheck::Util::is_integer($value)
        && $self->{min} <= $value
        && $value <= $self->{max});
}

sub _shrink_towards ($self, $current, $target, $try_target_asap) {
    return Test2::Tools::FastCheck::Arbitrary::Integer::shrink_integer(
        $current,
        $target,
        $try_target_asap
    );
}

1;
