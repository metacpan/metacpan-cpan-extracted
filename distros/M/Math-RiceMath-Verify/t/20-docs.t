package main;

use 5.020;
use strict;
use warnings;

use Carp    qw(croak);
use English qw(-no_match_vars $EXECUTABLE_NAME $CHILD_ERROR $INPUT_RECORD_SEPARATOR);
use File::Spec;
use FindBin qw($Bin);
require Test2::V0;
Test2::V0->import;

my $dist = File::Spec->catdir( $Bin,  q{..} );
my $root = File::Spec->catdir( $dist, q{..} );
skip_all(q{repository checkout required})
    if !-e File::Spec->catfile( $Bin, q{..}, q{..}, q{.git} );

sub slurp {
    my ($path) = @_;
    open my $input, q{<}, $path or croak "Cannot open $path: $!";
    local $INPUT_RECORD_SEPARATOR = undef;
    my $text = <$input>;
    close $input or croak "Cannot close $path: $!";
    return $text;
}

my $script   = File::Spec->catfile( $dist, q{examples}, q{example.pl} );
my $document = slurp( File::Spec->catfile( $root, q{docs}, q{perl.md} ) );

# Given the example, when it runs, then its output equals the text block after the marker.
my $lib = File::Spec->catdir( $dist, q{lib} );
open my $run, q{-|}, $EXECUTABLE_NAME, "-I$lib", $script or croak "Cannot run example: $!";
my @got = <$run>;
close $run or croak "Example failed with status $CHILD_ERROR";
my $marker = q{<!-- expected output of perl/examples/example.pl -->};
my ($block) = $document =~ /^\Q$marker\E\n```text\n(.*?)^```$/msx;
ok( defined $block, q{document has the marker and a text block} );
my @want = split /^/msx, $block // q{};
is( scalar @got, scalar @want, q{output and document have the same line count} );

for my $i ( 0 .. ( @got > @want ? $#got : $#want ) ) {
    is( $got[$i], $want[$i], 'output line ' . ( $i + 1 ) . ' equals the document' );
}

# Given the document, when its perl block is read, then it equals the script.
my ($code) = $document =~ /^```perl\n(.*?)^```$/msx;
is( $code, slurp($script), q{the perl block equals perl/examples/example.pl} );

# Given the module, when the document is read, then it names every exported name.
require Math::RiceMath::Verify;
for my $name (@Math::RiceMath::Verify::EXPORT_OK) {
    like( $document, qr/`\Q$name\E`/msx, "document names $name" );
}
like(
    $document,
    qr/\#\#[ ]no[ ]critic[ ]\(Policy::Name\)[ ]--[ ]reason/msx,
    q{document shows the lint exception syntax}
);

done_testing();

1;
