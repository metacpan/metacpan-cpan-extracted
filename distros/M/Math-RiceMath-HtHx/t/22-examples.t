package main;
use 5.020;
use strict;
use warnings;
use autodie;
use English qw(-no_match_vars);
use File::Spec;
use File::Temp qw(tempfile);
use FindBin    qw($RealBin);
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

# Given each Perl block of a function section in docs/perl.md, when it runs,
# then its output equals the text block after it.
my $root  = File::Spec->catdir( $RealBin, '..', '..' );
my $doc   = read_text( File::Spec->catfile( $root, 'docs', 'perl.md' ) );
my $lib   = File::Spec->catdir( $root, 'perl', 'lib' );
my @pairs = $doc =~ /^```perl\n(.*?)^```\n\n(?:[^\n`]*\n+){0,3}```text\n(.*?)^```/gmsx;
is( scalar(@pairs) / 2, 39, 'two quick-start programs and 37 function examples' );

while ( my ( $code, $expected ) = splice @pairs, 0, 2 ) {
    my ( $handle, $name ) = tempfile( 'docexampleXXXXXX', TMPDIR => 1, UNLINK => 1 );
    print {$handle} $code;
    close $handle;
    open my $process, '-|', $EXECUTABLE_NAME, '-I', $lib, $name;
    my $output = do { local $INPUT_RECORD_SEPARATOR = undef; <$process> };
    close $process;
    my ($first) = split /\n/x, $code;
    is( $output, $expected, "output of the example that starts with: $first" );
}

# Given the function sections, when counted, then each label appears once per function.
for my $label (
    '**In plain words:**',
    '- **Call:**',
    '- **Inputs:**',
    '- **Result:**',
    '- **Errors:**',
    '- **Example:**',
    '- **Method:**'
    )
{
    is( scalar( () = $doc =~ /\Q$label\E/gx ), 37, "label $label appears 37 times" );
}
done_testing;
1;
