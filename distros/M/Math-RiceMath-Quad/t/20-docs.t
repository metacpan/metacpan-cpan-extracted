package main;
use strict;
use warnings;
use Test2::V0;
use Carp qw(croak);
use File::Spec;
use File::Temp;
use Cwd     qw(abs_path);
use FindBin qw($Bin);

BEGIN {
    plan( skip_all => 'docs/perl.md (outside perl/) not present: repository checkout required' )
        if !-f File::Spec->catfile( $Bin, File::Spec->updir, File::Spec->updir, qw(docs perl.md) );
}
use lib "$Bin/lib";
use RiceMathProbe;

BEGIN {
    my $why = RiceMathProbe::missing_platypus();
    plan( skip_all => $why ) if $why;
}
use Math::RiceMath::Quad;

# Given no native library, the examples cannot run: skip the file with the reason.
my $native = eval { Math::RiceMath::Quad::FFI::find_library() };
skip_all('native library not present: build it or set RICEMATH_QUAD_LIB') if !$native;

sub read_text {
    my ($path) = @_;
    open my $fh, '<', $path or croak "$path: $!";
    my $text = do { local $/ = undef; <$fh> };
    close $fh or croak "close $path: $!";
    return $text;
}

my $doc    = File::Spec->catfile( $Bin, qw(.. .. docs perl.md) );
my $script = File::Spec->catfile( $Bin, qw(.. examples example.pl) );
ok( -f $doc,    'Given the checkout, the Perl guide exists' );
ok( -f $script, 'Given the checkout, the example exists' );
if ( !-f $doc || !-f $script ) { done_testing; exit; }
my $text = read_text($doc);
my ($source) = $text =~ m{^```perl\n(.*?)^```$}gmsx;
is( $source, read_text($script), 'The Perl block equals the checked script' );
my $marker = '<!-- expected output of perl/examples/example.pl -->';
my ( undef, $tail ) = split /\Q$marker\E/msx, $text, 2;
my ($expected) = ( $tail // q{} ) =~ m{\A\n```text\n(.*?)^```$}msx;
ok( defined $expected, 'The marked expected output block exists' );

open my $child, '-|', $^X, '-I', abs_path( File::Spec->catdir( $Bin, qw(.. lib) ) ), $script
    or croak "run example: $!";
my $actual = do { local $/ = undef; <$child> };
ok( close($child), 'The example exits successfully' );
my @expected = split /\n/msx, $expected // q{}, -1;
my @actual   = split /\n/msx, $actual   // q{}, -1;
is( scalar @actual, scalar @expected, 'Output line counts match' );
for my $i ( 0 .. $#expected ) {
    is( $actual[$i], $expected[$i], 'Example output line ' . ( $i + 1 ) );
}
like( $text, qr{`\Q$_\E`}msx, "Export $_ appears in the guide" )
    for @Math::RiceMath::Quad::EXPORT_OK;

# Each function section: a perl block, then a text block with its output.
my ($functions) = $text =~ m{^\#\#\ Functions\n(.*?)^\#\#\ Errors\n}msx;
my @examples = ( $functions // q{} ) =~ m{^```perl\n(.*?)^```\n\n```text\n(.*?)^```$}gmsx;
cmp_ok( scalar(@examples) / 2, q{>=}, 14, 'Each function section has an example' );
my $lib = abs_path( File::Spec->catdir( $Bin, qw(.. lib) ) );
while ( my ( $code, $want ) = splice @examples, 0, 2 ) {
    my ($name) = $want =~ m{\A(\w+):}msx;
    my $dir    = File::Temp->newdir;
    my $path   = File::Spec->catfile( $dir->dirname, 'example.pl' );
    open my $out, '>', $path or croak "$path: $!";
    print {$out} "use strict;\nuse warnings;\n$code" or croak "write $path: $!";
    close $out                                       or croak "close $path: $!";
    open my $run, '-|', $^X, '-I', $lib, $path or croak "run $name: $!";
    my $got = do { local $/ = undef; <$run> };
    ok( close($run), "Example $name exits successfully" );
    is( $got, $want, "Example $name prints the text on the page" );
}
done_testing;
1;
