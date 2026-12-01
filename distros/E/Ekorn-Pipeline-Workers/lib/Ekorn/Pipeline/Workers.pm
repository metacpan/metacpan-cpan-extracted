use v5.36;

package Ekorn::Pipeline::Workers;

# Stages running a function for each value in a pool of
# workers, each a new perl, started fresh, not a clone of this one, and
# talked to on a socket of its own, so they run alike on Unix and on
# Windows. As a worker is a new perl, the block is named, as
# 'Module::function', which the worker loads, never a closure; so are
# init and done.
#
# - in_workers($n, $block): results in the order the values came;
# - in_workers_as_ready($n, $block): results as they finish;
# - once_per($key, $n, $block, join => ...): the block run once per key,
#   in the workers, each value joined with its key's results.
#
# All three are made on Ekorn::Pipeline::Workers::Pool, below, which
# knows nothing of order or keys: it takes values tagged by its caller,
# and gives back what each finished with, tagged.

use B         ();
use Carp      qw(croak);
use Exporter  qw(import);
use Sub::Util ();
use Ekorn::Pipeline;
use Ekorn::Pipeline::Context       qw(kept_origin);
use Ekorn::Pipeline::Errors        ();
use Ekorn::Pipeline::Gather        qw(gather);
use Ekorn::Pipeline::Stop          ();
use Ekorn::Pipeline::Workers::Pool ();
use Ekorn::Pipeline::Workers::Wire qw(resolve);

our $VERSION = 'v0.1.2';

# Its whole purpose is its three stages, so all three are exported by
# default, as Futures' are (Ekorn-Pipeline's 2026-0064, D12).
our @EXPORT = qw(in_workers in_workers_as_ready once_per);    ## no critic (Modules::ProhibitAutomaticExportation)

# Croak at the line that called Ekorn::Pipeline.
our @CARP_NOT
    = (@Ekorn::Pipeline::Errors::INTERNAL, 'Ekorn::Pipeline::Workers::Pool');

# For tests: the pids of every worker started, and of every worker
# reaped, with waitpid's answer, which the pool keeps: kill 0 can't say
# on Windows, where a pid is soon another process's. A worker the pool
# killed, of which Windows leaves waitpid nothing (-1), as Perl's kill
# there has already collected it, is put down by its pid: it's gone.
our @FORKED;
our %REAPED;


# Check the stage's arguments, and give back the block and the options
# with the block, init and done as names, which is how the pool sends
# them to its workers.
# The number of workers, checked first, as the window's default is made
# from it.
sub _check_n ($n) {
    croak 'Expected a number of workers of 1 or more'
        unless defined $n && $n =~ m( \A [1-9] \d* \z )x;
    return;
}


# The options each stage takes, so that one misspelt croaks, rather
# than giving the default (2026-0065's D19).
my %OPTIONS          = map { $_ => 1 } qw(init init_args done window);
my %ONCE_PER_OPTIONS = (%OPTIONS, map { $_ => 1 } qw(join hold ordered));


sub _check_options ($known, %options) {
    my($unknown) = sort grep { !$known->{$_} } keys %options;
    croak "Expected no option $unknown" if defined $unknown;
    for my $count (qw(window hold)) {
        croak "Expected $count to be a whole number"
            if defined $options{$count} && $options{$count} !~ m( \A \d+ \z )x;
    }
    return;
}


sub _check_pool_args ($n, $block, $window, %options) {
    $block = _check_name('the function' => $block);
    croak 'Expected a window at least the number of workers' if $window < $n;
    for my $part (qw(init done)) {
        $options{$part} = _check_name($part => $options{$part})
            if defined $options{$part};
    }
    croak 'Expected init_args to be an array reference'
        if defined $options{init_args} && ref $options{init_args} ne 'ARRAY';
    # Without an init, they'd be given to nothing (2026-0065's D23).
    croak 'Expected init with init_args'
        if defined $options{init_args} && !defined $options{init};
    return ($block, %options);
}


# A block, init or done names a function a new perl can load: as a
# string, 'Module::function', or a code reference to a named sub in a
# module, \&Module::function, which gives its name (D7, as amended). An
# anonymous sub has no name a worker could load, and may close over
# what's only in this perl; a sub of the program's script, in main, is in
# no module a worker loads. It's loaded here too, so a name that's wrong
# croaks as the stage is made; and a worker loads a function's module by
# the function's package, so a sub whose package wasn't loaded from a
# file of its name, defined in the program's script, or in a second
# package of a module's file, croaks here too, rather than in every
# worker (2026-0065's D21).
sub _check_name ($part, $given) {
    my $name = $given;
    if (ref $given eq 'CODE') {
        $name = Sub::Util::subname($given);
        croak "Expected $part to be a named sub in a module, not an anonymous one: "
            . 'a worker is a new perl, which it can\'t reach'
            if $name =~ m( :: __ANON__ \z )x;
        croak "Expected $part to be a sub in a module, not the program's $name: "
            . 'a worker is a new perl, which loads modules, not the program'
            if $name =~ m( \A main :: )x;
    }
    croak "Expected $part to be given by name, as 'Module::function', "
        . 'or as a code reference to one: a worker is a new perl, which a closure in this one can\'t reach'
        if ref $name || !defined $name || $name !~ m( \A \w+ (?: :: \w+ )+ \z )x;
    my($module) = $name =~ m( \A (.+) :: \w+ \z )x;
    my $code = eval { resolve($name) };
    chomp(my $why = $@);
    croak "Expected ${part}'s module, $module, to load: $why"
        unless defined $code || $why eq '';
    croak "Expected $part to exist, but there's no $name" unless $code;
    (my $file = "$module.pm") =~ s( :: )(/)gx;
    unless ($INC{$file}) {
        croak "Expected $part to be a sub in a module, not the program's $name: "
            . 'a worker is a new perl, which loads modules, not the program'
            if $module eq 'main' || B::svref_2object($code)->FILE eq $0;
        croak "Expected $part to be in a module of its own name, $module, "
            . 'which a worker can load';
    }
    return $name;
}


# As in_workers, but passing each value's results on as soon as they're
# back, in the order they finish, so one slow value holds up none of the
# rest.
sub in_workers_as_ready ($n, $block, %options) {
    return _in_workers($n, $block, 0, %options);
}


sub in_workers ($n, $block, %options) {
    return _in_workers($n, $block, 1, %options);
}


# Both: ordered, or as ready, which is the stage's to say, not an
# option (2026-0065's D20).
sub _in_workers ($n, $block, $ordered, %options) {
    _check_n($n);
    _check_options(\%OPTIONS, %options);
    my $window = $options{window} // 2 * $n;
    ($block, %options) = _check_pool_args($n, $block, $window, %options);
    return gather {
        my $pool = Ekorn::Pipeline::Workers::Pool->new(
            $n, $block, %options,
            stage => $ordered ? 'in_workers' : 'in_workers_as_ready',
        );
        my @pending;     # in order: {seq, state => sent|done, kind, payload}
        my @finished;    # done, in the order they finished
        my %by_seq;
        my $next_seq = 0;

        my $collect = sub ($timeout) {
            for my $reply ($pool->poll($timeout)) {
                my($seq, $kind, $payload) = @$reply;
                my $job = $by_seq{$seq};
                @$job{qw(state kind payload)} = ('done', $kind, $payload);
                push @finished, $job;
            }
        };

        # The next finished job whose results may go on: ordered, the
        # oldest, once it's done; unordered, the first to have finished.
        my $next_done
            = $ordered
            ? sub () { @pending && $pending[0]{state} eq 'done' ? $pending[0] : undef }
            : sub () { $finished[0] };

        # Take the finished jobs that may go on, adding their results to
        # @$results, which a flush's takes share; a stop carries all of
        # them (2026-0065's D17). An error stops the taking; it's thrown
        # once nothing this take took is left to pass on. In a flush,
        # what earlier takes took is lost with it, as a flush can't pass
        # values on and then die (Ekorn-Pipeline's 2026-0061).
        my $take = sub ($results) {
            my $before = @$results;
            while (my $job = $next_done->()) {
                return if $job->{kind} eq 'err' && @$results > $before;
                @pending  = grep { $_ != $job } @pending;
                @finished = grep { $_ != $job } @finished;
                delete $by_seq{$job->{seq}};
                die $job->{payload} if $job->{kind} eq 'err';    ## no critic (ErrorHandling::RequireCarping): the worker's error as it was
                if ($job->{kind} eq 'stop') {
                    @pending = @finished = ();
                    Ekorn::Pipeline::Stop->throw(
                        @$results,
                        $job->{origin}->gives(@{ $job->{payload} }),
                    );
                }
                push @$results, $job->{origin}->gives(@{ $job->{payload} });
            }
            return;
        };

        my $step = sub ($value) {
            my $job = {seq => $next_seq++, state => 'sent', origin => kept_origin};
            push @pending, $job;
            $by_seq{$job->{seq}} = $job;
            $pool->submit($job->{seq}, $value, _where());
            $collect->(0);
            # Wait while the window's full and nothing may go on yet.
            $collect->(undef) while @pending >= $window && !$next_done->();
            $take->(\my @results);
            return @results;
        };

        my $flush = sub () {
            my @results;
            while (@pending) {
                $collect->(undef) unless $next_done->();
                $take->(\@results);
            }
            return @results;
        };

        my $end = sub ($how) {
            $pool->shut_down($how);
            @pending = @finished = ();
            %by_seq  = ();
        };

        return {step => $step, flush => $flush, end => $end, holds => 1};
    };
}


# The block, given each distinct key once, in the workers; each value
# passed on as join gives it, from the value and its key's results. A
# key asked for while it's still being looked up waits for that lookup,
# rather than starting another. Keys are kept, with their results, for
# the run.
sub once_per ($key_of, $n, $block, %options) {
    _check_n($n);
    _check_options(\%ONCE_PER_OPTIONS, %options);
    my $window  = $options{window}  // 2 * $n;                            # keys in flight at most
    my $hold    = $options{hold}    // 1000;                              # values waiting, before we wait
    my $ordered = $options{ordered} // 1;
    my $join    = $options{join}    // sub ($value, @found) { @found };
    croak 'Expected a code reference for the key' unless ref $key_of eq 'CODE';
    croak 'Expected a code reference to join'     unless ref $join eq 'CODE';
    delete @options{qw(hold ordered join)};
    ($block, %options) = _check_pool_args($n, $block, $window, %options);
    return gather {
        my $pool = Ekorn::Pipeline::Workers::Pool->new(
            $n, $block, %options,
            stage => 'once_per',
            what  => 'key',
        );
        my %found;      # key => [kind, payload], once its lookup's back
        my %asked;      # key => 1, while its lookup's in flight
        my @waiting;    # in order: [value, key]

        my $collect = sub ($timeout) {
            for my $reply ($pool->poll($timeout)) {
                my($key, $kind, $payload) = @$reply;
                $found{$key} = [$kind, $payload];
                delete $asked{$key};
            }
        };

        # The waiting values whose keys are back, joined, added to
        # @$results, as in_workers' take adds them: ordered, from the
        # oldest, stopping at the first still waiting; unordered, all of
        # them. A key's error is thrown once nothing this take joined is
        # left to pass on; its stop, with all of @$results, its values
        # as they were, not joined.
        my $take = sub ($results) {
            my $before = @$results;
            my @still;
            while (my $wait = shift @waiting) {
                my($value, $key, $origin) = @$wait;
                my $found = $found{$key};
                unless ($found) {
                    if ($ordered) { unshift @waiting, $wait; last }
                    push @still, $wait;
                    next;
                }
                my($kind, $payload) = @$found;
                if ($kind eq 'err') {
                    if (@$results > $before) { unshift @waiting, $wait; last }
                    die $payload;    ## no critic (ErrorHandling::RequireCarping): the worker's error as it was
                }
                if ($kind eq 'stop') {
                    @waiting = @still = ();
                    Ekorn::Pipeline::Stop->throw(@$results, $origin->gives(@$payload));
                }
                local $_ = $value;
                push @$results, $origin->gives($join->($value, @$payload));
            }
            unshift @waiting, @still;
            return;
        };

        my $step = sub ($value) {
            my $key = do { local $_ = $value; $key_of->($value) };
            croak 'Expected a key for each value, not undef' unless defined $key;
            push @waiting, [$value, $key, kept_origin];
            unless ($found{$key} || $asked{$key}) {
                $asked{$key} = 1;
                $pool->submit($key, $key, _where());
            }
            $collect->(0);
            # Wait while the window's full of keys in flight, or too many
            # values wait behind one whose key isn't back.
            $collect->(undef)
                while %asked
                && (keys %asked >= $window
                    || (@waiting >= $hold && !$found{$waiting[0][1]}));
            $take->(\my @results);
            return @results;
        };

        # Take as the keys come back, so the flush gives its values in
        # the order they could go on. An error after values taken here
        # is thrown at the next take, and they're lost with the run: a
        # flush can't pass values on and then die. A stop carries them.
        my $flush = sub () {
            my @results;
            while (@waiting) {
                $take->(\@results);
                $collect->(undef) if @waiting;
            }
            return @results;
        };

        my $end = sub ($how) {
            $pool->shut_down($how);
            %found   = %asked = ();
            @waiting = ();
        };

        return {step => $step, flush => $flush, end => $end, holds => 1};
    };
}


# Where the value being given to the stage stands in its run, as the
# block would see it, run in the stage: the run's context, whether a
# flush's values are going through, and the result's number and
# original. Asking for the original calls the source's original part,
# which a run otherwise calls only when a stage asks.
sub _where () {
    return {
        context  => Ekorn::Pipeline::run_context(),
        ending   => Ekorn::Pipeline::ending(),
        number   => Ekorn::Pipeline::Context::result_number(),
        original => Ekorn::Pipeline::Context::result_original(),
    };
}

1;

__END__

=encoding utf8

=for stopwords loopback ms macOS

=head1 NAME

Ekorn::Pipeline::Workers - stages that run each value in a worker process

=head1 SYNOPSIS

    # In My/Geo.pm, which each worker loads:
    package My::Geo;
    use v5.36;
    use DBI;

    sub connect_db ($dsn)         { return DBI->connect($dsn, '', '', {RaiseError => 1}) }
    sub lookup  ($postcode, $dbh) { return $dbh->selectrow_hashref(
        'SELECT lat, lon FROM postcodes WHERE postcode = ?', undef, $postcode) }
    sub disconnect ($dbh)         { $dbh->disconnect }

    # In the program:
    use Ekorn::Pipeline;
    use Ekorn::Pipeline::Workers qw(in_workers once_per);

    # Each distinct postcode looked up once, in 4 workers, each row
    # joined with its postcode's result, in the order the rows came.
    my @rows = Ekorn::Pipeline->new(
        once_per(sub { $_->{postcode} }, 4, 'My::Geo::lookup',
            init      => 'My::Geo::connect_db',
            init_args => [$dsn],
            done      => 'My::Geo::disconnect',
            join      => sub ($row, $geo) { +{%$row, %$geo} }),
    )->iterator($source)->all;

=head1 DESCRIPTION

Stages for L<Ekorn::Pipeline> that run a function for each value in a
pool of worker processes, for blocking libraries, such as the DBI, and
work for the CPU, beside the call, with nothing of the function that
takes the stages changed.

Each worker is a new perl, started fresh, never a clone of the
program, on Unix and on Windows alike, and talks to the program on a
loopback socket of its own. So a worker inherits nothing the program
holds, a database handle included, and nothing it does is undone as it
leaves. For the same reason the function a worker runs is one a new
perl can load: its name, as C<'Module::function'>, or a code reference
to a named sub in a module, as C<\&Module::function>, which gives its
name; never an anonymous sub, which a new perl can't reach, nor a sub
of the program's own script, in any package, which a worker doesn't
load. A worker loads a function's module by its package, as
F<My/Module.pm> for C<My::Module::function>, so the package must be
the module's own, not a second package in another's file. Each is
checked as the stage is made. So are L</init> and L</done>. Each worker loads the module afresh, so it sees
it as it is when loaded: what the program changed in it at run time,
such as a package variable, isn't in the worker. A worker is given the
program's C<@INC>, without its hooks, the code references in it, and
its environment, as it is when the workers start.

Values and results cross by L<Storable>: plain data, and objects whose
class the worker can load or make. What can't be frozen, such as code,
croaks, naming the value.

The stages hold values back, so each result says where it came from: a
stage after them sees, in L<Ekorn::Pipeline::Context/result_original>,
the original of the value that result was made from.

=head1 FUNCTIONS

All three are exported by default. To name what you import, as the
how-to does:

    use Ekorn::Pipeline::Workers qw(in_workers);

To keep them out of your namespace:

    use Ekorn::Pipeline::Workers ();

=head2 in_workers

    in_workers($n, 'Module::function', %options)
    in_workers($n, \&Module::function, %options)

Runs the function for each value, in one of C<$n> workers, given the
value, in C<$_> and as its argument, and what L</init> returned after
it, and passes its results on in the order the values came. At most
C<window> values, by default C<2 * $n>, are sent and not yet passed
on. A function may give no results, or several, as a stage may.

In the worker, the function sees where its value stands in the run, as
a stage would: L<Ekorn::Pipeline/run_context>,
L<Ekorn::Pipeline/ending>, and L<Ekorn::Pipeline::Context>'s
C<result_number> and C<result_original>. A context or an original
that can't be frozen is left behind, and it sees undef for both.

=head2 in_workers_as_ready

    in_workers_as_ready($n, 'Module::function', %options)
    in_workers_as_ready($n, \&Module::function, %options)

The same, passing each value's results on as they're back, so one slow
value holds up none of the rest.

=head2 once_per

    once_per($key, $n, 'Module::function', %options)
    once_per($key, $n, \&Module::function, %options)

Runs the function once for each distinct key, which C<$key>, a code
reference called in the program with the value, gives; and passes each
value on as C<join> makes it, from the value and its key's results, in
the program. Without a C<join>, each value becomes its key's results. A
key asked for while it's being looked up waits for that lookup. Keys
are compared as strings, and kept, with their results, for the run.
Only the key crosses to a worker, so a value never does; the function
is given it as its value, and sees where the first value to ask for
it stands. Its options are C<in_workers>' and:

=over

=item join

A code reference, called in the program, given the value, in C<$_>
and as its first argument, and its key's results after it.

=item hold

How many values may wait behind keys not yet back before the stage
waits, by default 1000.

=item ordered

    ordered => 0

Each value passed on as soon as its key's results are back, rather
than in the order the values came, which is the default.

=back

=head1 OPTIONS

=over

=item init

    init => 'Module::function'
    init => \&Module::function

Run once in each worker as it starts, before the first value is sent,
given L</init_args>. What it returns follows the value in each call of
the function, and is given to L</done>. A failed C<init> is the run's
error.

=item init_args

    init_args => [@args]

An array reference of what C<init> is given. It crosses by Storable:
a DSN, say, never a handle. Without an C<init>, it croaks.

=item done

    done => 'Module::function'
    done => \&Module::function

Run in each worker as it leaves, once the run is done, given what
C<init> returned. A worker still working after a stop or an error is
ended without it.

=item window

How many values may be sent and not yet passed on, by default
C<2 * $n>, and at least C<$n>; for C<once_per>, how many keys may be
looked up at once.

=back

An option not listed for the stage croaks, as it's made.

=head1 WHEN WORKERS START AND END

The workers start as a run's first value reaches the stage, so a run
with no values starts none, and they end with the run: there's a pool
for each run. Starting a perl isn't free: with the stage's modules
alone, about 13 ms a worker on macOS, and more on Windows, where 4
workers took a quarter to half a second. So these stages pay for work
of milliseconds a value over many values, not for short runs.

What the program made is in no worker: a class made at run time, say,
must be made in the worker, by C<init>, or as an object thaws.

=head1 FAILURES AND STOPS

An error in the function is thrown in its turn, after the results
before it, as it was: an object too, such as an exception class's, if
Storable can freeze it, or its message if not, as when it holds a
handle. Its class must be one the program loads, for its methods. A
L<Ekorn::Pipeline::Stop> stops the run in its turn, with its values,
and with every result before it, the flush's included; it's thrown
again in the program as an Ekorn::Pipeline::Stop, whatever its class,
and its values aren't given to C<join>. A worker that exits without
replying is an error naming the value it had. A stop after the stage
ends the workers: an idle one runs L</done> and leaves, one still
working is killed. Once the values have run out, though, the stage's
flush finishes every value it holds before it passes any on, so a stop
after the stage then ends no work early.

An error met in the stage's flush, at the end of a run, loses the
results the flush took before it, as a flush can't pass values on and
then die.

=head1 DIAGNOSTICS

=over

=item Expected a number of workers of 1 or more

=item Expected no option %s

The stage doesn't take that option: a misspelling, say, or C<ordered>,
which only C<once_per> takes.

=item Expected window to be a whole number

=item Expected hold to be a whole number

=item Expected a window at least the number of workers

=item Expected %s to be a named sub in a module, not an anonymous one: a worker is a new perl, which it can't reach

The function, C<init> or C<done>, as the message names it, was a code
reference to an anonymous sub.

=item Expected %s to be a sub in a module, not the program's %s: a worker is a new perl, which loads modules, not the program

It was a sub of the program's script, given by name or by code
reference, in C<main> or in a package of the script's own.

=item Expected %s to be in a module of its own name, %s, which a worker can load

It was a sub in a second package of a module's file, such as
C<My::Two::Inner> in F<My/Two.pm>: a worker would look for
F<My/Two/Inner.pm>.

=item Expected %s to be given by name, as 'Module::function', or as a code reference to one: a worker is a new perl, which a closure in this one can't reach

It was neither a name nor a code reference.

=item Expected %s to exist, but there's no %s

Its module loaded, or was already, without the function.

=item Expected %s's module, %s, to load: %s

The module wouldn't load, for the reason Perl gave: not found in
C<@INC>, say, or not compiling. The program loads it too, as the stage
is made, to check the name.

=item Expected init_args to be an array reference

=item Expected init with init_args

C<init_args> was given without an C<init> to give them to.

=item Expected a code reference for the key

=item Expected a code reference to join

=item Expected a key for each value, not undef

=back

The messages below come from a run. Each starts with the name of the
stage that gave it, C<in_workers>, C<in_workers_as_ready> or
C<once_per>; and where one names a value, C<once_per>'s names a key,
as a key is what it sends.

=over

=item %s can't send %s #%s to a worker: %s

The value couldn't be frozen. Values are counted from 1, in the order
they reached the stage; for C<once_per>, the keys it sent are.

=item %s can't send back the results of %s #%s: %s

The function's results couldn't be frozen.

=item %s lost worker %s, which exited, status %s, with %s #%s

=item %s couldn't set up a worker: %s

C<init> failed, or the function, C<init> or C<done> couldn't be found
in the worker.

=item %s waited 30s for its workers to start

=item %s can't listen for its workers: %s

=item %s couldn't start a worker: %s

=item %s can't send its init_args to a worker: %s

=item %s lost worker %s: %s

=back

=head1 SEE ALSO

L<Ekorn::Pipeline::Workers::Manual::HowTo>, the user guide, in recipes;
L<Ekorn::Pipeline::Workers::Manual::Reference>, what the stages
promise, at length; L<Ekorn::Pipeline>, L<Storable>

=head1 AUTHOR

Iain Campbell E<lt>cpanic@cpan.orgE<gt>

=head1 LICENSE

Copyright (c) 2026 by Iain Campbell.

This is free software; you can redistribute it and/or modify it under the
same terms as the Perl 5 programming language system itself.

=cut
