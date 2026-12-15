package main;
use strict;
use warnings;

BEGIN {
    if ( eval { require Test2::V0; 1; } ) {
        Test2::V0->import;
    }
    else { require Test::More; Test::More::plan( skip_all => 'Test2::V0 is not installed' ); }
}
use Carp qw(croak);
use File::Spec;
use File::Temp                      ();
use FindBin                         qw($RealBin);
use Math::RiceMath::GraphInvariants ();

sub read_text {
    my ($path) = @_;
    open my $fh, '<', $path or croak "Cannot read $path: $!";
    local $/ = undef;
    my $text = <$fh>;
    close $fh or croak "Cannot close $path: $!";
    return $text;
}

my $dist     = File::Spec->catdir( $RealBin, '..' );
my $doc_path = File::Spec->catfile( $dist, '..', 'docs', 'perl.md' );
plan skip_all => 'repository checkout required' if !-f $doc_path;
my $doc    = read_text($doc_path);
my $script = File::Spec->catfile( $dist, 'examples', 'example.pl' );

# Given the document, when its Perl block is read, then it equals the runnable script.
my ($code) = $doc =~ /^\#\#[ ]Quick[ ]start\n.*?^```perl\n(.*?)^```/xms;
is( $code, read_text($script), 'document Perl block equals example.pl' );

# Given every optional export, when the API table is read, then it names that function.
for my $name (@Math::RiceMath::GraphInvariants::EXPORT_OK) {
    like( $doc, qr/^\|\s*`\Q$name\E`\s*\|/xms, "API table documents $name" );
}

# Given the example, when it runs, then each documented output line agrees.
my $marker = '<!-- expected output of perl/examples/example.pl -->';
my ($expected) = $doc =~ /\Q$marker\E\s*```text\n(.*?)^```/xms;
ok( defined $expected, 'expected output marker and text block exist' );
open my $pipe, '-|', $^X, "-I$dist/lib", $script or croak "Cannot run example: $!";
my @actual  = <$pipe>;
my $success = close $pipe;
ok( $success, 'example exits successfully' );
my @expected = split /(?<=\n)/xms, $expected // q{};
is( scalar @actual, scalar @expected, 'example output line count' );

for my $index ( 0 .. $#expected ) {
    is( $actual[$index], $expected[$index], 'example output line ' . ( $index + 1 ) );
}

# Given each function example on the page, when it runs, then its output equals the text block after it.
my $body  = qr/((?:(?!^```)[^\n]*\n)*)/xms;
my $perl  = qr/^```perl\n${body}^```\n\n/xms;
my $text  = qr/```text\n${body}^```/xms;
my @pairs = $doc =~ /$perl$text/xmsg;
cmp_ok( scalar @pairs, '>=', 54, 'the page has an example for each of 27 functions' );
my $tmp = File::Temp->newdir();

while ( my ( $snippet, $want ) = splice @pairs, 0, 2 ) {
    my $file = File::Spec->catfile( $tmp->dirname, 'example.pl' );
    open my $out, '>', $file or croak "Cannot write $file: $!";
    print {$out} $snippet or croak "Cannot print: $!";
    close $out            or croak "Cannot close $file: $!";
    open my $run, '-|', $^X, "-I$dist/lib", $file or croak "Cannot run example: $!";
    my $got = do { local $/ = undef; <$run> };
    close $run or croak "Example failed: $snippet";
    is( $got, $want, 'page example output: ' . ( split /\n/xms, $snippet )[3] );
}
done_testing();
1;
