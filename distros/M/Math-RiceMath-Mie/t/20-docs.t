package main;

use strict;
use warnings;
use Test2::V0;
use Carp qw(croak);
use Cwd  qw(abs_path);
use File::Spec;
use FindBin;
use Math::RiceMath::Mie ();

my $dist = abs_path( File::Spec->catdir( $FindBin::Bin, '..' ) );
plan( skip_all => 'repository checkout required' )
    if !-e File::Spec->catfile( $dist, '..', '.git' );
my $script  = File::Spec->catfile( $dist, 'examples', 'example.pl' );
my $doc     = File::Spec->catfile( $dist, '..', 'docs', 'perl.md' );
my $marker  = '<!-- expected output of perl/examples/example.pl -->';
my $fence   = q{```};
my $lib_dir = File::Spec->catdir( $dist, 'lib' );

sub slurp {
    my ($path) = @_;
    open my $handle, '<', $path or croak "Cannot open $path: $!";
    local $/ = undef;
    my $text = <$handle>;
    close $handle or croak "Cannot close $path: $!";
    return $text;
}

# The lines of the fenced block that starts at line $start (the line after the fence).
sub block_from {
    my ( $lines, $start ) = @_;
    my @block;
    for my $i ( $start .. $#{$lines} ) {
        last if $lines->[$i] eq $fence;
        push @block, $lines->[$i];
    }
    return @block;
}

my @doc = split /\n/xms, slurp($doc);

my ($marker_at) = grep { $doc[$_] eq $marker } 0 .. $#doc;
ok( defined $marker_at, 'The document has the output marker' ) or bail_out('no marker');
is( $doc[ $marker_at + 1 ], "${fence}text", 'A text block follows the marker' );
my @expected = block_from( \@doc, $marker_at + 2 );

my ($example_at) = grep { $doc[$_] eq '## Quick start' } 0 .. $#doc;
ok( defined $example_at, 'The document has a Quick start section' ) or bail_out('no quick start');
my ($perl_at) = grep { $_ > $example_at && $doc[$_] eq "${fence}perl" } 0 .. $#doc;
ok( defined $perl_at, 'The Quick start section has a perl block' ) or bail_out('no perl block');
my @shown  = block_from( \@doc, $perl_at + 1 );
my @actual = split /\n/xms, slurp($script);
is( \@shown, \@actual, 'The perl block equals perl/examples/example.pl' );

open my $pipe, '-|', $^X, "-I$lib_dir", $script or croak "Cannot run $script: $!";
my @got = <$pipe>;
ok( close($pipe), 'The example exits with 0' );
chomp @got;
my $top = @got > @expected ? $#got : $#expected;
for my $i ( 0 .. $top ) {
    my $want = $expected[$i];
    my $have = $got[$i];
    next if defined $want && defined $have && $want eq $have;
    $want = defined $want ? $want : '(missing)';
    $have = defined $have ? $have : '(missing)';
    fail( 'Output line ' . ( $i + 1 ) . " differs: expected '$want', got '$have'" );
}
is( scalar @got, scalar @expected, 'The example prints as many lines as the document shows' );

for my $name (@Math::RiceMath::Mie::EXPORT_OK) {
    my $found = grep { index( $_, "`$name`" ) >= 0 } @doc;
    ok( $found, "The document names $name" );
}

done_testing();

1;
