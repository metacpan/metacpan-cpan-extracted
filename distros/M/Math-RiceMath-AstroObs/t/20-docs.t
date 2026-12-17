package main;

use strict;
use warnings;
use Test2::V0;
use Carp                     qw(croak);
use File::Spec               ();
use FindBin                  ();
use Math::RiceMath::AstroObs ();

plan skip_all => 'repository checkout required'
    if !-e "$FindBin::Bin/../../.git";

my $root   = File::Spec->rel2abs( File::Spec->catdir( $FindBin::Bin, '..', '..' ) );
my $script = File::Spec->catfile( $root, 'perl', 'examples', 'example.pl' );
my $guide  = File::Spec->catfile( $root, 'docs', 'perl.md' );

sub read_text {
    my ($path) = @_;
    open my $file, '<', $path or bail_out("Cannot read $path: $!");
    local $/ = undef;
    my $text = <$file>;
    close $file or croak "Cannot close $path: $!";
    return $text;
}

my $page = read_text($guide);
my ( $user_part, $document ) = split /^\#\#\ Technical\ notes$/xms, $page, 2;
ok( defined $document, 'the guide has a Technical notes section' );

# Each user example is a Perl block, a blank line and a text block with its output.
my @pairs      = $user_part =~ m{^```perl\n((?:(?!^```).)*)^```\n\n```text\n(.*?)^```$}gmsx;
my $pair_count = scalar(@pairs) / 2;
cmp_ok(
    $pair_count, '>=',
    2 + scalar( grep { !/_f32\z/xms } @Math::RiceMath::AstroObs::EXPORT_OK ),
    'Quick start and one example for each function'
);
my @lib_args = ( '-I' . File::Spec->catdir( $root, 'perl', 'lib' ) );
for my $index ( 0 .. $pair_count - 1 ) {
    my ( $code, $shown ) = @pairs[ 2 * $index, 2 * $index + 1 ];
    open my $run, '-|', $^X, @lib_args, '-e', $code or croak "Cannot run page example: $!";
    my $got = do { local $/ = undef; <$run> };
    my $ok  = close $run;
    ok( $ok, 'page example ' . ( $index + 1 ) . ' exits successfully' );
    is( $got, $shown, 'page example ' . ( $index + 1 ) . ' prints the text on the page' );
}

my @examples = $document =~ m{^```perl\n(.*?)^```$}gxms;
is( scalar @examples, 1,                  'one complete Perl example in the guide' );
is( $examples[0],     read_text($script), 'documented Perl block equals example.pl' );

my $marker  = '<!-- expected output of perl/examples/example.pl -->';
my @outputs = $document =~ m{^\Q$marker\E\n```text\n(.*?)^```$}gxms;
is( scalar @outputs, 1, 'one marked expected-output block' );
ok( length( $outputs[0] // q{} ), 'expected output is not empty' );

open my $child, '-|', $^X, '-I' . File::Spec->catdir( $root, 'perl', 'lib' ), $script
    or croak "Cannot run example: $!";
my @actual  = <$child>;
my $success = close $child;
ok( $success, 'example exits successfully' );
my @expected = split /\n/xms, $outputs[0] // q{};
is( scalar @actual, scalar @expected, 'example output line count' );
for my $index ( 0 .. $#actual ) {
    chomp $actual[$index];
    is( $actual[$index], $expected[$index], 'example output line ' . ( $index + 1 ) );
}

for my $name (@Math::RiceMath::AstroObs::EXPORT_OK) {
    like( $page, qr/`\Q$name\E`/xms, "$name is documented" );
}

done_testing;

1;
