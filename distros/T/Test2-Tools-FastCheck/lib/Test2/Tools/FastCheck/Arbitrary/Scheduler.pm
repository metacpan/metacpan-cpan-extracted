package Test2::Tools::FastCheck::Arbitrary::Scheduler;

use v5.36;

# Ported from src/arbitrary/scheduler.ts and src/arbitrary/_internals/SchedulerArbitrary.ts

use parent 'Test2::Tools::FastCheck::Arbitrary';
use Exporter ();
use Test2::Tools::FastCheck::Scheduler;
use Test2::Tools::FastCheck::Stream;
use Test2::Tools::FastCheck::Util qw(fail parse_options);
use Test2::Tools::FastCheck::Value;

our @EXPORT_OK = qw(scheduler scheduler_for);

BEGIN {
    *import = \&Exporter::import
}

use constant Scheduler => 'Test2::Tools::FastCheck::Scheduler';

sub generate ($self, $mrng, $bias_factor) {
    my $order = Test2::Tools::FastCheck::Scheduler::RandomOrder->new($mrng->clone);
    return Test2::Tools::FastCheck::Value->new(Scheduler->new($order, $self->{future_class}));
}

sub can_shrink_without_context ($self, $value) { !!0 }

sub shrink ($self, $value, $context) { Test2::Tools::FastCheck::Stream->nil }

sub scheduler (@args) {
    my $c = parse_options('fc->scheduler', ['future_class'], \@args);
    return bless { future_class => $c->{future_class} }, __PACKAGE__;
}

# Not an arbitrary but a scheduler. $ordering is either the identifiers of the tasks, 1 being the first one
# to be scheduled, or the text of a scheduler: the order is the one of its lines.
sub scheduler_for ($ordering, @args) {
    my $c   = parse_options('fc->scheduler_for', ['future_class'], \@args);
    my @ids = ref $ordering eq 'ARRAY' ? @$ordering : $ordering =~ /^\s*(?:->\s*)?\[task([0-9]+)\]/mg;

    fail('fc->scheduler_for expects an array reference of identifiers, or the text of a scheduler')
        if !@ids && ref $ordering ne 'ARRAY';

    my $order = Test2::Tools::FastCheck::Scheduler::PredefinedOrder->new(\@ids);
    return Scheduler->new($order, $c->{future_class});
}

1;
