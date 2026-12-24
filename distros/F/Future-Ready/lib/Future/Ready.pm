package Future::Ready;

use v5.24;
use warnings;
use Future 0.54 ();
use Exporter qw(import);
use Hash::Util::FieldHash qw(fieldhash);
use Scalar::Util qw(blessed refaddr weaken);

our $VERSION = '0.001000';
our @EXPORT_OK = qw(select_ready);

fieldhash my %listeners;
my $serial = 0;

sub _warn {
    local $@;
    eval { warn @_ };
}

sub _invoke {
    my ($source, $callback) = @_;
    local $@;
    eval { $callback->($source); 1 } or _warn($@);
}

sub _dispatch {
    my ($source) = @_;
    my $queue = delete $listeners{$source} or return;
    for my $id (sort { $a <=> $b } keys %$queue) {
        # An earlier viewer may have removed this one during delivery.
        my $callback = delete $queue->{$id} or next;
        _invoke($source, $callback);
    }
}

sub _subscribe_ready {
    my ($source, $callback) = @_;
    if ($source->is_ready) {
        _invoke($source, $callback);
        return bless [], 'Future::Ready::_Registration';
    }

    my $first = !exists $listeners{$source};
    my $queue = $listeners{$source} //= {};
    my $id = ++$serial;
    $queue->{$id} = $callback;
    if ($first) {
        # XS 0.16 may pass a reassigned invocant to a later callback.
        my $original = $source;
        weaken $original;
        local $@;
        eval {
            $source->on_ready(sub { _dispatch($original) if defined $original });
            1;
        } or do {
            delete $listeners{$source};
            die $@;
        };
    }
    my $reg = bless [$queue, $id], 'Future::Ready::_Registration';
    weaken $reg->[0];
    return $reg;
}

sub Future::Ready::_Registration::remove {
    my ($queue, $id) = splice @{$_[0]};
    delete $queue->{$id} if $queue;
    return;
}

sub _cancel {
    my ($f, $role) = @_;
    local $@;
    eval {
        $f->cancel unless $f->is_ready || $f->is_cancelled;
        1;
    } or _warn("$role cancellation failed: ", $@);
}

# Only the result owns this state. A source may outlive every viewer.
sub _detach {
    my ($state) = @_;
    my $inputs = delete $state->{inputs} or return;
    $_->remove for @{delete $state->{registrations}};
    _cancel($_, 'Owned input') for @{delete $state->{owned}};
    _cancel(delete $state->{timer}, 'Timer') if defined $state->{timer};
}

sub Future::Ready::_Wait::DESTROY {
    _detach($_[0]) unless ${^GLOBAL_PHASE} eq 'DESTRUCT';
}

sub _settle {
    my ($state) = @_;
    my $out = $state->{result};
    return unless defined $out && $state->{inputs};
    # A cancellation hook may complete another input synchronously.
    my @ready = grep { $_->is_ready } @{$state->{inputs}};
    my @failure;
    if (defined(my $timer = $state->{timer})) {
        @failure = $timer->failure if $timer->is_failed;
        @failure = ("Timeout Future cancelled upstream\n") if $timer->is_cancelled;
    }

    _detach($state);
    return if $out->is_ready || $out->is_cancelled;
    @failure ? $out->fail(@failure) : $out->done(@ready);
}

sub select_ready {
    my (@inputs, @owned, %role, $timer, $has_timeout);
    while (@_) {
        my $arg = shift;
        if (!ref($arg) && defined($arg) && $arg eq 'timeout') {
            die "Duplicate timeout option\n" if $has_timeout++;
            die "Missing timeout value\n" unless @_;
            $timer = shift;
            next;
        }
        my $own = !ref($arg) && defined($arg) && $arg eq 'owned';
        my $group = $own ? shift : [$arg];
        die "Expected an array of owned inputs\n" unless ref($group) eq 'ARRAY';
        for my $f (@$group) {
            die "Expected a Future input\n" unless blessed($f) && $f->isa('Future');
            my $id = refaddr $f;
            if (exists $role{$id}) {
                die "A Future cannot be borrowed and owned\n" if $role{$id} != $own;
                next;
            }
            $role{$id} = $own;
            push @inputs, $f;
            push @owned, $f if $own;
        }
    }
    die "Expected at least one input\n" unless @inputs;

    my @sources = @inputs;
    if (defined $timer) {
        die "Expected a timeout Future\n" unless blessed($timer) && $timer->isa('Future');
        die "Timeout cannot also be an input\n" if exists $role{refaddr $timer};
        # The timer gets first choice of driver, never a place in the result.
        unshift @sources, $timer;
    }
    my ($proto) = grep { ref($_) ne 'Future' } @sources;
    my $out = defined($proto) ? $proto->new : Future->new;
    my $state = bless {
        result => $out, timer => $timer,
        inputs => \@inputs, owned => \@owned, registrations => [],
    }, 'Future::Ready::_Wait';
    weaken $state->{result};
    $out->on_ready(sub { _detach($state) });

    if (grep { $_->is_ready } @sources) {
        _settle($state);
        return $out;
    }

    my $weak = $state;
    weaken $weak;
    my $notify = sub { _settle($weak) if $weak };
    for my $input (@sources) {
        my $reg = _subscribe_ready($input, $notify);
        unless ($state->{inputs}) {
            $reg->remove;
            last;
        }
        push @{$state->{registrations}}, $reg;
    }
    return $out;
}

1;

__END__

=encoding UTF-8

=head1 NAME

Future::Ready - Wait for shared Futures without cancelling their work

=head1 SYNOPSIS

    use Future;
    use Future::Ready qw(select_ready);

    my $report = Future->new;    # Shared by all viewers
    my $left   = Future->new;    # This viewer's disconnect signal
    my $wait   = select_ready($report, $left);

    $left->done;                 # This viewer leaves first
    my @ready = $wait->get;      # Just $left

    $report->done("42 orders");  # Other viewers can still get the report

=head1 DESCRIPTION

Two people open the same report. One closes their tab. That viewer
can stop waiting while the other still receives the report. The
service that started the job keeps responsibility for its result or
failure, even if both viewers leave.

B<The caller owns its wait. The producer owns the shared work.>

Use C<await $report> when you want the result. Use C<select_ready> when
you need to know which operations finished and decide what to do next.
Import it explicitly. Nothing is exported by default.

Future::Ready requires Perl 5.24 and L<Future> 0.54 or later. The
examples using C<await> also use L<Future::AsyncAwait>.

=head1 MOTIVATION

We wrote this module because a simple question got awkward with plain
L<Future>. Is the report ready, or has this viewer gone away?

Both C<$report> and C<$left> are ordinary Futures.

    my $report = Future->new;    # One per query, shared by all viewers
    my $left   = Future->new;    # One per viewer

They start out pending. When the query succeeds, the database callback
calls C<< $report->done(@rows) >>. When this viewer disconnects, the
connection's callback calls C<< $left->done >>. Either can happen first.

The obvious way to wait for either event is

    await Future->wait_any($report, $left);

If the viewer leaves first, C<wait_any> cancels the report for everyone.
If the report succeeds first, C<wait_any> cancels C<$left>. Now
C<< $left->is_ready >> is true even though the viewer is still there.

Passing both Futures with C<also> prevents C<wait_any> from cancelling
either one.

    await Future->wait_any(also => $report, also => $left);

But if the producer cancels the report, C<wait_any> keeps waiting for
the viewer to leave. If the report fails, C<await> throws before we
can check whether the viewer is still there.

We can use C<wait_all> on a single Future to get a signal that succeeds
whenever the report finishes, even on failure or cancellation.

    # Once per report
    my $finished = Future->wait_all($report);

    # Once per viewer
    await Future->wait_any(also => $finished, also => $left);
    return if $left->is_ready;
    show_rows($report->get);

Now the producer keeps two Futures for one report. Every viewer has
to know which one to wait on and which one to read.

With C<select_ready> each viewer waits on the report itself. Here is
a complete example with two viewers. We can call C<done> ourselves
to simulate the disconnect and the query finishing.

    use v5.24;
    use Future;
    use Future::AsyncAwait;
    use Future::Ready qw(select_ready);

    async sub view_report {
        my ($name, $report, $left) = @_;

        await select_ready($report, $left);
        return if $left->is_ready;
        say "$name sees ", $report->get;
    }

    my $report     = Future->new;
    my $alice_left = Future->new;
    my $bob_left   = Future->new;

    my $alice = view_report("Alice", $report, $alice_left);
    my $bob   = view_report("Bob",   $report, $bob_left);

    $alice_left->done;             # Alice closes her tab
    $report->done("42 orders");    # The query finishes

    $alice->get;
    $bob->get;

C<$alice> and C<$bob> are the Futures returned by the two calls to
C<view_report>. When Alice leaves, C<$alice> finishes while C<$report>
and C<$bob> stay pending. When the query finishes, the only output is
C<Bob sees 42 orders>.

There is a cost to repeated waits, too. In one test, 10,000 viewers
came and went while a single report was running. Both versions released
every viewer. On Future::PP, the C<wait_any> version left 10,000 callback
records on C<$finished> until the report finished. C<select_ready> left
one on C<$report>.

=head1 FUNCTIONS

=head2 select_ready

    my $wait = select_ready(
        $work,
        owned   => [$observer],
        timeout => $timer,
    );

Returns a L<Future> that succeeds with the original ready inputs,
including failed and cancelled inputs. The caller can inspect each
one and call C<get> or C<failure> as appropriate. The wait never reads
input results or chooses which to handle first.

The snapshot is taken immediately if anything is ready at entry,
otherwise at the first readiness notification. Each object appears
once in order of first appearance. A later completion cannot change
the list. A caller reading several streams may need to handle more
than one result before issuing another read.

Ordinary inputs are borrowed. Cancelling the wait or dropping the last
reference to a pending wait detaches that viewer. Keep a reference to
the wait for as long as you need it. A live wait keeps its inputs alive.

=head3 owned

Supply an array reference of disposable inputs. Each list contributes
inputs in place. You can give several lists. On completion, cancellation
or discard the wait attempts to cancel each remaining pending owned input.

The wait never calls C<cancel> on a borrowed input. B<Cancellation can
propagate through dependencies.> Even if only one viewer uses a Future
created by C<< $report->then(...) >>, cancelling it can cancel the shared
report. Use C<owned> only when the entire cancellation path is safe.
Instead, borrow the report and render it after the wait.

    my @ready = await select_ready($report, timeout => $timer);
    return show_timeout() unless @ready;
    return render_html($report->get);

A borrowed departure signal can be checked after a wait. For example,
a viewer can reuse one signal over many ticks.

    while (!$left->is_ready) {
        my $tick = $hub->next_tick;
        await select_ready($tick, $left);
        last if $left->is_ready;
        await send_tick($tick->get);
    }

B<An owned observer is also ready when cleanup cancels it.> Checking
C<< $left->is_ready >> in that case can discard a successful report.
With a fresh private observer, check the connection itself.

    await select_ready($report, owned => [$conn->end_future]);
    return unless $conn->is_connected;
    my @rows = $report->get;

=head3 timeout

Supply one private timer Future that succeeds on expiry, or C<undef>
to disable the deadline. The timer never appears in the result. Expiry
alone gives an empty list. A report returning zero rows still gives
a list containing the report. If both are ready, the report is included.

A failed timer fails the wait with its original failure details even
on a tie. Independent cancellation of the timer fails the wait. A
pending timer is cancelled during cleanup. Borrow a shared deadline as
an ordinary input instead.

Supply at least one input. A Future cannot be both borrowed and owned
or double as the timer. Invalid arguments, including numeric timeouts
and a second C<timeout> option, throw before observation or ownership
begins.

=head1 CLEANUP

The wait records the outcome and detaches its subscriptions before
attempting cancellation. Each throwing cancellation hook causes a
warning. Remaining cleanup and delivery continue even if a warning
handler dies. A broken operation may remain pending. The caller must
still arrange any required asynchronous cleanup.

Repeated waits share one dispatcher per pending source. It can retain
a callback wrapper until the source settles. A new viewer can inherit
the dispatcher's position relative to unrelated C<on_ready> callbacks.
The producer should handle late failures explicitly.

=head1 EVENT LOOPS

The examples using C<await> run inside an async sub with
L<Future::AsyncAwait>. A pending wait suspends the sub. The application
has to run the relevant event loop.

For a blocking C<get>, a loop-aware result can drive its own loop. The
wait is constructed by calling C<new> on the timeout object if it is a
Future subclass instance, otherwise on the first input of a subclass,
otherwise on C<Future>. A plain Future provides no loop. Driving a timer
on one loop cannot advance work on a separate idle loop.

=head1 AUTHOR

John Napiorkowski

=head1 COPYRIGHT AND LICENSE

Copyright 2026 John Napiorkowski.

This software is released under the Artistic License 2.0.

=cut
