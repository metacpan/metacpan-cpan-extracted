#!perl
use 5.014;
use strict;
use warnings FATAL => 'all';
use re '/aa';

no autovivification;

=head1 NAME

t/App-fperlcritic-Cost.t - the store of the costs of the policies

=head1 DESCRIPTION

The store must give a later process what an earlier one measured, for the
version of the policy that it measured, and must lose no measurement of
another process that saved in between.  A file that it cannot read or write
must cost it the figures and nothing else.

=cut

use Test2::V1 -i;
use Test2::Plugin::NoWarnings;
use File::Temp          ();
use File::Slurper       ();
use File::Slurper::Temp ();
use IO::Compress::Gzip  ();
use Cpanel::JSON::XS    ();
use Test::MockModule    ();

use App::fperlcritic::Cost;

$Fake::Policy::Cheap::VERSION  = '1.0';
$Fake::Policy::Costly::VERSION = '2.0';

my $dir  = File::Temp->newdir;
my $file = "$dir/sub/cost.json.gz";

subtest default_file => sub {
    local $ENV{XDG_CACHE_HOME} = '/bogus/xdg';
    is( App::fperlcritic::Cost->default_file, '/bogus/xdg/fperlcritic/cost.json.gz', 'under XDG_CACHE_HOME when it is set' );
    local $ENV{XDG_CACHE_HOME} = q{};
    local $ENV{HOME}           = '/bogus/home';
    is( App::fperlcritic::Cost->default_file, '/bogus/home/.cache/fperlcritic/cost.json.gz', 'under ~/.cache when it is not' );
    local $ENV{HOME} = undef;
    is( App::fperlcritic::Cost->default_file, undef, 'and none when neither is set' );
    local $ENV{XDG_CACHE_HOME} = '/bogus/xdg';
    is( App::fperlcritic::Cost->new->{file}, '/bogus/xdg/fperlcritic/cost.json.gz', 'new keeps the store there when it is not told' );
};

subtest record => sub {
    my $cost = App::fperlcritic::Cost->new( file => undef );
    is( $cost->per_line('Fake::Policy::Cheap'), undef, 'a policy that no check measured has no cost' );

    is( $cost->record( 100, { 'Fake::Policy::Cheap' => 0.5, 'Fake::Policy::Costly' => 2 } ), 2,     'record adds one measurement for each policy' );
    is( $cost->per_line('Fake::Policy::Cheap'),                                              0.005, 'the first measurement is the cost, for each line' );
    is( $cost->per_line('Fake::Policy::Costly'),                                             0.02,  'of each policy' );

    $cost->record( 100, { 'Fake::Policy::Cheap' => 1.3 } );
    is( $cost->per_line('Fake::Policy::Cheap'), float(0.007), 'a later one moves the cost a quarter of the way toward it' );

    $cost->record( 0, { 'Fake::Policy::Costly' => 0.1 } );
    is( $cost->per_line('Fake::Policy::Costly'), float(0.04), 'a document of no lines counts as one line' );

    local $Fake::Policy::Cheap::VERSION = '1.1';
    is( $cost->per_line('Fake::Policy::Cheap'), undef, 'an upgrade of the policy has no cost until a check measures it' );
    $cost->record( 100, { 'Fake::Policy::Cheap' => 0.1 } );
    is( $cost->per_line('Fake::Policy::Cheap'), 0.001, 'and its first measurement starts the cost again' );

    is( $cost->save, 0, 'a store with no file saves nothing' );
};

subtest save => sub {
    my $first = App::fperlcritic::Cost->new( file => $file );
    is( $first->save, 0, 'save writes nothing when nothing was measured' );
    ok( !-e $file, 'so no file' );

    $first->record( 10, { 'Fake::Policy::Cheap' => 0.1 } );
    ok( $first->save, 'save writes what was measured' );
    ok( -e $file,     'and makes the directory of the file' );
    is( App::fperlcritic::Cost->new( file => $file )->per_line('Fake::Policy::Cheap'), 0.01, 'a later process reads it' );

    # Two processes that read the file, measured, and saved one after the other.
    my $second = App::fperlcritic::Cost->new( file => $file );
    my $third  = App::fperlcritic::Cost->new( file => $file );
    $second->record( 10, { 'Fake::Policy::Costly' => 1 } );
    $third->record( 10, { 'Fake::Policy::Cheap' => 0.5 } );
    $second->save;
    $third->save;
    my $read = App::fperlcritic::Cost->new( file => $file );
    is( $read->per_line('Fake::Policy::Costly'),  0.1,         'a save keeps what another process saved after this one read the file' );
    is( $read->per_line('Fake::Policy::Cheap'),   float(0.02), 'and adds its own measurement to the figure on disk' );
    is( $third->per_line('Fake::Policy::Costly'), 0.1,         'and the process that saved then has the figures of the other' );

    is( $third->save, 0, 'a second save with nothing new writes nothing' );
};

subtest load => sub {
    my $path   = "$dir/load.json.gz";
    my $parent = App::fperlcritic::Cost->new( file => $path );
    ok( !$parent->load, 'load is false when there is no file' );

    my $child = App::fperlcritic::Cost->new( file => $path );
    $child->record( 10, { 'Fake::Policy::Costly' => 1 } );
    $child->save;
    is( $parent->per_line('Fake::Policy::Costly'), undef, 'what another process saves is not seen before load' );
    ok( $parent->load, 'load reads the file again' );
    is( $parent->per_line('Fake::Policy::Costly'), 0.1, 'and then it is' );

    $parent->record( 10, { 'Fake::Policy::Cheap' => 0.3 } );
    $child->record( 10, { 'Fake::Policy::Costly' => 3 } );
    $child->save;
    $parent->load;
    is( $parent->per_line('Fake::Policy::Cheap'),  0.03,        'load keeps what this process measured and did not save' );
    is( $parent->per_line('Fake::Policy::Costly'), float(0.15), 'with what the other saved' );

    my $reads = 0;
    my $mock  = Test::MockModule->new('App::fperlcritic::Cost');
    $mock->redefine( _read => sub { $reads++; return $mock->original('_read')->(@_) } );
    $parent->load;
    is( $reads, 0, 'load does not read the file when no process saved it since' );
};

subtest 'a file that cannot be used' => sub {
    my $bad = "$dir/bad.json.gz";
    File::Slurper::Temp::write_binary( $bad, 'not gzip' );
    my $cost = App::fperlcritic::Cost->new( file => $bad );
    is( $cost->per_line('Fake::Policy::Cheap'), undef, 'a file that is not gzip has no costs' );
    ok( !$cost->load, 'and load is false' );

    my $json = Cpanel::JSON::XS->new->encode( { format => 99, policies => { 'Fake::Policy::Cheap' => { version => '1.0', per_line => 1 } } } );
    IO::Compress::Gzip::gzip( \$json => \my $gz ) or die 'gzip';
    File::Slurper::Temp::write_binary( $bad, $gz );
    is( App::fperlcritic::Cost->new( file => $bad )->per_line('Fake::Policy::Cheap'), undef, 'nor has a file of another format' );

    my %entries = (
        'Fake::Policy::Cheap'    => { version  => '1.0', per_line => 'many' },
        'Fake::Policy::Costly'   => { per_line => 1 },
        'Fake::Policy::Listed'   => [ 1, 2 ],
        'Fake::Policy::Nested'   => { version => { v => 1 }, per_line => 1 },
        'Fake::Policy::Unversed' => { version => q{},        per_line => 0.5 },
    );
    $json = Cpanel::JSON::XS->new->encode( { format => 1, policies => \%entries } );
    IO::Compress::Gzip::gzip( \$json => \my $mixed ) or die 'gzip';
    File::Slurper::Temp::write_binary( $bad, $mixed );
    my $read = App::fperlcritic::Cost->new( file => $bad );
    my @costs;
    foreach my $class ( sort keys %entries ) { push @costs, scalar $read->per_line($class) }
    is( \@costs, [ undef, undef, undef, undef, 0.5 ], 'an entry with no version or no number is left out, and the others kept' );

    $cost->record( 10, { 'Fake::Policy::Cheap' => 0.1 } );
    ok( $cost->save, 'a save replaces such a file' );
    is( App::fperlcritic::Cost->new( file => $bad )->per_line('Fake::Policy::Cheap'), 0.01, 'with one that can be read' );

    my $under = App::fperlcritic::Cost->new( file => "$bad/cost.json.gz" );
    $under->record( 10, { 'Fake::Policy::Cheap' => 0.1 } );
    is( $under->save,                            0,    'save is false when it cannot make the directory' );
    is( $under->per_line('Fake::Policy::Cheap'), 0.01, 'and the process keeps what it measured' );
};

done_testing;
