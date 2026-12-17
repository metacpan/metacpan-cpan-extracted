#!/usr/bin/env perl

use 5.020;
use strict;
use warnings;

use Carp    qw(croak);
use English qw(-no_match_vars);
use File::Spec;
use FindBin qw($Bin);

require Test2::V0;
Test2::V0->import();
plan( skip_all => 'repository checkout required' )
    if !-e File::Spec->catdir( $Bin, '..', '..', '.git' );
require Math::RiceMath::PlatesShells;

sub read_text {
    my ($path) = @_;
    open my $handle, '<', $path or croak "Cannot open $path: $OS_ERROR";
    local $INPUT_RECORD_SEPARATOR = undef;
    my $text = <$handle>;
    close $handle or croak "Cannot close $path: $OS_ERROR";
    return $text;
}

# Given the documented example, when run, then its source and output match the document.
my $root     = File::Spec->catdir( $Bin, '..', '..' );
my $script   = File::Spec->catfile( $root, 'perl', 'examples', 'example.pl' );
my $doc      = read_text( File::Spec->catfile( $root, 'docs', 'perl.md' ) );
my ($source) = $doc =~ /^\#\# [ ]Quick [ ]start\n.*?```perl\n(.*?)^```/xms;
is( $source, read_text($script), 'Documented Perl block equals example.pl' );
my $marker = '<!-- expected output of perl/examples/example.pl -->';
my ( $before, $expected ) = $doc =~ /\A(.*?\Q$marker\E\s*```text\n)(.*?)^```/xms;
ok( defined $expected, 'Expected output marker and text block exist' );
open my $child, '-|', $EXECUTABLE_NAME, '-I' . File::Spec->catdir( $root, 'perl', 'lib' ), $script
    or croak "Cannot run example: $OS_ERROR";
my @actual  = <$child>;
my $success = close $child;
ok( $success, 'Example exits successfully' );

if ( defined $expected ) {
    my @expected = split /(?<=\n)/xms, $expected;
    is( scalar @actual, scalar @expected, 'Example output line count' );
    my $line = 1 + ( $before =~ tr/\n/\n/ );
    for my $index ( 0 .. $#expected ) {
        is( $actual[$index], $expected[$index], 'docs/perl.md line ' . ( $line + $index ) );
    }
}

# Given all optional exports, when the API table is read, then every name is documented.
my ($api) = $doc =~ /^\#\# [ ]Functions\n(.*?)^\#\# [ ]Errors/xms;
for my $name (@Math::RiceMath::PlatesShells::EXPORT_OK) {
    like( $api // q{}, qr/`\Q$name\E`/xms, "API documents $name" );
}

done_testing();
