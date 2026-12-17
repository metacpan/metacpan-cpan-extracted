package main;

use strict;
use warnings;

use Carp    qw(croak);
use English qw( -no_match_vars );
use FindBin qw($Bin);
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

# Given the example, when run, then the document has its source and each output line.
my $document = read_file("$Bin/../../docs/perl.md");
my $script   = read_file("$Bin/../examples/example.pl");
my $program  = '<!-- program: perl/examples/example.pl -->';
my ($source) = $document =~ m{\Q$program\E\s*```perl\n(.*?)^```}xms;
is( $source, $script, 'The documented Perl block equals the example script' );
my $marker = '<!-- expected output of perl/examples/example.pl -->';
my ($expected) = $document =~ m{\Q$marker\E\s*```text\n(.*?)^```}xms;
ok( defined $expected, 'The marked expected output block exists' );
open my $pipe, '-|', $EXECUTABLE_NAME, "-I$Bin/../lib", "$Bin/../examples/example.pl"
    or croak "Cannot run example: $OS_ERROR";
my @actual = <$pipe>;
my $closed = close $pipe;
ok( $closed, 'The example exits successfully' );
my @expected = split /\n/xms, $expected // q{};
is( scalar @actual, scalar @expected, 'Example output line count' );

for my $line ( 0 .. $#expected ) {
    is( $actual[$line], "$expected[$line]\n", 'Example output line ' . ( $line + 1 ) );
}

# Given the public exports, when documented, then each appears in an API table row.
for my $name (@Math::RiceMath::Thinfilm::EXPORT_OK) {
    like( $document, qr{^\|[^|\n]*`\Q$name\E`[^|\n]*\|}xms, "API documents $name" );
}

done_testing();

1;
