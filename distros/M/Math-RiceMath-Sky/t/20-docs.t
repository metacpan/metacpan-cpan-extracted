package main;

use strict;
use warnings;
use Carp qw(croak);
use Test2::V0;
use File::Spec ();
use FindBin    ();
use Math::RiceMath::Sky;

my $root = File::Spec->catdir( $FindBin::Bin, File::Spec->updir, File::Spec->updir );
plan( skip_all => 'repository checkout required' )
    if !-e File::Spec->catfile( $root, '.git' );

sub read_text {
    my ($path) = @_;
    open my $fh, '<', $path or croak "$path: $!";
    local $/ = undef;
    my $text = <$fh>;
    close $fh or croak "$path: $!";
    return $text;
}

my $document = read_text( File::Spec->catfile( $root, 'docs', 'perl.md' ) );
my $example  = File::Spec->catfile( $root, 'perl', 'examples', 'example.pl' );
my ($code)   = $document =~ / ^```perl\n (package[ ]main;.*?) ^```\s*$ /msx;
is( $code, read_text($example), 'Perl block equals the example script' );

my $marker         = '<!-- expected output of perl/examples/example.pl -->';
my ($after_marker) = $document                =~ /\Q$marker\E(.*)/msx;
my ($expected)     = ( $after_marker // q{} ) =~ / \A\s*```text\n (.*?) ^```\s*$ /gmsx;
ok( defined $expected, 'expected output marker has a text block' );
open my $run, '-|', $^X, '-I' . File::Spec->catdir( $root, 'perl', 'lib' ), $example
    or croak "run example: $!";
my $actual = do { local $/ = undef; <$run> };
ok( close($run), 'example exits successfully' );
is( $actual, $expected, 'example output equals the documented text block' );
my @actual_lines   = split /\n/msx, $actual   // q{}, -1;
my @expected_lines = split /\n/msx, $expected // q{}, -1;
my $last_index     = $#actual_lines > $#expected_lines ? $#actual_lines : $#expected_lines;

for my $index ( 0 .. $last_index ) {
    is( $actual_lines[$index], $expected_lines[$index], 'example output line ' . ( $index + 1 ) );
}
for my $name (@Math::RiceMath::Sky::EXPORT_OK) {
    like( $document, qr/^\|\s*\[?`\Q$name\E`/msx, "API table documents $name" );
}

# Every example block of the page (a perl block directly followed by a text block) is run;
# its output must equal the text block.
my $body  = qr/(?:(?!```)[^\n]*\n)*/msx;
my $fence = qr/^```/msx;
my @pairs = $document =~ /$fence perl\n ($body) $fence \n\n $fence text\n ($body) $fence/gmsx;
cmp_ok( scalar(@pairs), q{>=}, 29, 'page has the example blocks' );
my $block_number = 0;
while ( my ( $source, $want ) = splice @pairs, 0, 2 ) {
    $block_number++;
    open my $pipe, '-|', $^X, '-I' . File::Spec->catdir( $root, 'perl', 'lib' ), '-e', $source
        or croak "run block $block_number: $!";
    my $got = do { local $/ = undef; <$pipe> };
    ok( close($pipe), "example block $block_number exits successfully" );
    is( $got, $want, "example block $block_number output equals the page" );
}

done_testing;

1;
