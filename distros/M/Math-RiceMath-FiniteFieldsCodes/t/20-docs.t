package main;

use strict;
use warnings;
use Carp qw(croak);
use File::Spec;
use File::Temp                        ();
use FindBin                           qw($Bin);
use Math::RiceMath::FiniteFieldsCodes ();
require Test2::V0;

sub read_text {
    my ($path) = @_;
    open my $handle, '<', $path or croak "Cannot open $path: $!";
    my $text = do { local $/ = undef; <$handle> };
    close $handle or croak "Cannot close $path: $!";
    return $text;
}

Test2::V0::plan( skip_all => 'repository checkout required' )
    if !-f File::Spec->catfile( $Bin, '..', '..', 'docs', 'perl.md' );

my $root     = File::Spec->catdir( $Bin, '..', '..' );
my $doc      = read_text( File::Spec->catfile( $root, 'docs', 'perl.md' ) );
my $example  = File::Spec->catfile( $Bin, '..', 'examples', 'example.pl' );
my ($quick)  = $doc              =~ /^\#\#[ ]Quick[ ]start\n(.*?)^\#\#[ ]Functions/xms;
my ($source) = ( $quick // q{} ) =~ /```perl\n(.*?)```/xms;
Test2::V0::is( $source, read_text($example), 'Document Perl block equals example script' );
my $marker         = '<!-- expected output of perl/examples/example.pl -->';
my $marker_at      = index $doc, $marker;
my $output_section = $marker_at < 0 ? q{} : substr $doc, $marker_at + length $marker;
my ($expected)     = $output_section =~ /\A\s*```text\n(.*?)```/xms;
Test2::V0::ok( defined $expected, 'Expected output marker and text block exist' );
open my $run, '-|', $^X, '-I' . File::Spec->catdir( $Bin, '..', 'lib' ), $example
    or croak "Cannot run example: $!";
my $actual = do { local $/ = undef; <$run> };
Test2::V0::ok( close($run), 'Example exits successfully' );
Test2::V0::is( $actual, $expected, 'Example output equals document exactly' );
my @actual_lines   = split /\n/xms, $actual;
my @expected_lines = split /\n/xms, $expected // q{};

for my $i ( 0 .. $#expected_lines ) {
    Test2::V0::is( $actual_lines[$i], $expected_lines[$i], 'Example output line ' . ( $i + 1 ) );
}
for my $name (@Math::RiceMath::FiniteFieldsCodes::EXPORT_OK) {
    Test2::V0::like( $doc, qr/\b\Q$name\E\b/xms, "API documents $name" );
}
my @pairs = $doc =~ /```perl\n((?:(?!```).)*)```\n\n```text\n((?:(?!```).)*)```/xmsg;
Test2::V0::ok( @pairs >= 130, 'Page has an example block and an output block for each function' );
my $number = 0;
while ( my ( $code, $want ) = splice @pairs, 0, 2 ) {
    $number++;
    my $dir  = File::Temp::tempdir( CLEANUP => 1 );
    my $file = File::Spec->catfile( $dir, 'page_example.pl' );
    open my $out, '>', $file or croak "Cannot write $file: $!";
    print {$out} $code or croak "Cannot write $file: $!";
    close $out         or croak "Cannot close $file: $!";
    open my $example_run, '-|', $^X, '-I' . File::Spec->catdir( $Bin, '..', 'lib' ), $file
        or croak "Cannot run page example $number: $!";
    my $got = do { local $/ = undef; <$example_run> };
    Test2::V0::ok( close($example_run), "Page example $number exits successfully" );
    Test2::V0::is( $got, $want, "Page example $number output equals the text block" );
}
Test2::V0::done_testing();

1;
