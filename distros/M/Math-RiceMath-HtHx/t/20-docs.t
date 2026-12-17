package main;
use 5.020;
use strict;
use warnings;
use autodie;
use English qw(-no_match_vars);
use File::Spec;
use FindBin qw($RealBin);
use Test2::V0;
use Math::RiceMath::HtHx ();

plan skip_all => 'repository checkout required'
    if !-e File::Spec->catfile( $RealBin, '..', '..', '.git' );

sub read_text {
    my ($path) = @_;
    open my $file, '<', $path;
    my $text = do { local $INPUT_RECORD_SEPARATOR = undef; <$file> };
    close $file;
    return $text;
}

# Given the document and example, when compared, then code and output agree.
my $root   = File::Spec->catdir( $RealBin, '..', '..' );
my $doc    = read_text( File::Spec->catfile( $root, 'docs', 'perl.md' ) );
my $script = File::Spec->catfile( $root, 'perl', 'examples', 'example.pl' );
my ($code) = $doc =~ /^```perl\n(.*?)^```/msx;
is( $code, read_text($script), 'document Perl block equals example script' );
my $marker = '<!-- expected output of perl/examples/example.pl -->';
my ($expected) = $doc =~ /\Q$marker\E\n```text\n(.*?)^```/msx;
ok( defined $expected, 'document has marked expected output block' );
open my $process, '-|', $EXECUTABLE_NAME, '-I', File::Spec->catdir( $root, 'perl', 'lib' ), $script;
my $output = do { local $INPUT_RECORD_SEPARATOR = undef; <$process> };
close $process;
is( $CHILD_ERROR, 0, 'example exits successfully' );
my @expected = split /\n/x, $expected // q{}, -1;
my @actual   = split /\n/x, $output, -1;
is( scalar @actual, scalar @expected, 'example output line count' );

for my $index ( 0 .. $#expected ) {
    is( $actual[$index], $expected[$index], 'example output line ' . ( $index + 1 ) );
}

# Given optional exports, when reading the API table, then every name is present.
for my $name (@Math::RiceMath::HtHx::EXPORT_OK) {
    like( $doc, qr/`\Q$name\E`/x, "document names $name" );
}
done_testing;
1;
