use v5.36;

package Ekorn::Pipeline::Futures;

use experimental qw(try);

# Stages running a block for each value that returns
# something to await, keeping several in flight in one process, while
# the stage waits on them. For I/O, such as HTTP requests, through a
# library giving Futures or promises: Net::Async::HTTP, anything on
# IO::Async, or Mojo::UserAgent.
#
# - in_futures($n, $block): results in the order the values came;
# - in_futures_as_ready($n, $block): results as they're ready.
#
# The stage knows no event loop, and no one class. It takes whatever
# Future::AsyncAwait can await: a Future, such as IO::Async::Future, or
# a Mojo::Promise, through the methods await uses (AWAIT_IS_READY,
# AWAIT_ON_READY, AWAIT_GET, AWAIT_WAIT and AWAIT_CLONE), and waits by
# AWAIT_WAIT, which runs the loop it's tied to. The run itself stays
# synchronous.

use Carp                     qw(croak);
use Exporter                 qw(import);
use Future                   ();
use Scalar::Util             qw(blessed);
use Ekorn::Pipeline::Context qw(kept_origin);
use Ekorn::Pipeline::Errors  ();
use Ekorn::Pipeline::Gather  qw(gather);
use Ekorn::Pipeline::Stop    ();

our $VERSION = 'v0.1.1';

# Its whole purpose is its two stages, so both are exported by default,
# as Stop and Gather are (Ekorn-Pipeline's 2026-0064, D12).
our @EXPORT = qw(in_futures in_futures_as_ready);    ## no critic (Modules::ProhibitAutomaticExportation)

# Croak at the line that called Ekorn::Pipeline.
our @CARP_NOT = @Ekorn::Pipeline::Errors::INTERNAL;

my @AWAIT = map { "AWAIT_$_" } qw(IS_READY ON_READY GET WAIT CLONE DONE);

# Where a failure that's a string, without a line ending, says it was
# raised, when Future or Mojo::Promise croaks it from AWAIT_GET, as
# Mojo's "Connection refused" is: this file, which tells whoever reads
# it nothing, so it's taken off, leaving the failure as it was given.
# The file is matched by its name's end, as its path may be relative,
# absolute, under blib, or with Windows' backslashes.
my $FILE = qr( Ekorn [/\\] Pipeline [/\\] Futures\.pm )x;
my $HERE = qr( \ at\ [^\n]*? $FILE \ line\ \d+ \.? \n \z )x;


# Whether it's something to await, as Future::AsyncAwait would.
sub _awaitable ($thing) {
    return blessed $thing && !grep { !$thing->can($_) } @AWAIT;
}


# As in_futures, passing each value's results on as soon as they're
# ready, so one slow value holds up none of the rest.
sub in_futures_as_ready ($n, $block, %options) {
    return _in_futures($n, $block, 0, %options);
}


sub in_futures ($n, $block, %options) {
    return _in_futures($n, $block, 1, %options);
}


# Both: ordered, or as ready, which is the stage's to say, not an
# option; and they take none, so one given croaks, rather than being
# ignored (2026-0064's D17).
sub _in_futures ($n, $block, $ordered, %options) {
    croak 'Expected a number in flight of 1 or more'
        unless defined $n && $n =~ m( \A [1-9] \d* \z )x;
    croak 'Expected a code reference' unless ref $block eq 'CODE';
    my($option) = sort keys %options;
    croak "Expected no option $option" if defined $option;

    return gather {
        my @pending;    # jobs not yet passed on, in the order values came
        my @ready;      # ready jobs, in the order they became ready

        # Call the block in the stage, as a stage would, so it sees the
        # value's context, until its first await. What it returns is
        # awaited, or else is its results; what it throws, a failed
        # Future, so an error or a stop takes its turn among the results.
        my $start = sub ($value) {
            my $job = {origin => kept_origin};
            my $awaited;
            try {
                local $_ = $value;
                my @returned = $block->($value);
                $awaited
                    = @returned == 1 && _awaitable($returned[0])
                    ? $returned[0]
                    : Future->done(@returned);
            }
            catch ($e) {
                $awaited = Future->fail($e);
            }
            $job->{awaited} = $awaited;
            push @pending, $job;
            # AWAIT_ON_READY is for what's still pending, as await only
            # asks it of that: Future's never calls back for one already
            # ready, so one that is goes straight to @ready.
            if ($awaited->AWAIT_IS_READY) {
                push @ready, $job;
            }
            else {
                $awaited->AWAIT_ON_READY(sub (@) { push @ready, $job });
            }
            return;
        };

        my $is_ready = sub ($job) { $job->{awaited}->AWAIT_IS_READY };

        # The next ready job whose results may go on: ordered, the
        # oldest, once it's ready; otherwise, the first to be ready.
        my $next_ready
            = $ordered
            ? sub () { @pending && $is_ready->($pending[0]) ? $pending[0] : undef }
            : sub () { $ready[0] };

        # Wait on what's given, by its own loop. Mojo's loop, already
        # running, as in a callback of it, can't be run again from
        # inside: a Future tied to it croaks, and a Mojo::Promise returns
        # at once, warning, still waiting, so the run would spin. So a
        # Mojo::Promise's loop is asked first, and what's still waiting
        # after any other croaks, naming why. IO::Async's runs again.
        # Two messages (D2, as amended): one for a loop known to be
        # running, and one for what's still waiting after its wait, for
        # which the stage can't tell why.
        my $running = q(Can't wait for a result: its event loop is already running, )
            . 'and a pipeline runs synchronously inside it';
        my $waiting = q(Can't wait for a result: it was still waiting after its wait, )
            . 'as no event loop ran for it, or its loop was already running';
        my $wait_on = sub ($awaited) {
            croak $running if $awaited->can('ioloop') && $awaited->ioloop->is_running;
            try { $awaited->AWAIT_WAIT }
            catch ($e) {
                # Its own failure, taken in its turn, unless it's still waiting.
                croak $waiting unless $awaited->AWAIT_IS_READY;
            }
            croak $waiting unless $awaited->AWAIT_IS_READY;
            return;
        };

        # Wait for a job that may go on: the oldest, ordered; otherwise,
        # any, by a new one of the oldest's kind, made ready by the first
        # of them to be. It's called only with jobs pending.
        my $wait = sub () {
            return                                  if $next_ready->();
            return $wait_on->($pending[0]{awaited}) if $ordered;
            my $any = $pending[0]{awaited}->AWAIT_CLONE;
            for my $job (grep { !$is_ready->($_) } @pending) {
                $job->{awaited}
                    ->AWAIT_ON_READY(sub (@) { $any->AWAIT_DONE unless $any->AWAIT_IS_READY });
            }
            return $wait_on->($any);
        };

        # Futures are cancelled; a Mojo::Promise can't be, and is left
        # to settle, unheeded, as its loop next runs.
        my $cancel = sub () {
            for my $job (grep { !$is_ready->($_) } @pending) {
                $job->{awaited}->cancel if $job->{awaited}->can('cancel');
            }
            @pending = @ready = ();
            return;
        };

        # Take the ready jobs that may go on, adding their results to
        # @$results, which a flush's takes share; a stop carries all of
        # them (2026-0064's D15), and one that isn't an array carries
        # none, as in Ekorn (D16). A failure stops the taking; it's
        # thrown once nothing this take took is left to pass on. In a
        # flush, what earlier takes took is lost with it, as a flush
        # can't pass values on and then die (Ekorn-Pipeline's 2026-0061).
        my $take = sub ($results) {
            my $before = @$results;
            while (my $job = $next_ready->()) {
                my($failed, $e, @got);
                try { @got = $job->{awaited}->AWAIT_GET }
                catch ($caught) { ($failed, $e) = (1, $caught) }
                return if $failed && @$results > $before;
                @pending = grep { $_ != $job } @pending;
                @ready   = grep { $_ != $job } @ready;
                if ($failed) {
                    $cancel->();
                    if ($e isa 'Ekorn::Pipeline::Stop') {
                        my $carried = eval { [@$e[1 .. $#$e]] } // [];
                        Ekorn::Pipeline::Stop->throw(
                            @$results,
                            $job->{origin}->gives(@$carried),
                        );
                    }
                    die ref $e ? $e : $e =~ s( $HERE )(\n)xr;    ## no critic (ErrorHandling::RequireCarping): the block's error as it was
                }
                push @$results, $job->{origin}->gives(@got);
            }
            return;
        };

        my $step = sub ($value) {
            $start->($value);
            # Wait while as many are in flight as may be, and none may go on.
            $wait->() while @pending >= $n && !$next_ready->();
            $take->(\my @results);
            return @results;
        };

        my $flush = sub () {
            my @results;
            while (@pending) {
                $wait->();
                $take->(\@results);
            }
            return @results;
        };

        my $end = sub ($how) { $cancel->() };

        return {step => $step, flush => $flush, end => $end, holds => 1};
    };
}

1;

__END__

=encoding utf8

=head1 NAME

Ekorn::Pipeline::Futures - stages that wait on Futures and promises, for concurrent I/O

=head1 SYNOPSIS

    use v5.36;
    use Mojo::Base -strict, -async_await;
    use Mojo::UserAgent;
    use Ekorn::Pipeline;
    use Ekorn::Pipeline::Futures qw(in_futures);

    my $ua = Mojo::UserAgent->new;

    # Twenty pages at a time, given in the order the URLs came.
    my @pages = Ekorn::Pipeline->new(
        in_futures(20, async sub ($url) {
            my $tx = await $ua->get_p($url);
            return {url => $url, status => $tx->result->code};
        }),
    )->(@urls);

=head1 DESCRIPTION

Stages for L<Ekorn::Pipeline> that call a block for each value, in the
stage, and keep several of what it gives in flight at once, while the
stage waits on them: many requests at a time, in one process, for
pages, REST calls and asynchronous database drivers. The run itself
stays synchronous; the stage runs the loop only while it waits.

A block gives whatever L<Future::AsyncAwait>'s C<await> takes: a
L<Future>, such as an L<IO::Async::Future> or a L<Future::Mojo>, or a
L<Mojo::Promise>, as L<Mojo::UserAgent>'s C<get_p> and Mojo's own
C<async> subs give it, with nothing between. The stage waits through
the methods C<await> itself uses, so it names no event loop and no one
class. Anything else the block returns is its results, at once.

Both stages hold values back, so each result says where it came from:
a stage after them sees, in L<Ekorn::Pipeline::Context/result_original>,
the original of the value that result was made from.

=head1 FUNCTIONS

Both are exported by default. To name what you import, as the how-to
does:

    use Ekorn::Pipeline::Futures qw(in_futures);

To keep them out of your namespace:

    use Ekorn::Pipeline::Futures ();

=head2 in_futures

    in_futures($n, $block)

Calls C<$block> for each value, with the value as its argument and in
C<$_>, and passes on what it gives, once it's ready, in the order the
values came. What it gives is awaited if it's one thing C<await>
takes; anything else, several things included, is its results, at
once. It takes no options: one given croaks. At most C<$n> are pending, not yet passed on, at once:
those in flight, and those that are ready but wait for an earlier one.
So one slow value, ordered, leaves the rest idle once C<$n> are
pending; L</in_futures_as_ready> goes round it.

=head2 in_futures_as_ready

    in_futures_as_ready($n, $block)

The same, passing each value's results on as soon as they're ready, in
the order they're ready.

=head1 RULES FOR A BLOCK

=over

=item * B<Read C<$_> and the run's context before the first C<await>.>
The block is called in the stage, as a map would be, so it sees its
value in C<$_>, and that value's C<result_original>, C<result_number>
and the run's context. Once it has waited, it resumes inside whatever
the stage is doing then, and those say where the run has got to. Take
the value from the block's argument, as C<async sub ($value)> does.

=item * B<No C<local> over an C<await>.> A C<local> of C<$_>, as in
C<local $_ = $_>, or of any other package variable or an element of
one, mustn't still be in force at an C<await> that has to wait.
L<Future::AsyncAwait>, as of version 0.71, panics and aborts the whole
program, which C<try> can't catch; if what's awaited is ready already,
nothing goes wrong, so a quick test can pass. Copy the value to a C<my>
instead.

=item * B<Not inside a running loop.> These stages are for programs
that run no loop of their own: scripts, batch jobs, scrapers and
command-line tools. Don't run them inside a callback of a loop that's
already running, such as a Mojolicious app's request handler. Where
the stage can tell, it croaks; on IO::Async a nested run may seem to
work, but runs the program's other callbacks in the middle of the
pipeline.

=item * B<A limit to each host is the client's.> C<$n> is the limit
overall. L<Mojo::UserAgent> opens a connection for each request it's
waiting on, and needs nothing. L<Net::Async::HTTP> opens one connection
to a host by default, and pipelines every request on it, so a server
answering a connection's requests one at a time answers them one at a
time, however many are in flight: give it
C<< max_connections_per_host => 0 >>. Even so, its version 0.50 leaves a
request waiting a round for a busy connection, as
L<Ekorn::Pipeline::Futures::Manual::HowTo/"A note on Net::Async::HTTP">
explains.

=back

=head1 FAILURES AND STOPS

A failed Future, or a rejected promise, is thrown in its turn, after
the results before it, with its failure as it was; so is an error the
block throws before it gives anything. Once the input has run out,
though, what's left is given by the stage's flush, which can't give
results and then die: a failure met there loses the results taken
with it, as any flush's are.

A L<Ekorn::Pipeline::Stop> in the block, before or after an C<await>,
stops the run in its turn, with its values, and with every result
before it, the flush's included. It's thrown again as an
Ekorn::Pipeline::Stop, whatever its class; one that isn't an array
carries nothing.

A stop after the stage, or a run ended from outside, such as by
L<Ekorn::Pipeline::Iterator/finish>, cancels what's in flight where it
can be: a Future is cancelled; a L<Mojo::Promise> can't be, and
settles, unheeded, when its loop next runs. Once the input has run
out, though, the stage's flush waits for everything it holds before
it passes any on, so a stop after the stage then cancels nothing.

=head1 DIAGNOSTICS

=over

=item Expected a number in flight of 1 or more

C<$n> wasn't a whole number of 1 or more.

=item Expected a code reference

The block wasn't code.

=item Expected no option %s

The stages take no options: for results as they're ready, use
L</in_futures_as_ready>.

=item Can't wait for a result: its event loop is already running, and a pipeline runs synchronously inside it

The stage was run inside a callback of the loop it would have to run
to wait, as in a Mojolicious app's request handler.

=item Can't wait for a result: it was still waiting after its wait, as no event loop ran for it, or its loop was already running

What the block gave was still waiting after the stage waited on it:
it's tied to no loop that can run, such as a plain L<Future> no one
will make ready, or its loop was running and couldn't say so.

=back

=head1 SEE ALSO

L<Ekorn::Pipeline::Futures::Manual::HowTo>, the user guide, in recipes;
L<Ekorn::Pipeline::Futures::Manual::Reference>, what the stages
promise, at length; L<Ekorn::Pipeline>, L<Future>,
L<Future::AsyncAwait>, L<IO::Async>, L<Net::Async::HTTP>,
L<Mojo::UserAgent>, L<Mojo::Promise>

=head1 AUTHOR

Iain Campbell E<lt>cpanic@cpan.orgE<gt>

=head1 LICENSE

Copyright (c) 2026 by Iain Campbell.

This is free software; you can redistribute it and/or modify it under the
same terms as the Perl 5 programming language system itself.

=cut
