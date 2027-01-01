#!perl
use 5.014;
use strict;
use warnings FATAL => 'all';
use re '/aa';

=head1 NAME

t/App-fperlcritic-Runner.t - the collector jobs of a refresh, run in the workers of MCE

=cut

use Test2::V1 -i;
use Test2::Plugin::NoWarnings;
use List::Util                 ();
use MCE                        ();
use Perl::Critic::Distribution ();
use File::Temp                 ();
use IO::File                   ();
use Test::MockModule           ();

use FindBin::libs;
use FperlcriticPoll ();

use App::fperlcritic::Runner;

# Jobs that note each run in this process, so that a run in a worker leaves
# no note.  While $spread is true, a job waits until three workers run one,
# so that one worker cannot take them all.
my @ran;
my $spread  = 0;
my $workers = File::Temp->newdir;
my @jobs    = map {
    my $at = $_;
    sub {
        push @ran, $at;
        if ($spread) {
            IO::File->new( "$workers/$$", '>' ) or die "Cannot write $workers/$$: $!";
            FperlcriticPoll::poll( sub { my @pids = glob "$workers/*"; return @pids >= 3 } );
        }
        return $at == 3 ? undef : { at => $at, pid => $$ };
    }
} 0 .. 4;

subtest run => sub {
    local $App::fperlcritic::Runner::WORKERS = 3;
    @ran    = ();
    $spread = 1;
    my $results = App::fperlcritic::Runner::run( \@jobs );
    $spread = 0;

    is( scalar @$results,                     5,                     'a result for each job' );
    is( [ map { $_ && $_->{at} } @$results ], [ 0, 1, 2, undef, 4 ], 'in the order of the jobs, with undef where a job returned it' );
    is( \@ran,                                [],                    'and every job ran in a worker' );
    ok( ( List::Util::none { $_ && $_->{pid} == $$ } @$results ), 'not in this process' );
    my %workers = map { $_->{pid} => 1 } grep { defined } @$results;
    is( scalar keys %workers, 3, 'in as many workers as are allowed' );

    local $App::fperlcritic::Runner::WORKERS = 1;
    @ran = ();
    is( [ map { $_ && $_->{at} } @{ App::fperlcritic::Runner::run( \@jobs ) } ], [ 0, 1, 2, undef, 4 ], 'one worker allowed runs the jobs here, and gives the same' );
    is( \@ran,                                                                   [ 0 .. 4 ],            'in this process, in order' );

    local $App::fperlcritic::Runner::WORKERS = 3;
    @ran = ();
    App::fperlcritic::Runner::run( [ $jobs[0] ] );
    is( \@ran, [0], 'and so does one job' );

    like(
        dies {
            App::fperlcritic::Runner::run( [ @jobs[ 0, 1 ], sub { die "the collector broke\n" } ] )
        },
        qr/the[ ]collector[ ]broke/xs,
        'run dies with the message of a job that died'
    );
    like(
        dies {
            App::fperlcritic::Runner::run( [ $jobs[0], sub { exit 0 } ] )
        },
        qr/gave[ ]back[ ]nothing/xs,
        'and when a job gives back nothing, as when its worker exits'
    );

    # Its siblings already use the CPUs.
    my @inside;
    MCE->new(
        max_workers => 1,
        input_data  => [1],
        posix_exit  => 1,
        user_func   => sub {
            MCE->gather( $$, map { $_->{pid} } @{ App::fperlcritic::Runner::run( [ @jobs[ 0, 1 ] ] ) } );
        },
        gather => sub { @inside = @_ },
    )->run;
    is( [ @inside[ 1, 2 ] ], [ @inside[ 0, 0 ] ], 'and a call from inside a worker of MCE runs the jobs in that worker' );
};

subtest install => sub {
    my $installed_runner = Perl::Critic::Distribution->can('runner');
    my $runner;
    my $distribution = Test::MockModule->new('Perl::Critic::Distribution');
    my $mock         = $installed_runner ? 'redefine' : 'define';
    $distribution->$mock( runner => sub { $runner = $_[1]; return $runner } );
    ok( App::fperlcritic::Runner->install, 'install returns true when Perl::Critic::Distribution takes a runner' );
    is( $runner, \&App::fperlcritic::Runner::run, 'and sets this runner' );
    $distribution->unmock('runner');

    # Only a version before 0.008 takes no runner.
    if ( !$installed_runner ) {
        ok( !App::fperlcritic::Runner->install, 'and false when Perl::Critic::Distribution takes none' );
    }
};

done_testing;
