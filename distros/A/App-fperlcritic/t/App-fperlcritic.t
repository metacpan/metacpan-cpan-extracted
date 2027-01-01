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
use File::Temp   ();
use IO::File     ();
use Perl::Critic ();
use PPI          ();
use Time::HiRes  ();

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

subtest stamp => sub {
    my $dir  = File::Temp->newdir;
    my $file = "$dir/stamped";
    is( App::fperlcritic::stamp($file), undef, 'a file that is not there has no stamp' );

    my $write = sub {
        my ( $path, $text ) = @_;
        my $out = IO::File->new( $path, '>' ) or die "Cannot write $path: $!";
        print {$out} $text;
        $out->close;
        return;
    };
    $write->( $file, 'one' );
    my $first = App::fperlcritic::stamp($file);
    ok( defined $first, 'a file has a stamp' );
    is( App::fperlcritic::stamp($file), $first, 'which stays the same while the file does' );

    $write->( $file, 'four' );
    isnt( App::fperlcritic::stamp($file), $first, 'a write that changes the size changes it' );

    my $same  = App::fperlcritic::stamp($file);
    my $mtime = ( Time::HiRes::stat($file) )[9];
    $write->( "$file.new", 'FOUR' );
    rename "$file.new", $file or die "rename: $!";
    Time::HiRes::utime( $mtime, $mtime, $file ) or die "utime: $!";
    is( ( Time::HiRes::stat($file) )[9], $mtime, 'the replacement has the time of the file that it replaced' );
    isnt( App::fperlcritic::stamp($file), $same, 'and a replace changes it, with the same size, even in the same second' );
};

done_testing;
