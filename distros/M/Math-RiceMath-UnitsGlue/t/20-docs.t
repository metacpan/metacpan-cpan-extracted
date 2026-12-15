package main;

use strict;
use warnings;
use Test2::V0;
use Carp    qw(croak);
use FindBin qw($Bin);
use File::Spec;
use Math::RiceMath::UnitsGlue ();

my $root = File::Spec->catdir( $Bin, File::Spec->updir, File::Spec->updir );
my $doc  = File::Spec->catfile( $root, 'docs', 'perl.md' );
plan skip_all => 'repository checkout required' if !-f $doc;
my $script = File::Spec->catfile( $root, 'perl', 'examples', 'example.pl' );

sub read_text {
    my ($path) = @_;
    open my $fh, '<', $path or croak "$path: $!";
    local $/ = undef;
    my $text = <$fh>;
    close $fh or croak "close $path: $!";
    return $text;
}

ok( -f $doc,    'Perl guide exists' )      or bail_out('missing docs/perl.md');
ok( -f $script, 'checked example exists' ) or bail_out('missing example.pl');
my $text = read_text($doc);
my ($code) = $text =~ m{^```perl\n(.*?)^```$}xmsg;
is( $code, read_text($script), 'documented Perl block equals example script' );

for my $name (@Math::RiceMath::UnitsGlue::EXPORT_OK) {
    like( $text, qr{^\|\s`\Q$name\E`\s\|}xms, "API table documents $name" );
}

open my $pipe, '-|', $^X, '-I' . File::Spec->catdir( $root, 'perl', 'lib' ), $script
    or croak "run example: $!";
my @actual = <$pipe>;
close $pipe;
is( $?, 0, 'example exits successfully' );
my $marker = '<!-- expected output of perl/examples/example.pl -->';
my ( $prefix, $expected ) = $text =~ m{\A(.*?^\Q$marker\E\n```text\n)(.*?)^```$}xms;
ok( defined $expected && length $expected, 'expected output block is nonempty' );
my @expected = split /(?<=\n)/xms, $expected // q{};
my $start    = defined $prefix ? ( $prefix =~ tr/\n/\n/ ) + 1 : 1;
is( scalar @actual, scalar @expected, 'example output line count' );
my $last_index = @actual > @expected ? $#actual : $#expected;

for my $i ( 0 .. $last_index ) {
    is( $actual[$i], $expected[$i], 'docs/perl.md line ' . ( $start + $i ) );
}

done_testing;

1;
