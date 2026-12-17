package main;
use 5.020;
use strict;
use warnings;
use autodie qw(open close);
use File::Spec;
use FindBin qw($Bin);
use Test2::V0;

plan( skip_all => 'repository checkout required' )
    if !-e File::Spec->catfile( $Bin, '..', '..', '.git' );

my $root = File::Spec->catdir( $Bin, '..', '..' );
my $doc  = slurp( File::Spec->catfile( $root, 'docs', 'perl.md' ) );
my $path = File::Spec->catfile( $root, 'perl', 'examples', 'example.pl' );

sub slurp {
    my ($file) = @_;
    open my $handle, '<', $file;
    my $text = do { local $/ = undef; <$handle> };
    close $handle;
    return $text;
}

# Given the example, when it runs, then its output equals the text block after the marker.
my $marker = '<!-- expected output of perl/examples/example.pl -->';
my ($block) = $doc =~ /^\Q$marker\E\n```text\n(.*?)^```$/msx;
ok( defined $block, 'the document has the marker and a text block' );
my $lib = File::Spec->catdir( $root, 'perl', 'lib' );
open my $child, '-|', $^X, "-I$lib", $path;
my $output = do { local $/ = undef; <$child> };
close $child;
my @got  = split /\n/msx, $output;
my @want = split /\n/msx, $block // q{};
is( scalar @got, scalar @want, 'the output has the documented number of lines' );

for my $i ( 0 .. ( $#got > $#want ? $#got : $#want ) ) {
    is( $got[$i], $want[$i], 'output line ' . ( $i + 1 ) . ' equals the document' );
}

# Given the document, when its perl block is read, then it equals the script.
my ($code) = $doc =~ /^```perl\n(.*?)^```$/msx;
is( $code, slurp($path), 'the perl block equals the script' );

# Given the module, when the document is read, then it names every exported name.
require Math::RiceMath::Frame;
for my $name (@Math::RiceMath::Frame::EXPORT_OK) {
    ok( index( $doc, "`$name`" ) >= 0, "the document names $name" );
}
done_testing;

1;
