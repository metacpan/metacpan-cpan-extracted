#!perl
use 5.014;
use strict;
use warnings FATAL => 'all';
use re '/aa';

=head1 NAME

t/App-fperlcritic.t - a check with the speedups against a check without them

=head1 DESCRIPTION

Every policy of the core theme checks the source of a small module of PPI twice
in one process: before the install and after it.  The violations must be the
same.  The source goes in as a string, with no file name, so a policy that
reads the distribution of a file finds none.  The distribution of an installed
module is the whole library of Perl.

=cut

use Test2::V1 -i;
use Test2::Plugin::NoWarnings;
use IO::File     ();
use Perl::Critic ();
use PPI          ();

use App::fperlcritic;

my $original_find = PPI::Node->can('find');

my $handle = IO::File->new( $INC{'PPI/Statement/Sub.pm'}, '<' ) or die "Cannot read the fixture: $!";
my $source = do { local $/; <$handle> };
$handle->close;

my $violations = sub {
    my $critic = Perl::Critic->new( -profile => q{}, -severity => 1, -theme => 'core' );
    my @found;
    foreach my $violation ( $critic->critique( \$source ) ) {
        push @found, join "\t", $violation->policy, $violation->line_number, $violation->column_number, $violation->description;
    }
    return \@found;
};

subtest install => sub {
    my $before = $violations->();
    ok( scalar @$before, 'the check without the speedups finds violations to compare' );

    ok( App::fperlcritic::->install,              'install returns true' );
    ok( PPI::Node->can('find') != $original_find, 'install replaces the find of PPI' );

    # Only Perl::Critic::Distribution 0.008 and later take a runner.
    if ( Perl::Critic::Distribution->can('runner') ) {
        is( Perl::Critic::Distribution->runner, \&App::fperlcritic::Runner::run, 'and sets the runner of the collectors' );
    }

    is( $violations->(), $before, 'the check with the speedups finds the same violations' );
};

done_testing;
