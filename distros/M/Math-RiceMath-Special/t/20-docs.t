package main;

use 5.020;
use strict;
use warnings;
use autodie;

use Test2::V0;
use File::Spec;
use FindBin qw($Bin);

skip_all('repository checkout required')
    if !-e File::Spec->catfile( $Bin, '..', '..', '.git' );

my $dist   = File::Spec->catdir( $Bin,  '..' );
my $root   = File::Spec->catdir( $dist, '..' );
my $script = File::Spec->catfile( $dist, 'examples', 'example.pl' );
my $doc    = File::Spec->catfile( $root, 'docs',     'perl.md' );
my $marker = '<!-- expected output of perl/examples/example.pl -->';

sub read_file {
    my ($path) = @_;
    open my $handle, '<', $path;
    local $/ = undef;
    my $text = <$handle>;
    close $handle;
    return $text;
}

my $text = read_file($doc);

# Given the example, when run, then its output equals the text block after the marker.
open my $pipe, '-|', $^X, "-I$dist/lib", $script;
my $output = do { local $/ = undef; <$pipe> };
close $pipe;
is( $?, 0, 'example exits 0' );
my $at = index $text, $marker;
ok( $at >= 0, 'document has the output marker' );
my ($expected) = substr( $text, $at + length $marker ) =~ /\A\s*```text\n(.*?)```/xms;
ok( defined $expected, 'text block follows the marker' );
my @got  = split /\n/xms, $output;
my @want = split /\n/xms, $expected // q{};

for my $i ( 0 .. ( @got > @want ? $#got : $#want ) ) {
    is( $got[$i], $want[$i], 'output line ' . ( $i + 1 ) );
}

# Given the document, when its perl block is read, then it equals the script.
my ($block) = $text =~ /```perl\n(\#!.*?)```/xms;
is( $block, read_file($script), 'perl block equals the script' );

# Given the module, when its export list is read, then the document names every name.
require Math::RiceMath::Special;
my @missing = grep { index( $text, "`$_`" ) < 0 } @Math::RiceMath::Special::EXPORT_OK;
is( \@missing, [], 'document names every EXPORT_OK name' );

# Given each function example of the document, when its code runs, then its output equals the text block after it.
Math::RiceMath::Special->import(@Math::RiceMath::Special::EXPORT_OK);
my $examples   = 0;
my $call_block = qr/```perl\n(printf\ "%[.]10g\\n",\ (\w+)\([^\n]*\);)\n```\n\n/xms;
my $text_block = qr/```text\n(.*?)```/xms;
while ( $text =~ /$call_block$text_block/gxms ) {
    my ( $code, $name, $want ) = ( $1, $2, $3 );
    my $got = q{};
    ( my $capture = $code ) =~ s/\Aprintf\b/\$got = sprintf/xms;
    my $okay = eval "$capture; 1";    ## no critic (BuiltinFunctions::ProhibitStringyEval) -- Replay a document example.
    ok( $okay, "example of $name runs" );
    is( $got, $want, "example of $name matches the document" );
    $examples++;
}
is( $examples, scalar @Math::RiceMath::Special::EXPORT_OK / 2, 'every function has one example' );

done_testing;

1;
