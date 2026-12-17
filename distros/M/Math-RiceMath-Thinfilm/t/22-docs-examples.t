package main;

use strict;
use warnings;

use Carp       qw(croak);
use English    qw( -no_match_vars );
use File::Temp qw(tempfile);
use FindBin    qw($Bin);
use lib "$Bin/../lib";

require Test2::V0;
Test2::V0->import;
skip_all('repository checkout required') if !-e "$Bin/../../.git";
require Math::RiceMath::Thinfilm;

sub read_file {
    my ($path) = @_;
    open my $handle, '<', $path or croak "Cannot open $path: $OS_ERROR";
    local $INPUT_RECORD_SEPARATOR = undef;
    my $text = <$handle>;
    close $handle or croak "Cannot close $path: $OS_ERROR";
    return $text;
}

# Given each marked example in the page, when it runs, then its output equals the block after it.
my $document = read_file("$Bin/../../docs/perl.md");
my $marker   = qr{<!--\sexample:\s([\w-]+)\s-->\n}xms;
my $program  = qr{```perl\n(.*?)^```\n}xms;
my $output   = qr{\nOutput:\n\n```text\n(.*?)^```}xms;
my @examples = $document =~ m{$marker$program$output}xmsg;
ok( scalar @examples >= 3 * 31,
    'The page has an example for each of 30 functions and the error program' );

while ( my ( $name, $source, $expected ) = splice @examples, 0, 3 ) {
    my ( $handle, $file ) = tempfile( SUFFIX => '.pl', UNLINK => 1 );
    print {$handle} $source or croak "Cannot write $file: $OS_ERROR";
    close $handle           or croak "Cannot close $file: $OS_ERROR";
    open my $pipe, '-|', $EXECUTABLE_NAME, "-I$Bin/../lib", $file
        or croak "Cannot run example $name: $OS_ERROR";
    my $actual = do { local $INPUT_RECORD_SEPARATOR = undef; <$pipe> };
    my $closed = close $pipe;
    ok( $closed, "Example $name exits successfully" );
    is( $actual, $expected, "Example $name prints the documented output" );
}

# Given the 30 crate functions, when the page is read, then each has its own section.
my @names = qw(
    brewster_angle critical_angle refraction_angle tristimulus chromaticity cielab
    ellipsometric_angles pseudo_dielectric film_reflection film_transmission film_reflectance
    film_transmittance normal_index fresnel_reflection fresnel_transmission interface_reflectance
    interface_transmittance internal_transmittance cascade_reflectance cascade_transmittance
    slab_reflectance slab_transmittance quarter_wave_thickness bragg_reflectance bragg_bandwidth
    stack_reflection stack_transmission stack_reflectance stack_transmittance stack_absorptance
);

for my $name (@names) {
    like( $document, qr{^[#]{4}\s`\Q$name\E`\n}xms, "Section for $name" );
}

done_testing();

1;
