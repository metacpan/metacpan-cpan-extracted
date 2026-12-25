package Test2::Tools::FastCheck::Awaitable;

use v5.36;

# Stands in for the promises of JavaScript. Perl has several kinds of them, each one with its event
# loop. This module is the only one aware of it: everything asynchronous relies on four operations,
# given by an adapter:
#   then($awaitable, $on_done, $on_fail)  calls one of them with the outcome, at once or later
#   defer($like)        a pending one, and what settles it: ($awaitable, $done, $fail)
#   wait($awaitable)    runs the event loop until settled, returns the result or dies
#   tick($like, $code)  lets the others progress, then calls $code. Optional.
# $like is either an awaitable or the name of a class: what we return is of the same kind.

use Exporter 'import';
use Scalar::Util qw(blessed);
use Test2::Tools::FastCheck::Util qw(INFINITY fail max parse_options);
use Time::HiRes ();

our @EXPORT_OK = qw(
    chain_cancel default_kind defer is_awaitable num_ticks on_settled outcome_of
    register_awaitable repeat run_steps tick wait_for wait_if_needed with_time_limit
);

# ---------------------------------------------------------------------------
# Event loops, for the awaitables not able to use theirs by themselves
# ---------------------------------------------------------------------------

sub _run_until ($register, $run_once) {
    my $is_over = !!0;
    $register->(sub (@) { $is_over = !!1 });
    $run_once->() until $is_over;
    return;
}

# later($code): calls it from another iteration of the loop
# wait($register): runs the loop until the function given to $register gets called
my %LOOPS = (
    'IO::Async' => {
        file  => 'IO/Async/Loop.pm',
        later => sub ($code) { IO::Async::Loop->new->later($code) },
        wait  => sub ($register) {
            my $loop = IO::Async::Loop->new;    # always the same one
            _run_until($register, sub { $loop->loop_once });
        },
    },
    'Mojo' => {
        file  => 'Mojo/IOLoop.pm',
        later => sub ($code) { Mojo::IOLoop->next_tick(sub (@) { $code->() }) },
        wait  => sub ($register) {
            my $reactor = Mojo::IOLoop->singleton->reactor;
            _run_until($register, sub { $reactor->one_tick });
        },
    },
    'AnyEvent' => {
        file  => 'AnyEvent.pm',
        later => sub ($code) {
            my $timer;

            $timer = AnyEvent->timer(
                after => 0,
                cb    => sub {
                    undef $timer;
                    $code->();
                }
            );
        },
        wait => sub ($register) {
            my $condvar = AnyEvent->condvar;
            $register->(sub (@) { $condvar->send });
            $condvar->recv;
        },
    },
    'EV' => {
        file => 'EV.pm',
        wait => sub ($register) { _run_until($register, sub { EV::run(EV::RUN_ONCE()) }) },
    },
    'Future::IO' => {
        file  => 'Future/IO.pm',
        later => sub ($code) { Future::IO->sleep(0)->on_ready(sub (@) { $code->() }) },
        wait  => sub ($register) {
            _run_until($register, sub { Future::IO->sleep(0.001)->await });
        },
    },
);

# When nothing tells which one is in use
sub _loaded_loops () {
    return grep { $INC{ $_->{file} } } @LOOPS{ 'IO::Async', 'Mojo', 'AnyEvent', 'Future::IO' };
}

# What has to be executed as soon as we wait for something, when there is no event loop at all
my @microtasks;

sub _run_microtasks ($is_settled) {
    shift(@microtasks)->() while !$is_settled->() && @microtasks;
    return;
}

# The next iteration of any loop: the first one to run gets it
sub _postpone ($code) {
    my @loops = _loaded_loops() or return push @microtasks, $code;

    my $has_run  = !!0;
    my $run_once = sub (@) {
        return if $has_run;
        $has_run = !!1;
        $code->();
    };

    $_->{later}->($run_once) for @loops;
    return;
}

# ---------------------------------------------------------------------------
# Adapters
# ---------------------------------------------------------------------------

# Some of them complete the errors with the place reading them: here, it tells nothing
sub _without_our_location ($error) {
    return $error if ref $error;

    my $file = quotemeta __FILE__;
    return $error =~ s/ at $file line [0-9]+(?:, <[^>]*> (?:line|chunk) [0-9]+)?\.?\n\z//r;
}

# Calls $on_done or $on_fail, given a function returning the results or dying
sub _dispatch ($read, $on_done, $on_fail) {
    my (@results, $error);

    {
        local $@;
        $error = [ _without_our_location($@) ]
            unless eval {
                @results = $read->();
                1;
            };
    }

    return $error ? $on_fail->(@$error) : $on_done->(@results);
}

# The functions received by `then` have to keep the awaitable alive: nothing else might

# Any class following Future::AsyncAwait::Awaitable
my %AWAITABLE = (
    then => sub ($awaitable, $on_done, $on_fail) {
        my $on_ready = sub (@) { _dispatch(sub { $awaitable->AWAIT_GET }, $on_done, $on_fail) };
        return $awaitable->AWAIT_IS_READY ? $on_ready->() : $awaitable->AWAIT_ON_READY($on_ready);
    },
    defer => sub ($like) {
        my $awaitable = (ref $like ? $like : $like->AWAIT_NEW_DONE)->AWAIT_CLONE;

        return (
            $awaitable,
            sub (@results) { $awaitable->AWAIT_DONE(@results) },
            sub ($error, @) { $awaitable->AWAIT_FAIL($error) }
        );
    },
    wait => sub ($awaitable) {
        $awaitable->AWAIT_IS_READY ? $awaitable->AWAIT_GET : $awaitable->AWAIT_WAIT;
    },
);

# The loop used by the subclasses: IO::Async::Future, Future::Mojo, AnyEvent::Future...
sub _loop_of_future ($like) {
    return $LOOPS{'IO::Async'} if $like->isa('IO::Async::Future');
    return $LOOPS{'Mojo'} if $like->isa('Future::Mojo');
    return $LOOPS{'AnyEvent'} if $like->isa('AnyEvent::Future');
    return $LOOPS{'Future::IO'} if $like->isa('Future::IO::_DefaultImpl::F');

    return undef;
}

# A subclass of Future running its own event loop
sub _has_own_await ($like) {
    return !$like->isa('Test2::Tools::FastCheck::Awaitable::Future')
        && $like->can('await') != Future->can('await');
}

sub _run_future ($future) {
    _run_microtasks(sub { $future->is_ready });

    # An instance of Future does not know any event loop, but async subs return some by default
    return if $future->is_ready;

    # Same for an IO::Async::Future created out of nothing
    if (_has_own_await($future) && !($future->isa('IO::Async::Future') && !$future->loop)) {
        $future->await;
        return;
    }

    my $loop = _loop_of_future($future) // (_loaded_loops())[0]
        // die 'Waiting for a Future that nothing can settle, '
        . "such as a task not released by the scheduler\n";
    $loop->{wait}->(sub ($stop) { $future->on_ready($stop) });

    return;
}

my %FUTURE = (
    then => sub ($future, $on_done, $on_fail) {
        $future->on_ready(
            sub (@) {
                return $on_done->($future->result) if $future->is_done;

                # A failure can have a category and details, the code under test may rely on them
                return $on_fail->($future->is_cancelled ? 'cancelled' : $future->failure);
            }
        );
    },
    defer => sub ($like) {
        my $class  = ref $like || $like;
        my $future =
            $class eq 'Future' ? Test2::Tools::FastCheck::Awaitable::Future->new : $like->new;

        return (
            $future,
            sub (@results) { $future->done(@results) },
            sub ($error, @details) {
                $future->fail($error || 'Rejected without any reason', @details);
            }
        );
    },
    wait => sub ($future) {
        _run_future($future);
        return $future->result;
    },
    tick => sub ($like, $code) {
        my $loop = _loop_of_future($like);

        return $loop->{later}->($code) if $loop;

        # Unless we do not know how to use its loop
        _has_own_await($like) ? $code->() : _postpone($code);
    },
    # They call back at once: the code under test has already done all what it can
    num_ticks => 1,
);

# A Future which can be waited for. There is no dependency on Future: the tests using it load it.
package Test2::Tools::FastCheck::Awaitable::Future {
    our @ISA = ('Future');

    sub await ($self) {
        Test2::Tools::FastCheck::Awaitable::_run_future($self);
        return $self;
    }
}

my %MOJO_PROMISE = (
    %AWAITABLE,
    # AWAIT_WAIT does nothing inside of a running loop
    wait => sub ($promise) {
        my $reactor = $promise->ioloop->reactor;
        $reactor->one_tick until $promise->AWAIT_IS_READY;
        return $promise->AWAIT_GET;
    },
);

# Also the one to be used with Coro
my %CONDVAR = (
    then => sub ($condvar, $on_done, $on_fail) {
        my $other = $condvar->cb;

        $condvar->cb(sub (@) {
            $other->($condvar) if $other;
            _dispatch(sub { $condvar->recv }, $on_done, $on_fail);
        });
    },
    defer => sub ($like) {
        my $condvar = AnyEvent->condvar;

        return (
            $condvar,
            sub (@results) { $condvar->send(@results) },
            sub ($error, @) { $condvar->croak($error || 'Rejected without any reason') }
        );
    },
    wait => sub ($condvar) { $condvar->recv },
    # The threads of Coro run in the event loop too
    tick => sub ($like, $code) { $LOOPS{'AnyEvent'}{later}->($code) },
);

# The ones from which `then` gives another promise. It has to be used to mark a failure as handled.
sub _then ($promise, $on_done, $on_fail) {
    $promise->then(
        sub (@results) {
            $on_done->(@results);
            return;
        },
        sub (@failure) {
            $on_fail->(@failure);
            return;
        }
    );
}

sub _from_deferred ($deferred) {
    return (
        $deferred->promise,
        sub (@results) { $deferred->resolve(@results) },
        sub (@failure) { $deferred->reject(@failure) }
    );
}

# Runs the loop until the promise is settled
sub _wait_with ($loop, $promise) {
    my ($error, @results);

    $loop->{wait}->(sub ($stop) {
        _then(
            $promise,
            sub (@values) {
                @results = @values;
                $stop->();
            },
            sub ($reason = undef, @) {
                $error = [$reason];
                $stop->();
            }
        );
    });
    die $error->[0] if $error;

    return $results[0];
}

# The one given to Promise::XS::use_event cannot be read, but it is the one calling us back
sub _loop_of_promise_xs () {
    my $is_called = !!0;

    for my $loop (_loaded_loops()) {
        Promise::XS::resolved()->then(sub { $is_called = !!1; return });
        $loop->{wait}->(sub ($stop) { $loop->{later}->($stop) });
        return $loop if $is_called;
    }

    die "Waiting for a promise without any event loop: see Promise::XS::use_event\n";
}

my %PROMISE_XS = (
    then  => \&_then,
    defer => sub ($like) { _from_deferred(Promise::XS::deferred()) },
    # Not AWAIT_WAIT: the one of Promise::XS 0.21 crashes if the stack of Perl grows in the meantime
    wait => sub ($promise) {
        if ($promise->AWAIT_IS_READY) {
            # Otherwise, it would warn about an unhandled failure
            _then($promise, sub (@) { }, sub (@) { });
            return $promise->AWAIT_GET;
        }

        state $loop = _loop_of_promise_xs();
        return _wait_with($loop, $promise);
    },
);

my %LOOP_OF_PROMISES = (
    'Promises::Deferred::AE'        => 'AnyEvent',
    'Promises::Deferred::AnyEvent'  => 'AnyEvent',
    'Promises::Deferred::EV'        => 'EV',
    'Promises::Deferred::IO::Async' => 'IO::Async',
    'Promises::Deferred::Mojo'      => 'Mojo',
);

my %PROMISES = (
    then  => \&_then,
    defer => sub ($like) { _from_deferred(Promises::deferred()) },
    wait  => sub ($promise) {
        no warnings 'once';
        my $loop = $LOOPS{ $LOOP_OF_PROMISES{$Promises::Backend} // '' }
            // die "Waiting for a promise without any event loop: choose a backend of Promises\n";

        return _wait_with($loop, $promise);
    },
);

# The first one matching gets used, before looking for the methods of Future::AsyncAwait::Awaitable
my @ADAPTERS = (
    [ 'Future' => \%FUTURE ],
    [ 'Mojo::Promise' => \%MOJO_PROMISE ],
    [ 'Promise::XS::Promise' => \%PROMISE_XS ],
    [ 'AnyEvent::CondVar' => \%CONDVAR ],
    [ 'Promises::Promise' => \%PROMISES ],
);

sub _adapter_of ($like) {
    my $class = blessed($like) // $like;

    for my $entry (@ADAPTERS) {
        return $entry->[1] if $class->isa($entry->[0]);
    }

    return $class->can('AWAIT_WAIT') ? \%AWAITABLE : undef;
}

sub register_awaitable ($class, @args) {
    my $adapter = parse_options('fc->register_awaitable', [ qw(then defer wait tick) ], \@args);

    for my $name (qw(then defer wait)) {
        fail("fc->register_awaitable expects a function called '$name'") unless $adapter->{$name};
    }

    @ADAPTERS = ([ $class => $adapter ], grep { $_->[0] ne $class } @ADAPTERS);
    return;
}

# ---------------------------------------------------------------------------
# Operations
# ---------------------------------------------------------------------------

sub is_awaitable ($value) {
    my $class = blessed($value) // return !!0;
    return !!1 if _adapter_of($class);

    # Considering it as any other value would hide what it is going to tell
    fail("Cannot wait for instances of $class, describe them with fc->register_awaitable")
        if $value->can('then');

    return !!0;
}

# Also accepts the values which are not awaitable, as Promise.resolve does
sub on_settled ($value, $on_done, $on_fail) {
    is_awaitable($value)
        ? _adapter_of($value)->{then}->($value, $on_done, $on_fail)
        : $on_done->($value);

    return;
}

sub defer ($like) {
    my $adapter = _adapter_of($like)
        // fail("Cannot create instances of $like, describe them with fc->register_awaitable");

    return $adapter->{defer}->($like);
}

# Same as `await Promise.resolve()`
sub tick ($like, $code) {
    my $adapter = _adapter_of($like);

    if ($adapter->{tick}) {
        $adapter->{tick}->($like, $code);
        return;
    }

    my ($is_inside, $has_been_called) = (!!1, !!0);

    my $on_settled = sub (@) {
        $has_been_called = !!1;
        $code->() unless $is_inside;
    };

    my ($awaitable, $done) = $adapter->{defer}->($like);
    $adapter->{then}->($awaitable, $on_settled, $on_settled);
    $done->();
    $is_inside = !!0;

    # This kind calls back at once: nothing had time to progress
    _postpone($code) if $has_been_called;

    return;
}

# How many of them until nothing can progress by itself, when promises are chained
sub num_ticks ($like) { _adapter_of($like)->{num_ticks} // 50 }

# Cancelling what the code under test has received also cancels the task it stands for
sub chain_cancel ($from, $to) {
    return unless $from->isa('Future') && blessed($to) && $to->isa('Future');
    $from->on_cancel($to) unless $to->is_ready;

    return;
}

# What it has been settled with, without waiting for it: undef, [ done => ... ] or [ fail => ... ]
sub outcome_of ($awaitable) {
    return undef unless $awaitable->can('AWAIT_IS_READY') && $awaitable->AWAIT_IS_READY;

    return _dispatch(
        sub { $awaitable->AWAIT_GET },
        sub (@results) { [ done => @results ] },
        sub ($error) { [ fail => $error ] }
    );
}

my %CLASSES = (
    'Future.pm'       => 'Future',
    'Mojo/Promise.pm' => 'Mojo::Promise',
    'Promise/XS.pm'   => 'Promise::XS::Promise',
    'Promises.pm'     => 'Promises::Promise',
);

# The kind of awaitable to return when we have not received any. The one of the async subs calling us
# if there are some: the option future_class of Future::AsyncAwait can be read as any other pragma.
# Otherwise, the only one the test has loaded.
sub default_kind () {
    for (my $level = 1; my @frame = caller $level; ++$level) {
        my $hints = $frame[10] // next;

        return $hints->{'Future::AsyncAwait/future'} if $hints->{'Future::AsyncAwait/future'};
        return 'Future' if $hints->{'Future::AsyncAwait/async'};
    }

    my @classes = map { $CLASSES{$_} } grep { $INC{$_} } sort keys %CLASSES;
    return $classes[0] if @classes == 1;

    # May also be there as the event loop of the others
    return !@classes && $INC{'AnyEvent.pm'} ? 'AnyEvent::CondVar' : undef;
}

# ---------------------------------------------------------------------------
# Waiting, from code which is not asynchronous
# ---------------------------------------------------------------------------

sub _now () { Time::HiRes::clock_gettime(Time::HiRes::CLOCK_MONOTONIC()) }

our $time_limit;    # the closest one: { time => ..., is_expired => ... }

# Until $code returns, wait_for dies once the time has elapsed. In this case, $result_if_expired gets
# returned, whatever $code makes of this error. What does not wait for anything is never interrupted.
sub with_time_limit ($seconds, $result_if_expired, $code) {
    return $code->() if $seconds == INFINITY;

    my $limit         = { time => _now() + $seconds, is_expired => !!0 };
    my $is_closest    = !$time_limit || $limit->{time} < $time_limit->{time};
    local $time_limit = $is_closest ? $limit : $time_limit;
    my $result        = $code->();

    return $limit->{is_expired} ? $result_if_expired : $result;
}

# Same as what would have happened without our own handler
sub _trigger_alarm ($handler) {
    return if ($handler // '') eq 'IGNORE';

    if (ref $handler || ($handler // '') !~ /\A(?:DEFAULT)?\z/) {
        no strict 'refs';
        return $handler->('ALRM');
    }

    $SIG{ALRM} = 'DEFAULT';
    kill ALRM => $$;    # received at the end of the current handler

    return;
}

# Calls $on_elapsed if $code lasts for too long. The test may have an alarm too: it still has to be
# triggered, before ours or once $code has ended.
sub _with_alarm ($seconds, $on_elapsed, $code) {
    my $start   = _now();
    my $theirs  = Time::HiRes::alarm(0);
    my $handler = $SIG{ALRM};
    my $first   = $theirs && $theirs < $seconds ? $theirs : $seconds;
    my $is_over = !!0;
    my ($is_ok, $result, $error);

    # A signal received right before the event loop starts to sleep does not wake it up, hence the
    # interval. EV does not wake up at all for them.
    my $set_alarm = sub {
        my $ours = $seconds - (_now() - $start);
        my $next = $theirs && $theirs < $seconds ? $theirs - (_now() - $start) : $ours;
        Time::HiRes::alarm(max($next, 0.001), 0.05);
    };

    {
        local $SIG{ALRM} = sub (@) {
            my $elapsed = _now() - $start;

            if ($theirs && $elapsed >= $theirs) {
                $theirs = 0;
                $set_alarm->() unless $is_over;
                _trigger_alarm($handler);
            }

            $on_elapsed->() if $elapsed >= $seconds;
        };

        my $timer;

        if ($INC{'EV.pm'}) {
            EV::now_update();    # its clock stops outside of the event loop
            $timer = EV::timer($seconds, 0.05, $on_elapsed);
        }

        $set_alarm->();

        $is_ok = eval {
            $result = $code->();
            1;
        };
        $error = $@;

        # Without any handler, the signal would kill the process. It may still come right after having
        # stopped the alarm, on macOS at least.
        $is_over = !!1;
        Time::HiRes::alarm(0);
        Time::HiRes::sleep(0.001) if _now() - $start >= $first - 0.001;
    }

    Time::HiRes::alarm(max($theirs - (_now() - $start), 0.001)) if $theirs;
    die $error unless $is_ok;

    return $result;
}

# What is settled first: the awaitable, or another one settled by the clock. Dying from the handler
# of a signal is not an option, the event loops do not expect it.
sub _wait_until ($limit, $adapter, $awaitable) {
    my ($race, $done, $fail) = $adapter->{defer}->($awaitable);
    my $is_settled = !!0;

    my $settle_once = sub ($settle, @outcome) {
        return if $is_settled;
        $is_settled = !!1;
        $settle->(@outcome);
    };

    my $expire = sub (@) {
        return if $is_settled;
        $limit->{is_expired} = !!1;
        $settle_once->($fail, "Time limit exceeded\n");
    };

    $adapter->{then}->(
        $awaitable,
        sub (@results) { $settle_once->($done, @results) },
        sub (@failure) { $settle_once->($fail, @failure) }
    );

    my $remaining = $limit->{time} - _now();
    $expire->() if $remaining <= 0;
    return $adapter->{wait}->($race) if $is_settled;

    return _with_alarm($remaining, $expire, sub { $adapter->{wait}->($race) });
}

# Runs the event loop until it is settled. Returns its first result, or dies.
sub wait_for ($awaitable) {
    my $adapter = _adapter_of($awaitable);
    my ($result, $error);

    {
        local $@;
        $error = [ _without_our_location($@) ]
            unless eval {
                _run_microtasks(sub { outcome_of($awaitable) }) if @microtasks;
                $result =
                    $time_limit
                    ? _wait_until($time_limit, $adapter, $awaitable)
                    : $adapter->{wait}->($awaitable);
                1;
            };
    }

    return $result unless $error;

    # Perl adds the place calling die to the errors not ending with a new line
    my ($reason) = @$error;
    die defined $reason && !ref $reason ? $reason =~ s/(?<!\n)\z/\n/r : $reason;
}

sub wait_if_needed ($value) { is_awaitable($value) ? wait_for($value) : $value }

# ---------------------------------------------------------------------------
# Async functions, without depending on Future::AsyncAwait
# ---------------------------------------------------------------------------

# Calls $step->($next) again and again, until $next receives a false value. Some of the awaitables
# call back at once and others later: without this loop, the first ones would exhaust the stack.
sub repeat ($step) {
    while (1) {
        my ($is_inside, $has_ended, $goes_on) = (!!1, !!0, !!0);

        $step->(sub ($value) {
            ($has_ended, $goes_on) = (!!1, $value);
            repeat($step) if $goes_on && !$is_inside;
        });

        $is_inside = !!0;
        return unless $has_ended && $goes_on;
    }
}

# Each step receives what the previous one has returned, or what it has been resolved with when it
# is awaitable. Returns an awaitable resolved with the result of the last step.
sub run_steps ($like, @steps) {
    my $deferred = Test2::Tools::FastCheck::Awaitable::Deferred->new;
    my ($last_awaitable, @previous);

    repeat(sub ($next) {
        my $step = shift @steps;

        if (!$step) {
            $deferred->done(@previous);
            return $next->(!!0);
        }

        my ($value, $error);

        {
            local $@;
            $error = [$@]
                unless eval {
                    $value          = $step->(@previous);
                    $last_awaitable = $value if is_awaitable($value);
                    1;
                };
        }

        if ($error) {
            $deferred->fail(@$error);
            return $next->(!!0);
        }

        on_settled(
            $value,
            sub (@results) {
                @previous = @results;
                $next->(!!1);
            },
            sub (@failure) {
                $deferred->fail(@failure);
                $next->(!!0);
            }
        );
    });

    return $deferred->awaitable($like // $last_awaitable // default_kind());
}

# An outcome, for which the awaitable gets created as late as possible. By then, something related
# to the event loop in use has probably been received: it is what we have to look like.
package Test2::Tools::FastCheck::Awaitable::Deferred {
    sub new ($class) { bless { outcome => undef, settle => undef }, $class }

    sub done ($self, @results) { $self->_settle(done => @results) }

    sub fail ($self, @failure) { $self->_settle(fail => @failure) }

    sub _settle ($self, $kind, @values) {
        return if $self->{outcome};

        $self->{outcome} = [ $kind, @values ];
        $self->{settle}{$kind}->(@values) if $self->{settle};

        return;
    }

    sub awaitable ($self, $like) {
        Test2::Tools::FastCheck::Util::fail(
            'Cannot tell which kind of awaitable to return, choose it with future_class'
        )
            unless defined $like;

        my ($awaitable, $done, $fail) = Test2::Tools::FastCheck::Awaitable::defer($like);
        $self->{settle} = { done => $done, fail => $fail };

        if ($self->{outcome}) {
            my ($kind, @values) = @{ $self->{outcome} };
            $self->{settle}{$kind}->(@values);
        }

        return $awaitable;
    }
}

1;
