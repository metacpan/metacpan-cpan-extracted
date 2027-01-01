#!perl
use 5.014;
use strict;
use warnings FATAL => 'all';
use re '/aa';

=head1 NAME

t/App-fperlcritic-Isolated.t - MCE in a process group of its own

=cut

use Test2::V1 -i;
use Test2::Plugin::NoWarnings;
use IO::Pipe   ();
use IPC::Open3 ();
use List::Util ();
use POSIX      ();
use Symbol     ();
use FindBin::libs;
use FperlcriticPoll ();

use App::fperlcritic::Isolated;

my $loaded_clean = subtest load => sub {
    ok( MCE->can('new'), 'loading the module loads MCE' );
    foreach my $signal (qw{ABRT HUP INT PIPE QUIT TERM}) {
        ok( !defined $SIG{$signal}, "and traps no SIG$signal" );
    }

    # A process with handlers of its own, which loads the module after it sets them.
    my $pid = IPC::Open3::open3(
        my $in, my $out, my $err = Symbol::gensym(), $^X, ( map { "-I$_" } grep { !ref } @INC ), '-e',
        'my $mine = sub { }; $SIG{TERM} = $SIG{CHLD} = $mine; require App::fperlcritic::Isolated;' . ' print join q{ }, map { ( $SIG{$_} // q{} ) eq $mine ? "kept" : "replaced" } qw{TERM CHLD};'
    );
    $in->close or die "Cannot close the input of the child: $!\n";
    my $answer = do { local $/ = undef; <$out> };
    my $errors = do { local $/ = undef; <$err> };
    waitpid $pid, 0;
    is( $answer, 'kept kept', 'and a process that loads it keeps its handlers of SIGTERM and SIGCHLD' ) or diag($errors);
};

our $CHANGED = 'before';

subtest run => sub {
    is( [ App::fperlcritic::Isolated::run( sub { return ( 1, [2], { three => 3 } ) } ) ], [ 1, [2], { three => 3 } ], 'run gives back what the code returned' );

    App::fperlcritic::Isolated::run( sub { $CHANGED = 'in the child'; return } );
    is( $CHANGED, 'before', 'and what the code changes stays in the child' );

    my @gathered = App::fperlcritic::Isolated::run(
        sub {
            my @found;
            MCE->new(
                max_workers => 2,
                chunk_size  => 1,
                input_data  => [ 1 .. 4 ],
                posix_exit  => 1,
                user_func   => sub { MCE->gather( $_[1][0] * 10 ) },
                gather      => sub { push @found, @_ },
            )->run;
            return @found;
        }
    );
    is( [ sort { $a <=> $b } @gathered ], [ 10, 20, 30, 40 ], 'and what the workers of MCE gathered' );

    like(
        dies {
            App::fperlcritic::Isolated::run( sub { die "the code broke\n" } )
        },
        qr/the[ ]code[ ]broke/xs,
        'run dies with the message of the code'
    );
    like(
        dies {
            App::fperlcritic::Isolated::run( sub { POSIX::_exit(3) } )
        },
        qr/ended[ ]with[ ]status[ ]768[ ]and[ ]no[ ]answer/xs,
        'and when the child ends with no answer'
    );
};

subtest signals => sub {

    # With the handlers of MCE in this process, the cases below can signal the process group of the harness.
    skip_all "loading the module left the handlers of MCE in place" if !$loaded_clean;

    my $default = signalled();
    is( $default->{int},    0,  'a SIGTERM to the caller of run during a run reaches nothing else in its process group' );
    is( $default->{pipe},   0,  'not as SIGPIPE either' );
    is( $default->{signal}, 15, 'and the caller ends of the SIGTERM, as it does without the run' );
    is( $default->{alive},  0,  'and no worker of the run outlives it' );

    my $handled = signalled( term => q{exits} );
    is( $handled->{int},    0, 'with a handler of the caller of its own, nothing else in its process group hears' );
    is( $handled->{status}, 7, 'and the handler runs' );
    is( $handled->{alive},  0, 'and no worker of the run outlives it' );

    my $ignored = signalled( term => q{ignore} );
    is( $ignored->{int},    0, 'a SIGTERM that the caller ignores reaches nothing else in its process group' );
    is( $ignored->{status}, 0, 'and the run finishes' );

    my $returned = signalled( term => q{returns} );
    is( $returned->{int},    0, 'with a handler of the caller that returns, nothing else in its process group hears' );
    is( $returned->{status}, 9, 'and run dies, because the forwarded SIGTERM stopped its group' );
    is( $returned->{alive},  0, 'and no worker of the run outlives it' );
};

done_testing;

# Run a host, which runs MCE through run, in a process group of its own, and
# send it SIGTERM once the workers of MCE work.  Each worker blocks on a pipe
# until the group closes it: at once when the host ignores SIGTERM, and
# otherwise after the group counts the workers that are still alive.  The
# group stands for the program that runs the host, such as an editor, and
# counts each SIGINT and SIGPIPE that reaches it.  Gives back what the group
# heard, how the host ended, and how many workers are still alive.
sub signalled {
    my (%opts) = @_;
    my $report = IO::Pipe->new or die "Cannot make a pipe: $!\n";
    my $group  = fork // die "Cannot fork: $!\n";
    if ( !$group ) {
        $report->writer;
        setpgrp 0, 0;
        my %heard = ( int => 0, pipe => 0 );
        local $SIG{INT}  = sub { $heard{int}++ };
        local $SIG{PIPE} = sub { $heard{pipe}++ };
        my $started = IO::Pipe->new or die "Cannot make a pipe: $!\n";
        my $go      = IO::Pipe->new or die "Cannot make a pipe: $!\n";
        my $host    = fork // die "Cannot fork: $!\n";

        if ( !$host ) {
            $report->close;    # a manager that outlives the host must not keep the report open
            $started->writer;
            $go->reader;
            $started->autoflush(1);

            # A host with no handler of its own keeps the one that it inherits.
            my %term = ( exits => sub { POSIX::_exit(7) }, returns => sub { }, ignore => 'IGNORE' );
            local $SIG{TERM} = $term{ $opts{term} // q{} } // $SIG{TERM};
            my $ran = eval {
                App::fperlcritic::Isolated::run(
                    sub {
                        MCE->new(
                            max_workers => 2,
                            chunk_size  => 1,
                            input_data  => [ 1, 2 ],
                            posix_exit  => 1,
                            user_func   => sub {
                                state $told = 0;
                                print {$started} "$$ ", getppid, "\n" if !$told++;
                                $go->getline;
                            },
                        )->run;
                        return;
                    }
                );
                1;
            };
            POSIX::_exit( $ran ? 0 : 9 );
        }
        $started->reader;
        $go->writer;
        my @started = map { scalar <$started> } 1 .. 2;
        my @workers = map { ( split q{ } )[0] } @started;
        my $manager = ( split q{ }, $started[0] )[1];
        kill 'TERM', $host;
        $go->close if ( $opts{term} // q{} ) eq 'ignore';

        # A worker that outlives the run can keep the host waiting for an answer, so neither wait is open-ended.
        my $reaped = FperlcriticPoll::poll( sub { waitpid( $host, POSIX::WNOHANG() ) == $host }, 5 );
        my $status = $reaped ? $? : -1;
        FperlcriticPoll::poll( sub { List::Util::none { kill 0, $_ } @workers }, 5 );
        my $alive = grep { kill 0, $_ } @workers;
        $go->close if $go->opened;
        kill 'KILL', @workers if $alive;
        if ( !$reaped ) {
            kill 'KILL', $host;
            waitpid $host, 0;
        }
        kill 'KILL', -$manager, $manager if kill 0, $manager;
        print {$report} join ' ', %heard, signal => $status & 127, status => $status >> 8, alive => $alive;
        $report->close;
        POSIX::_exit(0);
    }
    $report->reader;
    my %got = split q{ }, do { local $/ = undef; <$report> }
      // q{};
    $report->close;
    waitpid $group, 0;
    return \%got;
}
