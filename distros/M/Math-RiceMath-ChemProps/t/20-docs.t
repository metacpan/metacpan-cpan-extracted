package main;

use strict;
use warnings;
use Test2::V0;
use Carp       qw(croak);
use File::Spec ();
use FindBin    ();
use lib File::Spec->catdir( $FindBin::Bin, File::Spec->updir, 'lib' );
use Math::RiceMath::ChemProps ();

plan( skip_all => 'repository checkout required' )
    if !-f File::Spec->catfile( $FindBin::Bin, File::Spec->updir, File::Spec->updir, 'Cargo.toml' );

sub slurp {
    my ($path) = @_;
    open my $fh, '<', $path or croak "$path: $!";
    my $text = do { local $/ = undef; <$fh> };
    close $fh or croak "close $path: $!";
    return $text;
}

my $dist   = File::Spec->rel2abs( File::Spec->catdir( $FindBin::Bin, File::Spec->updir ) );
my $doc    = slurp( File::Spec->catfile( $dist, File::Spec->updir, 'docs', 'perl.md' ) );
my $script = File::Spec->catfile( $dist, 'examples', 'example.pl' );

# Given the user document, when extracting its Perl block, then it is the runnable script.
my @scripts     = $doc =~ /^```perl\n(.*?)^```[ ]*$/gmsx;
my $script_text = slurp($script);
is( scalar( grep { $_ eq $script_text } @scripts ),
    1, 'documented Perl block equals examples/example.pl' );

# Given the module exports, when reading the API table, then every exact name is listed.
for my $name (@Math::RiceMath::ChemProps::EXPORT_OK) {
    like( $doc, qr/^\|[^\n]*`\Q$name\E`/msx, "API table documents $name" );
}

# Given the example, when executed, then every output line equals the marked document block.
my $marker  = '<!-- expected output of perl/examples/example.pl -->';
my @outputs = $doc =~ /\Q$marker\E\n\n```text\n(.*?)^```[ ]*$/gmsx;
is( scalar @outputs, 1, 'one marked expected output block' );
open my $child, '-|', $^X, '-I' . File::Spec->catdir( $dist, 'lib' ), $script
    or croak "run example: $!";
my @actual = <$child>;
my $closed = close $child;
is( $?, 0, 'example exits successfully' );
ok( $closed, 'example pipe closes successfully' );
my @expected = split /(?<=\n)/msx, $outputs[0] // q{};
is( scalar @actual, scalar @expected, 'example output line count' );
my $count = @actual > @expected ? scalar @actual : scalar @expected;

for my $index ( 0 .. $count - 1 ) {
    is( $actual[$index], $expected[$index], 'example output line ' . ( $index + 1 ) );
}

# Given each marked example of a function, when its code runs, then it prints the block after it.
my $mark     = qr/<!--[ ]example:[ ]([^ ]+)[ ]-->\n\n/msx;
my $code     = qr/[ ]*```perl[ ]example\n(.*?)^[ ]*```\n\n/msx;
my $shown    = qr/[ ]*Printed[ ]result:\n\n[ ]*```text\n(.*?)^[ ]*```/msx;
my @examples = $doc =~ /$mark$code$shown/gmsx;
ok( @examples >= 180, 'the page has the example of each function' );
while ( my ( $name, $body, $printed ) = splice @examples, 0, 3 ) {
    $body    =~ s/^[ ]+//gmsx;
    $printed =~ s/^[ ]+//gmsx;
    my $file = File::Spec->catfile( File::Spec->tmpdir, "chemprops_page_$$.pl" );
    open my $out, '>', $file or croak "$file: $!";
    print {$out} "use strict;\nuse warnings;\n$body" or croak "write $file: $!";
    close $out                                       or croak "close $file: $!";
    open my $run, '-|', $^X, '-I' . File::Spec->catdir( $dist, 'lib' ), $file
        or croak "run example $name: $!";
    my $got = do { local $/ = undef; <$run> };
    close $run or croak "example $name failed";
    unlink $file;
    is( $got, $printed, "page example $name prints the shown result" );
}

done_testing;

1;
