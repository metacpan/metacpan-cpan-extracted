package Test2::Tools::FastCheck::Property;

use v5.36;

# Ported from src/check/property/Property.ts, src/check/property/_internals/PropertyImplem.ts and
# src/check/property/_internals/ToFrequency.ts
#
# Result of a run: undef in case of success, an instance of Precondition when
# skipped, { error => ... } in case of failure. When the predicate returns something
# awaitable, the run lasts until it is settled: nothing above has to be asynchronous.

use Exporter 'import';
use Scalar::Util qw(blessed);
use Test2::Tools::FastCheck::Arbitrary qw(is_arbitrary);
use Test2::Tools::FastCheck::Arbitrary::Tuple qw(tuple);
use Test2::Tools::FastCheck::Arbitrary::Wrappers qw(no_undef_as_context remove_undef_context);
use Test2::Tools::FastCheck::Awaitable qw(wait_if_needed);
use Test2::Tools::FastCheck::Precondition qw(is_precondition_failure);
use Test2::Tools::FastCheck::Stream;
use Test2::Tools::FastCheck::Util qw(fail);

our @EXPORT_OK = qw(property is_property run_id_to_frequency);

# A sub without any explicit return returns its last evaluated statement: the
# failure might come as a surprise.
use constant FAILED_BY_RETURNING_FALSE =>
    'Property failed by returning false (end it with "return;" if its result is not meant to be checked)';

sub is_property ($v) {
    !!(blessed($v) && $v->can('run') && $v->can('generate') && $v->can('shrink'));
}

sub run_id_to_frequency ($run_id) { 2 + int(log($run_id + 1) * 0.4342944819032518) }

# $predicate receives the raw value produced by the arbitrary
sub new ($class, $arb, $predicate) { bless { arb => $arb, predicate => $predicate }, $class }

sub generate ($self, $mrng, $run_id = undef) {
    return no_undef_as_context(
        $self->{arb}->generate($mrng, defined $run_id ? run_id_to_frequency($run_id) : undef)
    );
}

sub shrink ($self, $value) {
    my $context = $value->context;
    return Test2::Tools::FastCheck::Stream->nil
        if !defined $context && !$self->{arb}->can_shrink_without_context($value->value_);
    return $self->{arb}->shrink($value->value_, remove_undef_context($context))
        ->map(\&no_undef_as_context);
}

sub run ($self, $value) {
    my ($output, $error);

    {
        local $@;
        return { error => FAILED_BY_RETURNING_FALSE }
            if eval {
                $output = wait_if_needed(scalar $self->{predicate}->($value));
                1;
            } && defined $output && !$output;

        return undef if $@ eq '' && !ref $@;

        $error = $@;
    }

    return is_precondition_failure($error) ? $error : { error => $error };
}

sub property (@args) {
    my $predicate = pop @args;
    fail('fc->property expects its last parameter to be a code reference')
        unless ref $predicate eq 'CODE';

    is_arbitrary($_) || fail('fc->property expects to receive only arbitraries') for @args;
    my @arbs = map { Test2::Tools::FastCheck::Arbitrary::AlwaysShrinkable->new($_) } @args;

    # @_ aliases the arguments: without a copy, assigning to $_[0] changes the values to shrink
    return __PACKAGE__->new(
        tuple(@arbs),
        sub ($values) {
            my @arguments = @$values;
            return scalar $predicate->(@arguments);
        }
    );
}

1;
