package main;

use strict;
use warnings;
use Carp qw(croak);
use Test2::V0;
use FindBin    qw($Bin);
use File::Spec ();

my $root   = File::Spec->catdir( $Bin, File::Spec->updir );
my $script = File::Spec->catfile( $root, 'examples', 'example.pl' );
my $doc    = File::Spec->catfile( $root, File::Spec->updir, 'docs', 'perl.md' );

skip_all(q{repository checkout required}) if !-e $doc;

sub slurp {
    my ($path) = @_;
    open my $fh, '<', $path or croak "$path: $!";
    local $/ = undef;
    my $text = <$fh>;
    close $fh or croak "close: $!";
    return $text;
}

my $text   = slurp($doc);
my $source = slurp($script);

# Given the example script, when run, then its output equals the text block after the marker.
my $marker = '<!-- expected output of perl/examples/example.pl -->';
my ($block) = $text =~ m{\Q$marker\E\s*```text\n(.*?)```}msx;
ok( defined $block, 'the document has the marker and a text block' );

my $lib = File::Spec->catdir( $root, 'lib' );
open my $ph, '-|', $^X, "-I$lib", $script or croak "run: $!";
my $out = do { local $/ = undef; <$ph> };
close $ph;
is( $? >> 8, 0, 'the example exits 0' );
my @got  = split /\n/msx, $out;
my @want = split /\n/msx, defined $block ? $block : q{};
for my $i ( 0 .. ( @got > @want ? $#got : $#want ) ) {
    is( $got[$i], $want[$i], 'output line ' . ( $i + 1 ) . ' equals the document' );
}

# Given the document, when read, then its perl block equals the script.
my ($code) = $text =~ m{```perl\n(.*?)```}msx;
is( $code, $source, 'the perl block equals perl/examples/example.pl' );

# Given the module, when read, then the document names every name of @EXPORT_OK.
require Math::RiceMath::FiniteMath;
my @missing = grep { $text !~ m{`\Q$_\E`}msx } @Math::RiceMath::FiniteMath::EXPORT_OK;
is( \@missing, [], 'the document names every exported name' );

done_testing;

1;
