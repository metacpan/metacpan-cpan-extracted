package main;

use strict;
use warnings;
use Test2::V0;
use Carp qw(croak);
use File::Spec;
use FindBin;

my $root     = File::Spec->catdir( $FindBin::Bin, File::Spec->updir );
my $doc_file = File::Spec->catfile( $root, File::Spec->updir, 'docs', 'perl.md' );
my $script   = File::Spec->catfile( $root, 'examples', 'example.pl' );
my $lib      = File::Spec->catdir( $root, 'lib' );

sub slurp {
    my ($path) = @_;
    open my $fh, '<', $path or croak "cannot open $path: $!";
    local $/ = undef;
    my $text = <$fh>;
    close $fh or croak "cannot close $path: $!";
    return $text;
}

plan( skip_all => 'repository checkout required' )
    if !-e $doc_file || !-e File::Spec->catfile( $root, 'Makefile.PL' );

my $doc  = slurp($doc_file);
my $code = slurp($script);

my ($perl_block) = $doc =~ m{example[.]pl`[.]\n\n```perl\n(.*?)^```\n}msx;
is( $perl_block, $code, 'the perl block of the document equals the script' );

my $marker = '<!-- expected output of perl/examples/example.pl -->';
my ($expected) = $doc =~ m{\Q$marker\E\n\n```text\n(.*?)^```\n}msx;
ok( defined $expected, 'the document has the marker and a text block' );

open my $pipe, '-|', $^X, "-I$lib", $script or croak "cannot run $script: $!";
my $output = do { local $/ = undef; <$pipe> };
ok( close($pipe), 'the example exits with status 0' );

my @want = split /\n/x, $expected // q{};
my @got  = split /\n/x, $output;
for my $i ( 0 .. ( @want > @got ? $#want : $#got ) ) {
    is( $got[$i], $want[$i], 'output line ' . ( $i + 1 ) . ' equals the document' );
}

my $example_count = 0;
my $fence         = q{```};
my $head          = qr{^${fence}perl\n}msx;
my $mark          = qr{^$fence\n\n<!--\hexample\houtput\h-->\n\n${fence}text\n}msx;
my $pair          = qr{$head((?:(?!$fence).)*?)$mark(.*?)^$fence\n}msx;
while ( $doc =~ m{$pair}gx ) {
    my ( $program, $want_text ) = ( $1, $2 );
    $example_count++;
    open my $run_fh, '-|', $^X, "-I$lib", '-e', $program or croak "cannot run example: $!";
    my $got_text = do { local $/ = undef; <$run_fh> };
    ok( close($run_fh), "page example $example_count exits with status 0" );
    is( $got_text, $want_text, "page example $example_count prints what the page shows" );
}
ok( $example_count >= 10, 'the page has an example for each function' );

require Math::RiceMath::Uncertain;
for my $name (@Math::RiceMath::Uncertain::EXPORT_OK) {
    ok( index( $doc, "`$name`" ) >= 0, "the document names $name" );
}

done_testing;

1;
