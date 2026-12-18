package main;
use strict;
use warnings;
use Carp qw(croak);
use File::Spec;
use FindBin             qw($Bin);
use Math::RiceMath::Ode ();
require Test2::V0;    # Runtime load keeps perl -c independent of test dependencies.
Test2::V0->import;

# Skip when the tests run from an unpacked tarball.
if ( !-e File::Spec->catfile( $Bin, q{..}, q{..}, '.git' ) ) {
    plan( skip_all => 'repository checkout required' );
}

sub read_text {
    my ($path) = @_;
    open my $fh, '<', $path or croak "Cannot read $path: $!";
    my $text = do { local $/ = undef; <$fh> };
    close $fh or croak "Cannot close $path: $!";
    return $text;
}

my $root   = File::Spec->catdir( $Bin, q{..}, q{..} );
my $doc    = read_text( File::Spec->catfile( $root, 'docs', 'perl.md' ) );
my $script = File::Spec->catfile( $root, 'perl', 'examples', 'example.pl' );

# Given the document, when checked, then its Perl block equals the complete example.
my ($source) = $doc =~ /^```perl\n(package\ main;.*?)^```$/msx;
is( $source, read_text($script), 'document Perl block equals example source' );

# Given the public exports, when the API table is read, then every name is documented.
for my $name (@Math::RiceMath::Ode::EXPORT_OK) {
    like( $doc, qr/`\Q$name\E`/msx, "$name is documented" );
}

# Given the example, when run, then every output line equals the marked document block.
my $marker = '<!-- expected output of perl/examples/example.pl -->';
my ( undef, $section ) = split /\Q$marker\E/msx, $doc, 2;
my ($expected) = ( $section // q{} ) =~ /\A\n```text\n(.*?)^```$/msx;
ok( defined $expected && length $expected, 'marked expected output exists' );
open my $run, '-|', $^X, '-I' . File::Spec->catdir( $root, 'perl', 'lib' ), $script
    or croak "Cannot run example: $!";
my @actual = <$run>;
ok( close($run), 'example exits successfully' );
my @expected = split /(?<=\n)/msx, $expected // q{};
is( scalar @actual, scalar @expected, 'output line count' );

for my $i ( 0 .. $#expected ) {
    is( $actual[$i], $expected[$i], 'example output line ' . ( $i + 1 ) );
}
done_testing();
1;
