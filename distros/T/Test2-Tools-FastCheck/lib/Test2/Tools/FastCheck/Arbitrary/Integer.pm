package Test2::Tools::FastCheck::Arbitrary::Integer;

use v5.36;

# Ported from src/arbitrary/_internals/IntegerArbitrary.ts,
# src/arbitrary/_internals/helpers/{BiasNumericRange,ShrinkInteger}.ts and
# src/arbitrary/{integer,nat,maxSafeInteger,maxSafeNat}.ts

use parent 'Test2::Tools::FastCheck::Arbitrary';
use Exporter ();
use Test2::Tools::FastCheck::Stream;
use Test2::Tools::FastCheck::Util
    qw(MAX_SAFE_INTEGER fail floor_log2 is_integer is_neg_zero is_number parse_options);
use Test2::Tools::FastCheck::Value;

our @EXPORT_OK = qw(bias_numeric_range shrink_integer integer nat max_safe_integer max_safe_nat);

BEGIN {
    *import = \&Exporter::import
}

use constant {
    Value  => 'Test2::Tools::FastCheck::Value',
    Stream => 'Test2::Tools::FastCheck::Stream'
};

# Ranges to be privileged when biased: values close to zero and to the bounds
sub bias_numeric_range ($min, $max, $log_like) {
    return ([ $min, $max ]) if $min == $max;

    if ($min < 0 && $max > 0) {
        my $log_min = $log_like->(-$min);
        my $log_max = $log_like->($max);
        return ([ -$log_min, $log_max ], [ $max - $log_max, $max ], [ $min, $min + $log_min ]);
    }

    my $log_gap      = $log_like->($max - $min);
    my $close_to_min = [ $min, $min + $log_gap ];
    my $close_to_max = [ $max - $log_gap, $max ];

    return $min < 0 ? ($close_to_max, $close_to_min) : ($close_to_min, $close_to_max);
}

# Dichotomy from the target towards the current value. The context of a produced
# value is the previous one: the closest value known not to fail.
sub shrink_integer ($current, $target, $try_target_asap) {
    use integer;    # exact divisions, truncated towards zero
    my $real_gap  = $current - $target;
    my $previous  = $try_target_asap ? undef : $target;
    my $to_remove = $try_target_asap ? $real_gap : $real_gap / 2;

    return Stream->new(sub {
        return undef if $to_remove == 0;

        my $next  = $to_remove == $real_gap ? $target : $current - $to_remove;
        my $value = Value->new($next, $previous);

        $previous  = $next;
        $to_remove = $to_remove / 2;

        return $value;
    });
}

sub new ($class, $min, $max) {
    return bless {
        min    => $min,
        max    => $max,
        ranges => [ bias_numeric_range($min, $max, \&floor_log2) ],
    }, $class;
}

sub generate ($self, $mrng, $bias_factor) {
    if (!defined $bias_factor || $mrng->next_int(1, $bias_factor) != 1) {
        return Value->new($mrng->next_int($self->{min}, $self->{max}));
    }

    my $ranges = $self->{ranges};
    return Value->new($mrng->next_int(@{ $ranges->[0] })) if @$ranges == 1;

    my $id    = $mrng->next_int(-2 * (@$ranges - 1), @$ranges - 2);
    my $range = $id < 0 ? $ranges->[0] : $ranges->[ $id + 1 ];

    return Value->new($mrng->next_int(@$range));
}

sub can_shrink_without_context ($self, $value) {
    return !!(is_integer($value)
        && !is_neg_zero($value)
        && $self->{min} <= $value
        && $value <= $self->{max});
}

sub shrink ($self, $current, $context) {
    if (!defined $context) {
        my ($min, $max) = @$self{ qw(min max) };
        my $target = $min <= 0 && $max >= 0 ? 0 : $min < 0 ? $max : $min;
        return shrink_integer($current, $target, !!1);
    }

    die "Invalid context value passed to integer\n"
        if $context != 0 && ($current <=> 0) != ($context <=> 0);

    # Last chance: the previous value might have been rejected for unrelated reasons
    if ($current > 0 && $current == $context + 1 && $current > $self->{min}
        || $current < 0 && $current == $context - 1 && $current < $self->{max}) {
        return Stream->of(Value->new($context));
    }

    return shrink_integer($current, $context, !!0);
}

sub integer (@args) {
    my $c   = parse_options('fc->integer', [ qw(min max) ], \@args);
    my $min = $c->{min} // -0x80000000;
    my $max = $c->{max} // 0x7fffffff;
    fail('fc->integer minimum value should be an integer') unless is_integer($min + 0);
    fail('fc->integer maximum value should be an integer') unless is_integer($max + 0);
    fail('fc->integer maximum value should be equal or greater than the minimum one')
        if $min > $max;

    return __PACKAGE__->new(int($min), int($max));
}

sub nat (@args) {
    my $max =
        @args == 1 && !ref $args[0] ? $args[0] : parse_options('fc->nat', ['max'], \@args)->{max};
    $max //= 0x7fffffff;
    fail('fc->nat value should be greater than or equal to 0') if $max < 0;
    fail('fc->nat maximum value should be an integer') unless is_integer($max + 0);

    return __PACKAGE__->new(0, int($max));
}

sub max_safe_integer () { __PACKAGE__->new(-MAX_SAFE_INTEGER, MAX_SAFE_INTEGER) }

sub max_safe_nat () { __PACKAGE__->new(0, MAX_SAFE_INTEGER) }

1;
