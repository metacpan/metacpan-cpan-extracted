package Test2::Tools::FastCheck::Scheduler;

use v5.36;

# Ported from src/arbitrary/_internals/implementations/SchedulerImplem.ts,
# src/arbitrary/_internals/interfaces/Scheduler.ts and
# src/arbitrary/_internals/helpers/BuildSchedulerFor.ts
#
# Tasks are held until the scheduler releases them, one at a time and in an order of its own.
# waitOne and waitAll are deprecated in fast-check: what they do depends on how many promises are
# chained by the code under test. The other ones do not: they let it react as long as it needs,
# see num_ticks.

use overload '""' => sub ($self, @) { $self->FC_TO_STRING }, 'bool' => sub { 1 }, fallback => 1;
use Scalar::Util qw(refaddr);
use Sub::Util ();
use Test2::Tools::FastCheck::Awaitable
    qw(chain_cancel default_kind is_awaitable num_ticks on_settled repeat tick);
use Test2::Tools::FastCheck::Stringify qw(stringify);
use Test2::Tools::FastCheck::Util qw(fail);

use constant Deferred => 'Test2::Tools::FastCheck::Awaitable::Deferred';

# $order picks the next task. $future_class is optional: class of the awaitables to be returned.
sub new ($class, $order, $future_class = undef) {
    return bless {
        order        => $order,
        source_order => $order->clone,
        future_class => $future_class,
        kind         => $future_class,
        last_task_id => 0,
        scheduled    => [],
        triggered    => [],
        waiters      => [],
    }, $class;
}

sub FC_CLONE ($self) { (ref $self)->new($self->{source_order}->clone, $self->{future_class}) }

# What we return has to work with the event loop of what we have received. A mere Future does not
# tell anything about it: async subs return some whatever the event loop is.
sub _learn_kind ($self, $value = undef) {
    return if defined $self->{future_class};

    if (is_awaitable($value)) {
        $self->{kind} = $value unless defined $self->{kind} && ref $value eq 'Future';
    } else {
        $self->{kind} //= default_kind()
            // fail('Cannot tell what to return, use fc->scheduler(future_class => ...)');
    }

    return;
}

# What the awaitables to be returned have to look like
sub kind ($self) {
    $self->_learn_kind;
    return $self->{kind};
}

# ---------------------------------------------------------------------------
# Scheduling
# ---------------------------------------------------------------------------

# $start gets called once the task has been picked. Returns what the code under test waits for.
sub _schedule ($self, $type, $label, $metadata, $start) {
    my $deferred = Deferred->new;

    push @{ $self->{scheduled} }, {
        type     => $type,
        id       => ++$self->{last_task_id},
        label    => $label,
        metadata => $metadata,
        start    => $start,
        deferred => $deferred,
    };

    $self->_notify($self->{waiters}[0]) if @{ $self->{waiters} };
    return $deferred->awaitable($self->{kind});
}

# The task has already been started, only its outcome is held
sub _schedule_started ($self, $type, $label, $metadata, $task) {
    $self->_learn_kind($task);
    my $output = $self->_schedule($type, $label, $metadata, sub { $task });
    chain_cancel($output, $task);

    return $output;
}

sub schedule ($self, $task, $label = '', $metadata = undef) {
    return $self->_schedule_started('promise', $label, $metadata, $task);
}

# The name is optional for the functions having one
sub schedule_function ($self, @args) {
    my $code = pop @args;
    fail('schedule_function expects its last parameter to be a code reference')
        unless ref $code eq 'CODE';

    my $name = $args[0] // Sub::Util::subname($code) =~ s/.*:://sr =~ s/\A__ANON__\z//r;

    return sub (@values) {
        my $label = "$name(" . join(',', map { stringify($_) } @values) . ')';

        return $self->_schedule_started('function', $label, undef, scalar $code->(@values));
    };
}

# Items: code references, or { builder => sub { ... }, label => '...', metadata => ... }. Each one
# is started after the end of the previous one, other tasks may be released in between.
sub schedule_sequence ($self, $items) {
    $self->_learn_kind;

    my @items = map {
        ref $_ eq 'CODE'
            ? { builder => $_, label => Sub::Util::subname($_) =~ s/.*:://sr =~ s/\A__ANON__\z//r }
            : $_
    } @$items;

    my $deferred = Deferred->new;
    my $sequence = Test2::Tools::FastCheck::Scheduler::Sequence->new;

    my $end = sub ($status) {
        $sequence->{$status} = !!1;
        $deferred->done({ done => $sequence->done, faulty => $sequence->faulty });
    };

    repeat(sub ($next) {
        my $item = shift @items;

        if (!$item) {
            $end->('done');
            return $next->(!!0);
        }

        my $output = $self->_schedule(
            'sequence',
            $item->{label} // '',
            $item->{metadata},
            $item->{builder}
        );

        on_settled(
            $output,
            sub (@) { $next->(!!1) },
            sub (@) {
                $end->('faulty');
                $next->(!!0);
            }
        );
    });

    $sequence->{task} = $deferred->awaitable($self->{kind});
    return $sequence;
}

# A sequence made of a single item, but giving its error
sub schedule_call ($self, $label, $builder) {
    $self->_learn_kind;
    return $self->_schedule('sequence', $label, undef, $builder);
}

sub count ($self) { scalar @{ $self->{scheduled} } }

# ---------------------------------------------------------------------------
# Releasing the tasks
# ---------------------------------------------------------------------------

sub _log ($self, $task, $status, @values) {
    push @{ $self->{triggered} }, {
        %$task{ qw(type id label metadata) },
        status => $status,
        value  => @values && defined $values[0] ? join(',', map { stringify($_) } @values) : undef,
    };

    return;
}

# Lets the task go, then calls $on_end once it is settled
sub _release ($self, $task, $on_end) {
    my $end = sub ($status, $method, @values) {
        $self->_log($task, $status, @values);
        $task->{deferred}->$method(@values);
        $on_end->();
    };

    my ($value, $error);

    {
        local $@;
        $error = [$@]
            unless eval {
                $value = $task->{start}->();
                $self->_learn_kind($value) if is_awaitable($value);
                1;
            };
    }

    return $end->('rejected', 'fail', @$error) if $error;

    on_settled(
        $value,
        sub (@results) { $end->('resolved', 'done', @results) },
        sub (@failure) { $end->('rejected', 'fail', @failure) }
    );

    return;
}

# Several parts of the test may be waiting at the same time. Only the first one releases tasks: they
# are never executed together.
sub _new_waiter (%hooks) {
    return {
        on_wait_start => undef,
        on_wait_idle  => undef,
        %hooks,
        deferred    => Deferred->new,
        num_ticks   => 0,
        is_running  => !!0,
        is_in_task  => !!0,
        is_resolved => !!0,
        on_task_end => undef,
    };
}

# What the waiter was waiting for is there
sub _resolve ($self, $waiter, $method, @values) {
    return if $waiter->{is_resolved};
    $waiter->{is_resolved} = !!1;

    my $settle = sub {
        my $waiters   = $self->{waiters};
        my $was_first = @$waiters && refaddr($waiters->[0]) == refaddr($waiter);

        @$waiters = grep { refaddr($_) != refaddr($waiter) } @$waiters;
        $self->_notify($waiters->[0]) if $was_first && @$waiters;
        $waiter->{deferred}->$method(@values);
    };

    # The task being executed has to end first
    return $waiter->{on_task_end} = $settle if $waiter->{is_in_task};
    $settle->();

    return;
}

# Something might have to be released
sub _notify ($self, $waiter) {
    # How long the code under test can react before we pick a task among the ones it has scheduled
    my $num_ticks = num_ticks($self->{kind});

    if ($waiter->{is_running}) {
        $waiter->{num_ticks} = $num_ticks + 1;    # one of them is being executed
        return;
    }

    $waiter->{is_running} = !!1;
    $waiter->{num_ticks}  = $num_ticks;

    repeat(sub ($next) {
        if (!$waiter->{is_resolved} && $waiter->{num_ticks} > 0) {
            return tick(
                $self->{kind},
                sub {
                    --$waiter->{num_ticks};
                    $next->(!!1);
                }
            );
        }

        if (!$waiter->{is_resolved} && $self->count) {
            my $index = eval { $self->{order}->next_index($self->{scheduled}) };

            if (!defined $index) {
                $waiter->{is_running} = !!0;
                $self->_resolve($waiter, 'fail', $@);
                return $next->(!!0);
            }

            my $task = splice @{ $self->{scheduled} }, $index, 1;
            $waiter->{is_in_task} = !!1;
            $waiter->{on_wait_start}->($waiter) if $waiter->{on_wait_start};

            my $end = sub {
                $waiter->{is_in_task} = !!0;
                $waiter->{num_ticks}  = $num_ticks;
                my $settle = delete $waiter->{on_task_end} // return $next->(!!1);

                $waiter->{is_running} = !!0;
                $settle->();
                $next->(!!0);
            };

            return $self->_release($task, $end);
        }

        $waiter->{is_running} = !!0;
        $waiter->{on_wait_idle}->($waiter) if !$waiter->{is_resolved} && $waiter->{on_wait_idle};
        $next->(!!0);
    });

    return;
}

sub _wait ($self, $waiter, $has_to_launch) {
    if (!$waiter->{is_resolved}) {
        push @{ $self->{waiters} }, $waiter;
        $self->_notify($waiter) if @{ $self->{waiters} } == 1 && ($has_to_launch || $self->count);
    }

    return $waiter->{deferred}->awaitable($self->{kind});
}

# Releases as many tasks as needed for the awaitable to be settled. Same outcome as it.
sub wait_for ($self, $awaitable) {
    $self->_learn_kind($awaitable);
    my $waiter = _new_waiter();

    on_settled(
        $awaitable,
        sub (@results) { $self->_resolve($waiter, 'done', @results) },
        sub (@failure) { $self->_resolve($waiter, 'fail', @failure) }
    );

    return $self->_wait($waiter, !!0);
}

# Releases exactly $count tasks, including the ones still to be scheduled
sub wait_next ($self, $count) {
    $self->_learn_kind;
    my $waiter = _new_waiter(
        on_wait_start => sub ($waiter) { $self->_resolve($waiter, 'done') if --$count <= 0 }
    );
    $self->_resolve($waiter, 'done') if $count <= 0;

    return $self->_wait($waiter, !!0);
}

# Releases everything, including the tasks scheduled by the other ones
sub wait_idle ($self) {
    $self->_learn_kind;
    return $self->_wait(
        _new_waiter(on_wait_idle => sub ($waiter) { $self->_resolve($waiter, 'done') }),
        !!1
    );
}

# ---------------------------------------------------------------------------
# Report
# ---------------------------------------------------------------------------

sub report ($self) {
    return (
        (map { +{%$_} } @{ $self->{triggered} }),
        (
            map { +{ %$_{ qw(type id label metadata) }, status => 'pending', value => undef } }
                @{ $self->{scheduled} }
        )
    );
}

# Something fc->scheduler_for understands
sub FC_TO_STRING ($self) {
    my @lines = map {
        "-> [task$_->{id}] $_->{type}"
            . (length $_->{label} ? "::$_->{label}" : '')
            . " $_->{status}"
            . (defined $_->{value} ? " with value $_->{value}" : '')
    } $self->report;

    return 'fc->scheduler_for([])' unless @lines;
    return "fc->scheduler_for('\n" . join("\n", map { s/([\\'])/\\$1/gr } @lines) . "')";
}

# State of a sequence
package Test2::Tools::FastCheck::Scheduler::Sequence {
    sub new ($class) { bless { done => !!0, faulty => !!0, task => undef }, $class }

    sub done ($self) { $self->{done} }

    sub faulty ($self) { $self->{faulty} }

    sub task ($self) { $self->{task} }
}

# Any order, drawn from the random generator
package Test2::Tools::FastCheck::Scheduler::RandomOrder {
    sub new ($class, $mrng) { bless { source => $mrng, mrng => $mrng->clone }, $class }

    sub clone ($self) { (ref $self)->new($self->{source}) }

    sub next_index ($self, $tasks) { $self->{mrng}->next_int(0, $#$tasks) }
}

# The order of the given identifiers
package Test2::Tools::FastCheck::Scheduler::PredefinedOrder {
    sub new ($class, $ids) { bless { ids => $ids, position => 0 }, $class }

    sub clone ($self) { (ref $self)->new($self->{ids}) }

    sub next_index ($self, $tasks) {
        my $id = $self->{ids}[ $self->{position}++ ]
            // die "Invalid scheduler_for: too many tasks have been scheduled\n";
        my ($index) = grep { $tasks->[$_]{id} == $id } 0 .. $#$tasks;

        return $index // die "Invalid scheduler_for: task $id is not scheduled\n";
    }
}

1;
