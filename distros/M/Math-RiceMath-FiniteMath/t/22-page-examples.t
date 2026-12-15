package main;

use strict;
use warnings;
use Carp qw(croak);
use Test2::V0;
use FindBin    qw($Bin);
use File::Spec ();
use File::Temp qw(tempfile);

my $root = File::Spec->catdir( $Bin,  File::Spec->updir );
my $lib  = File::Spec->catdir( $root, 'lib' );
my $doc  = File::Spec->catfile( $root, File::Spec->updir, 'docs', 'perl.md' );

skip_all(q{repository checkout required}) if !-e $doc;

open my $dfh, '<', $doc or croak "$doc: $!";
my $text = do { local $/ = undef; <$dfh> };
close $dfh or croak "close: $!";

# Given each perl block of the page followed by a text block, when it runs, then its output equals the text block.
my $code_open = qr{```perl\n(.*?)```\n\n}msx;
my $between   = qr{(?:[^\n`]*\n\n)*?(?:<!--[^\n]*-->\n\n)?}msx;
my $text_open = qr{```text\n(.*?)```}msx;
my @pairs     = $text =~ m{$code_open$between$text_open}msxg;
ok( @pairs >= 2 * 44, 'the page has an example for each function and the quick start' );

my $count = 0;
while ( my ( $code, $want ) = splice @pairs, 0, 2 ) {
    $count++;
    my ( $fh, $file ) = tempfile( 'pageexampleXXXXXX', SUFFIX => '.pl', TMPDIR => 1, UNLINK => 1 );
    print {$fh} $code or croak "write: $!";
    close $fh         or croak "close: $!";
    open my $ph, '-|', $^X, "-I$lib", $file or croak "run: $!";
    my $got = do { local $/ = undef; <$ph> };
    close $ph;
    is( $got, $want, "example $count prints the text block of the page" );
}

done_testing;

1;
