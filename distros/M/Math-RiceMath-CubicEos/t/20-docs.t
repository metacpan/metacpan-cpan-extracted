package main;

use strict;
use warnings;

use Test2::V0;
use Carp       qw( croak );
use English    qw( -no_match_vars );
use FindBin    qw( $Bin );
use File::Spec qw();

use Math::RiceMath::CubicEos qw();

my $root = File::Spec->catdir( $Bin, File::Spec->updir, File::Spec->updir );
if ( !-e File::Spec->catfile( $root, '.git' ) ) {
    plan skip_all => 'repository checkout required';
}
my $script = File::Spec->catfile( $root, 'perl', 'examples', 'example.pl' );
my $doc    = File::Spec->catfile( $root, 'docs', 'perl.md' );
my $marker = '<!-- expected output of perl/examples/example.pl -->';

sub slurp {
    my ($path) = @_;
    open my $fh, '<', $path or croak "Cannot read $path: $OS_ERROR";
    local $INPUT_RECORD_SEPARATOR = undef;
    my $text = <$fh>;
    close $fh or croak "Cannot close $path: $OS_ERROR";
    return $text;
}

# The text of the first fenced block with the given language after an offset.
sub block_after {
    my ( $text, $lang, $offset ) = @_;
    pos($text) = $offset;
    if ( $text =~ m{\G.*?^```\Q$lang\E\n(.*?)^```\n}xmsgc ) {
        return $1;
    }
    return;
}

# Given the example, when it runs, then it prints the text of the document.
my @run = ( $EXECUTABLE_NAME, '-I', File::Spec->catdir( $root, 'perl', 'lib' ), $script );
open my $out, '-|', @run or croak "Cannot run the example: $OS_ERROR";
local $INPUT_RECORD_SEPARATOR = undef;
my $got = <$out>;
close $out or croak "The example failed: $CHILD_ERROR";

my $text = slurp($doc);
my $at   = index $text, $marker;
ok $at >= 0, 'the document has the marker';
my $want = block_after( $text, 'text', $at );
ok defined $want, 'a text block follows the marker';
$want //= q{};

my @got_lines  = split /\n/xms, $got;
my @want_lines = split /\n/xms, $want;
is scalar @got_lines, scalar @want_lines, 'the output and the document have the same line count';
for my $i ( 0 .. $#want_lines ) {
    is $got_lines[$i], $want_lines[$i], 'output line ' . ( $i + 1 ) . ' equals the document';
}
is $got, $want, 'the output equals the document block';

# Given the document, its perl block is the script.
my $code = block_after( $text, 'perl', 0 );
is $code, slurp($script), 'the perl block equals the script';

# Given the module, the document names every exported name.
for my $name (@Math::RiceMath::CubicEos::EXPORT_OK) {
    ok $text =~ m{`\Q$name\E`}xms, "the document names $name";
}

done_testing;

1;
