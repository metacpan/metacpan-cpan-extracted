#!perl
use 5.014;
use strict;
use warnings FATAL => 'all';
use re '/aa';

no autovivification;

=head1 NAME

t/App-fperlcritic-Worker.t - the worker against plain Perl::Critic

=head1 DESCRIPTION

The contract of the worker is that C<critique> gives what
C<< Perl::Critic->critique >> gives.  So each subtest checks the fixture with
both and compares the violations.  The fixture has one annotation that
suppresses a violation and one that suppresses nothing, so the comparison in
parallel fails when the suppressed violations of a worker are lost.

=cut

use Test2::V1 -i;
use Test2::Plugin::NoWarnings;
use File::Temp                 ();
use IO::File                   ();
use Perl::Critic               ();
use Test::MockModule           ();
use List::Util                 ();
use Perl::Critic::Distribution ();    ## no critic (ProhibitUnusedImports) -- loaded for the worker to find, and for the mock to redefine

use FindBin::libs;
use FperlcriticPoll ();

use App::fperlcritic::Cost ();
use App::fperlcritic::Worker;

# A worker saves the costs that it measures, by default in this directory.
my $cache = File::Temp->newdir;
local $ENV{XDG_CACHE_HOME} = "$cache";

my $profile = <<'INI';
only = 1
severity = 1
[BuiltinFunctions::ProhibitStringyEval]
[Miscellanea::ProhibitUselessNoCritic]
[ValuesAndExpressions::ProhibitMagicNumbers]
[ValuesAndExpressions::ProhibitInterpolationOfLiterals]
[CodeLayout::ProhibitHardTabs]
INI

my $fixture = <<"PERL";
my \$used = eval "1 + 1";    ## no critic (ProhibitStringyEval)
my \$magic = 42;
my \$small = 2;    ## no critic (ProhibitMagicNumbers)
my \$plain = eval "3";
\tmy \$tab = "text";
PERL

my $critic = sub { return Perl::Critic->new( -profile => \$profile, @_ ) };

my $rows = sub {
    my @rows;
    foreach my $violation (@_) {
        push @rows, join "\t", $violation->policy =~ s/\APerl::Critic::Policy:://rxs, $violation->line_number, $violation->column_number, $violation->description;
    }
    return \@rows;
};

subtest new => sub {
    like( dies { App::fperlcritic::Worker->new }, qr/A[ ]Perl::Critic[ ]is[ ]required/xs, 'new dies without a critic' );
    ok( App::fperlcritic::Worker->new( critic => $critic->() ), 'new takes a critic' );
};

subtest critique => sub {
    my $plain = $rows->( $critic->()->critique( \$fixture ) );
    ok( ( List::Util::any { /\AMiscellanea::ProhibitUselessNoCritic\t3\t/xs } @$plain ),  'plain Perl::Critic reports the annotation that suppresses nothing' );
    ok( ( List::Util::none { /\AMiscellanea::ProhibitUselessNoCritic\t1\t/xs } @$plain ), 'plain Perl::Critic does not report the annotation that suppresses a violation' );

    foreach my $jobs ( 1, 3 ) {
        my $worker = App::fperlcritic::Worker->new( critic => $critic->(), jobs => $jobs );
        is( $rows->( $worker->critique( \$fixture ) ), $plain, "with $jobs jobs, critique gives what Perl::Critic gives" );
    }
};

subtest 'violations at one place' => sub {
    my $at_start = "only = 1\nseverity = 1\n[Modules::RequireVersionVar]\n[Modules::RequireExplicitPackage]\n[Modules::RequireEndWithOne]\n";
    my $source   = "my \$x = 1;\n";
    my @plain    = Perl::Critic->new( -profile => \$at_start )->critique( \$source );
    my @places;
    foreach my $violation (@plain) { push @places, join q{:}, @{ $violation->location }[ 0, 1 ] }
    is( \@places, [ ('1:1') x 3 ], 'the three policies report at one place' );

    # The first policy of Perl::Critic waits until the other two finish, so
    # that a worker that keeps the order in which the policies finish puts
    # its violation last.
    my $finished = File::Temp->newdir;
    my @mocks;
    foreach my $name (qw( RequireVersionVar RequireExplicitPackage )) {
        my $mock     = Test::MockModule->new("Perl::Critic::Policy::Modules::$name");
        my $violates = $mock->original('violates');
        $mock->redefine(
            violates => sub {
                my @violations = $violates->(@_);
                IO::File->new( "$finished/$name", '>' ) or die "Cannot write $finished/$name: $!";
                return @violations;
            }
        );
        push @mocks, $mock;
    }
    my $slow     = Test::MockModule->new('Perl::Critic::Policy::Modules::RequireEndWithOne');
    my $violates = $slow->original('violates');
    $slow->redefine(
        violates => sub {
            FperlcriticPoll::poll( sub { -e "$finished/RequireVersionVar" && -e "$finished/RequireExplicitPackage" } ) or die "The other policies did not finish\n";
            return $violates->(@_);
        }
    );
    my $worker = App::fperlcritic::Worker->new( critic => Perl::Critic->new( -profile => \$at_start ), jobs => 3 );
    is( $rows->( $worker->critique( \$source ) ), $rows->(@plain), 'in parallel, they come in the order of Perl::Critic, which perlcritic prints' );
};

subtest warm => sub {

    # A policy that keeps a count in its package, as some policies keep an
    # index, and that loads a module the first time that it runs.
    my $lib   = File::Temp->newdir;
    my $probe = IO::File->new( "$lib/FperlcriticWarmProbe.pm", '>' ) or die "Cannot write the probe: $!";
    print {$probe} "package FperlcriticWarmProbe;\n1;\n";
    $probe->close;
    local @INC = ( "$lib", @INC );
    my $stateful = Test::MockModule->new( 'Fake::Policy::Stateful', no_auto => 1 );
    my $runs     = 0;
    $stateful->define( applies_to => sub { 'PPI::Document' } );
    $stateful->define( violates   => sub { $runs++; require FperlcriticWarmProbe; return } );
    @Fake::Policy::Stateful::ISA = ('Perl::Critic::Policy');

    my $with_stateful = sub {
        my $c = $critic->();
        $c->add_policy( -policy => Fake::Policy::Stateful->new );
        return $c;
    };
    my $worker = App::fperlcritic::Worker->new( critic => $with_stateful->(), jobs => 3 );
    my $cost   = $worker->warm( \$fixture );

    is( [ sort keys %$cost ], [ sort map { ref } $with_stateful->()->policies ], 'warm gives a cost for each policy' );
    is( $runs,                0,                                                 'no policy runs in the process that calls warm' );
    ok( exists $INC{'FperlcriticWarmProbe.pm'}, 'warm loads the modules that its check loaded' );

    my $plain = $rows->( $critic->()->critique( \$fixture ) );
    my $warm  = App::fperlcritic::Worker->new( critic => $critic->(), jobs => 3 );
    $warm->warm( \$fixture );
    is( $rows->( $warm->critique( \$fixture ) ), $plain, 'critique after warm gives what Perl::Critic gives' );

    my $dies = Test::MockModule->new( 'Fake::Policy::Dies', no_auto => 1 );
    $dies->define( applies_to => sub { 'PPI::Document' } );
    $dies->define( violates   => sub { die "broken\n" } );
    @Fake::Policy::Dies::ISA = ('Perl::Critic::Policy');
    my $broken = $critic->();
    $broken->add_policy( -policy => Fake::Policy::Dies->new );
    like( dies { App::fperlcritic::Worker->new( critic => $broken )->warm( \$fixture ) }, qr/warms[ ]the[ ]worker[ ]failed/xs, 'warm dies when its check fails' );
};

subtest 'the refresh of Perl::Critic::Distribution' => sub {

    # A collector for the second policy of the profile, by its class name, as
    # the policies of Distribution register theirs.  A call in a worker is in
    # another process, so each call that the test sees came before the fork.
    my $registered = 'Perl::Critic::Policy::CodeLayout::ProhibitHardTabs';
    my ( @asked, @roots, @indexed );
    my $index = Test::MockModule->new('App::fperlcritic::Index')->redefine( installed => sub { 1 } )->redefine(
        of => sub {
            push @indexed, $_[1];
            return;
        }
    );
    my $distribution = Test::MockModule->new( 'Perl::Critic::Distribution', no_auto => 1 )->redefine(
        for_file => sub {
            my ( undef, $file ) = @_;
            push @roots, $file;
            return bless {}, 'Fake::Distribution';
        }
    );
    my $fake = Test::MockModule->new( 'Fake::Distribution', no_auto => 1 )->define(
        collected => sub {
            my ( undef, $name ) = @_;
            push @asked, $name;
            die "No collector is registered as $name\n" if $name ne $registered;
            return {};
        }
    );

    my $file = File::Temp->new( SUFFIX => '.pm' );
    print {$file} $fixture;
    $file->close;
    my $plain = $rows->( $critic->()->critique( $file->filename ) );

    is( $rows->( App::fperlcritic::Worker->new( critic => $critic->(), jobs => 3 )->critique( $file->filename ) ), $plain,              'critique gives what Perl::Critic gives' );
    is( \@roots,                                                                                                   [ $file->filename ], 'the worker asks for the Distribution of the file, once' );
    is( $asked[-1],                                                                                                $registered,         'and asks it for the collector of the first policy that has one' );
    ok( ( List::Util::none { $_ eq 'Perl::Critic::Policy::Miscellanea::ProhibitUselessNoCritic' } @asked ), 'and not for one of the policies that run after the queue' );
    is( scalar @indexed, 1, 'and builds the index of the document before the refresh, so that the children of a runner share it' );
    ok( $indexed[0]->isa('PPI::Document'), 'the index of the PPI document' );

    ( @asked, @roots ) = ();
    App::fperlcritic::Worker->new( critic => $critic->(), jobs => 3 )->critique( \$fixture );
    is( \@roots, [], 'a document with no file has no refresh' );

    App::fperlcritic::Worker->new( critic => $critic->(), jobs => 1 )->critique( $file->filename );
    is( \@roots, [], 'one job has no refresh, since nothing forks' );
};

subtest load_cache => sub {
    my @asked;
    my $distribution = Test::MockModule->new( 'Perl::Critic::Distribution', no_auto => 1 )->redefine(
        for_file => sub {
            push @asked, $_[1];
            return bless {}, 'Fake::Loading';
        }
    );
    my $loading = Test::MockModule->new( 'Fake::Loading', no_auto => 1 )->define( load_cache => sub { 1 } );
    my $worker  = App::fperlcritic::Worker->new( critic => $critic->() );

    ok( $worker->load_cache('/bogus/lib/Foo.pm'), 'load_cache reads the cache of the Distribution of the file' );
    is( \@asked, ['/bogus/lib/Foo.pm'], 'the Distribution of that file' );
    ok( !$worker->load_cache(undef), 'and reads nothing for no file' );

    my $file = File::Temp->new( SUFFIX => '.pm' );
    print {$file} $fixture;
    $file->close;
    @asked = ();
    $worker->warm( $file->filename );
    is( \@asked, [ $file->filename ], 'warm of a file reads its cache, in the process that called warm' );
    @asked = ();
    $worker->warm( \$fixture );
    is( \@asked, [], 'and warm of source with no file reads none' );

    $loading->unmock('load_cache');
    ok( !$worker->load_cache('/bogus/lib/Foo.pm'), 'nor does a Distribution that has no load_cache' );
};

subtest 'the costs of the policies' => sub {
    my @classes  = sort map { ref } $critic->()->policies;
    my $measured = sub {
        my ($store) = @_;
        my @with;
        foreach my $class (@classes) { push @with, $class if defined $store->per_line($class) }
        return \@with;
    };

    foreach my $jobs ( 1, 3 ) {
        my $file   = "$cache/critique-$jobs.json.gz";
        my $worker = App::fperlcritic::Worker->new( critic => $critic->(), jobs => $jobs, cost => App::fperlcritic::Cost->new( file => $file ) );
        $worker->critique( \$fixture );
        my $saved = App::fperlcritic::Cost->new( file => $file );
        is( $measured->($saved), \@classes, "with $jobs jobs, critique saves a cost for each policy, those after the queue too" );
    }

    my $file = "$cache/warm.json.gz";
    App::fperlcritic::Worker->new( critic => $critic->(), cost => App::fperlcritic::Cost->new( file => $file ) )->warm( \$fixture );
    my $saved = App::fperlcritic::Cost->new( file => $file );
    is( $measured->($saved), \@classes, 'warm saves a cost for each policy' );

    ok( App::fperlcritic::Worker->new( critic => $critic->() )->cost->isa('App::fperlcritic::Cost'), 'a worker has a store when it is given none' );
    is( App::fperlcritic::Worker->new( critic => $critic->() )->cost->{file}, App::fperlcritic::Cost->default_file, 'in the default file' );
};

subtest 'the order of the queue' => sub {
    my $store = App::fperlcritic::Cost->new( file => undef );
    $store->record( 10, { 'Fake::Order::Cheap' => 0.1, 'Fake::Order::Costly' => 5, 'Fake::Order::Middle' => 1, 'Fake::Order::Twin' => 1 } );
    my $worker = App::fperlcritic::Worker->new( critic => $critic->(), cost => $store );
    my @queue  = map { bless {}, "Fake::Order::$_" } qw( Cheap Twin Unknown Costly Middle Other );
    my @order  = map { ref( $queue[$_] ) =~ s/\AFake::Order:://rxs } $worker->_order( \@queue );
    is( \@order, [qw( Unknown Other Costly Twin Middle Cheap )], 'the policies with no cost first, then the most expensive first, and ties in the order of the profile' );

    my $file  = "$cache/order.json.gz";
    my $other = App::fperlcritic::Cost->new( file => $file );
    my $read  = App::fperlcritic::Worker->new( critic => $critic->(), cost => App::fperlcritic::Cost->new( file => $file ) );
    $other->record( 10, { 'Fake::Order::Cheap' => 0.1, 'Fake::Order::Costly' => 5 } );
    $other->save;
    my @two = @queue[ 0, 3 ];
    @order = map { ref( $two[$_] ) =~ s/\AFake::Order:://rxs } $read->_order( \@two );
    is( \@order, [qw( Costly Cheap )], 'by what another process saved after the worker read the store' );
};

subtest 'the configuration' => sub {
    foreach my $case ( [ top => [ -top => 2 ] ], [ force => [ -force => 1 ] ] ) {
        my ( $name, $opts ) = @$case;
        my $plain  = $rows->( $critic->(@$opts)->critique( \$fixture ) );
        my $worker = App::fperlcritic::Worker->new( critic => $critic->(@$opts), jobs => 3 );
        is( $rows->( $worker->critique( \$fixture ) ), $plain, "with -$name, critique gives what Perl::Critic gives" );
    }
};

done_testing;
