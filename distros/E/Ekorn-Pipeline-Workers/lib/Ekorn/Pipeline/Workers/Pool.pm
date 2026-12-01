use v5.36;

package Ekorn::Pipeline::Workers::Pool;

# The pool Ekorn::Pipeline::Workers' stages are made on: it takes values
# tagged by its caller, and gives back what each finished with, tagged,
# knowing nothing of order or keys. For its own stages, not callers.

use Carp                           qw(croak);
use IO::Select                     ();
use IO::Socket::INET               ();
use POSIX                          ();
use Storable                       qw(nfreeze thaw);
use Time::HiRes                    qw(time);
use Ekorn::Pipeline::Errors        ();
use Ekorn::Pipeline::Workers::Wire qw(
    write_frame read_frame unplaced
    token_variable);

our $VERSION = 'v0.1.2';

# Croak at the line that called Ekorn::Pipeline.
our @CARP_NOT
    = (@Ekorn::Pipeline::Errors::INTERNAL, 'Ekorn::Pipeline::Workers');

# Reaping, for the tests' %Ekorn::Pipeline::Workers::REAPED, as kill 0
# can't say on Windows, where a pid is soon another process's.
# A worker killed, whose end Windows leaves waitpid nothing of (-1),
# as Perl's kill there has already collected it, is put down as
# reaped, by its pid: it's gone.
our %KILLED;    # pids this pool killed, for _reap


sub _reap ($pid) {
    my $got = waitpid $pid, 0;
    $got = $pid if $got == -1 && delete $KILLED{$pid};
    $Ekorn::Pipeline::Workers::REAPED{$pid} = $got;
    return;
}


sub _kill (@pids) {
    $KILLED{$_} = 1 for @pids;
    kill 'KILL', @pids;
    return;
}


# A pool of $n workers, each a new perl, started together as the
# first value is sent (D1), each running the named block on one value
# at a time, and talking to the parent on a socket of its own, on the
# loopback, which select can wait on, on Windows too.
sub new ($class, $n, $block, %options) {
    # The stage's name, and what it sends, for its messages (2026-0065's
    # D22): once_per sends keys.
    my $stage = $options{stage} // 'in_workers';
    my $what  = $options{what}  // 'value';
    return bless {
        n     => $n,
        stage => $stage,
        what  => $what,
        setup => {
            stage     => $stage,
            what      => $what,
            block     => $block,
            init      => $options{init},
            init_args => $options{init_args} // [],
            done      => $options{done},
        },
        owner   => undef,
        workers => [],                # {pid, socket, busy => job or undef}
        queue   => [],                # jobs not yet sent: {tag, seq, value, where}
        select  => IO::Select->new,
        # Each value's number, for messages, counted from 1, as Ekorn
        # counts results and stages (D15).
        seq => 1,
    }, $class;
}


# Queue $value, tagged, with where it stands in its run, and send it
# if a worker's free.
sub submit ($self, $tag, $value, $where) {
    $self->_start unless $self->{owner};
    push @{ $self->{queue} },
        {tag => $tag, seq => $self->{seq}++, value => $value, where => $where};
    $self->_dispatch;
    return;
}


# How many values are queued or with a worker.
sub in_flight ($self) {
    return @{ $self->{queue} } + grep { defined $_->{busy} } @{ $self->{workers} };
}


# The replies that are ready within $timeout seconds (undef: wait for
# one, if any's in flight), each [tag, kind, payload]; and the
# workers freed are sent more. A worker gone without replying is that
# value's error, as its socket says which it had.
sub poll ($self, $timeout) {
    return () unless $self->in_flight;
    my @replies;
    for my $socket ($self->{select}->can_read($timeout)) {
        my($worker) = grep { $_->{socket} == $socket } @{ $self->{workers} };
        my $job     = $worker->{busy};
        my $frame   = read_frame($socket);
        if (defined $frame) {
            my(undef, $kind, $payload) = @{ thaw($frame) };
            push @replies, [$job->{tag}, $kind, $payload];
        }
        else {
            _reap($worker->{pid});
            push @replies,
                [
                    $job->{tag},
                    err => "$self->{stage} lost worker $worker->{pid}, which exited, "
                    . "status $?, with $self->{what} #$job->{seq}\n",
                ];
            $self->{workers} = [grep { $_ != $worker } @{ $self->{workers} }];
        }
        $worker->{busy} = undef;
        $self->{select}->remove($socket);
    }
    $self->_dispatch;
    return @replies;
}


# However the run ended: close each worker's socket, so an idle one
# runs done and exits; kill one still working, unless the run was
# done. Only the process that started them ends them.
sub shut_down ($self, $how) {
    return unless $self->{owner} && $self->{owner} == $$;
    my @workers = @{ $self->{workers} };
    for my $worker (@workers) {
        _kill($worker->{pid})
            if defined $worker->{busy} || ($how ne 'done' && @{ $self->{queue} });
        close $worker->{socket};
    }
    _reap($_->{pid}) for @workers;
    @$self{qw(workers queue owner)} = ([], [], undef);
    $self->{select} = IO::Select->new;
    return;
}


# Send queued values to idle workers.
sub _dispatch ($self) {
    my $queue = $self->{queue};
    while (@$queue) {
        my($worker) = grep { !defined $_->{busy} } @{ $self->{workers} };
        last unless $worker;
        my $job = shift @$queue;
        # Where the value stands in the run goes with it. A context or
        # an original that can't cross, such as a handle, is left
        # behind, and the block sees undef for both.
        my($seq, $value, $where) = @$job{qw(seq value where)};
        my $frame = eval { nfreeze([$seq, $value, $where]) } // eval {
            nfreeze([$seq, $value, {%$where, context => undef, original => undef}]);
        }
            // croak "$self->{stage} can't send $self->{what} #$seq to a worker: "
            . unplaced($@);
        write_frame($worker->{socket}, $frame)
            or croak "$self->{stage} lost worker $worker->{pid}: $!";
        delete $job->{value};
        $worker->{busy} = $job;
        $self->{select}->add($worker->{socket});
    }
    return;
}


# Start the workers: each a new perl, given this one's @INC, which
# connects back with a token only it was given, in its environment, and
# is set up, init run, before the first value goes. A failed init
# croaks here.
sub _start ($self) {
    my $setup
        = eval { nfreeze($self->{setup}) }
        // croak "$self->{stage} can't send its init_args to a worker: "
        . unplaced($@);
    my $listener = IO::Socket::INET->new(
        Listen    => 128, LocalAddr => '127.0.0.1',
        LocalPort => 0,   Proto     => 'tcp',
    ) or croak "$self->{stage} can't listen for its workers: $!";
    my $port  = $listener->sockport;
    my $token = _token();
    # The worker's module is loaded by its -e code, not by -M, so that
    # what PERL5OPT asks for, which perl takes after the command line's
    # switches, such as Devel::Cover, is loaded first.
    my @command = (
        $^X, (map { "-I$_" } grep { !ref } @INC),
        '-e',
        'require Ekorn::Pipeline::Workers::Worker; Ekorn::Pipeline::Workers::Worker::run()',
        $port,
    );
    STDOUT->flush;
    STDERR->flush;
    $self->{owner} = $$;
    my %pids;
    for (1 .. $self->{n}) {
        my $pid;
        if ($^O eq 'MSWin32') {
            local $ENV{token_variable()} = $token;
            $pid = system 1, @command;
            croak "$self->{stage} couldn't start a worker: $!" if $pid <= 0;
        }
        else {
            $pid = fork // croak "$self->{stage} couldn't start a worker: $!";
            if ($pid == 0) {
                local $ENV{token_variable()} = $token;
                exec @command or POSIX::_exit(127);
            }
        }
        $pids{$pid} = 1;
        push @Ekorn::Pipeline::Workers::FORKED, $pid;
    }
    my $wait  = IO::Select->new($listener);
    my $until = time + 30;
    while (@{ $self->{workers} } < $self->{n}) {
        my $remaining = $until - time;
        if ($remaining <= 0 || !$wait->can_read($remaining)) {
            $self->_abandon(\%pids);
            croak "$self->{stage} waited 30s for its workers to start";
        }
        my $socket = $listener->accept or next;
        binmode $socket;
        my $hello = read_frame($socket);
        my($said, $pid) = $hello ? @{ thaw($hello) } : ();
        unless (defined $said && $said eq $token && $pids{$pid}) {
            close $socket;
            next;
        }
        push @{ $self->{workers} }, {pid => $pid, socket => $socket};
    }
    close $listener;
    for my $worker (@{ $self->{workers} }) {
        write_frame($worker->{socket}, $setup);
    }
    for my $worker (@{ $self->{workers} }) {
        my $frame = read_frame($worker->{socket});
        my($ready, $error) = $frame ? @{ thaw($frame) } : (0, "it exited\n");
        next if $ready;
        my $pid = $worker->{pid};
        $self->shut_down('died');
        chomp $error;
        croak "$self->{stage} couldn't set up a worker: $error";
    }
    return;
}


# A token for the workers to give back: 16 bytes from /dev/urandom,
# where there is one, as rand isn't made to be unguessable; rand where
# there isn't, as on Windows, where the token's being in the worker's
# environment, which only its own user can read, is what keeps it
# (D16).
sub _token () {
    if (open my $random, '<:raw', '/dev/urandom') {
        my $read = read $random, my $bytes, 16;
        close $random;
        return unpack 'H*', $bytes if ($read // 0) == 16;
    }
    return join '', map { sprintf '%04x', int rand 65536 } 1 .. 8;
}


sub _abandon ($self, $pids) {
    _kill(keys %$pids);
    _reap($_) for keys %$pids;
    close $_->{socket} for @{ $self->{workers} };
    @$self{qw(workers owner)} = ([], undef);
    return;
}

1;

__END__

=encoding utf8

=for stopwords loopback

=head1 NAME

Ekorn::Pipeline::Workers::Pool - the pool of workers Ekorn::Pipeline::Workers' stages run on

=head1 DESCRIPTION

For L<Ekorn::Pipeline::Workers>' own stages: a pool of workers, each a
fresh perl on a loopback socket of its own, which takes values tagged
by its caller, and gives back what each finished with, tagged. Nothing
here is for callers, and it may change in any release.

=head1 METHODS

=head2 new

    my $pool = Ekorn::Pipeline::Workers::Pool->new($n, $name, %options);

A pool of C<$n> workers, none started, each to run the function named,
set up as C<init>, C<init_args> and C<done> say.

=head2 submit

    $pool->submit($tag, $value, $where);

Sends the value, tagged, with where it stands in its run, to a free
worker, or queues it; starts the workers with the first value.

=head2 in_flight

How many values are queued or with a worker.

=head2 poll

    my @replies = $pool->poll($timeout);

The replies ready within C<$timeout> seconds, or, with undef, at least
one, if any's in flight: each C<[$tag, $kind, $payload]>.

=head2 shut_down

    $pool->shut_down($how);

Ends the workers, however the run ended: an idle one runs C<done> and
leaves; one still working is killed, unless the run was done.

=head1 AUTHOR

Iain Campbell E<lt>cpanic@cpan.orgE<gt>

=head1 LICENSE

Copyright (c) 2026 by Iain Campbell.

This is free software; you can redistribute it and/or modify it under the
same terms as the Perl 5 programming language system itself.

=cut
