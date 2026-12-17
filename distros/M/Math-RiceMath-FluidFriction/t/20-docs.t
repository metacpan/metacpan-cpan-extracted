package main;

use strict;
use warnings;
use Carp qw(croak);
use Test2::V0;
use File::Spec;
use FindBin qw($Bin);
use Math::RiceMath::FluidFriction;

my $root = File::Spec->catdir( $Bin, File::Spec->updir, File::Spec->updir );
if ( !-e File::Spec->catfile( $root, '.git' ) ) {
    plan( skip_all => 'repository checkout required' );
}
my $script = File::Spec->catfile( $root, 'perl', 'examples', 'example.pl' );
my $doc    = File::Spec->catfile( $root, 'docs', 'perl.md' );

sub read_text {
    my ($path) = @_;
    open my $fh, '<', $path or croak "$path: $!";
    local $/ = undef;
    my $text = <$fh>;
    close $fh or croak "$path: $!";
    return $text;
}

my $text = read_text($doc);
my ($source) = $text =~ m{^```perl\n(.*?)^```\s*$}xmsg;
is( $source, read_text($script), 'document Perl block equals example.pl' );

for my $name (@Math::RiceMath::FluidFriction::EXPORT_OK) {
    like( $text, qr{`\Q$name\E`}xms, "document names export $name" );
}

my $marker = '<!-- expected output of perl/examples/example.pl -->';
my ($expected) = $text =~ m{\Q$marker\E\n```text\n(.*?)^```\s*$}xmsg;
ok( defined $expected, 'expected output block follows the marker' );

open my $child, '-|', $^X, '-I' . File::Spec->catdir( $root, 'perl', 'lib' ), $script
    or croak "run example: $!";
my @actual = <$child>;
ok( close($child), 'example exits successfully' );
my @expected = split /(?<=\n)/xms, $expected // q{};
is( scalar @actual, scalar @expected, 'example output line count' );
for my $index ( 0 .. $#expected ) {
    is( $actual[$index], $expected[$index], 'example output line ' . ( $index + 1 ) );
}

done_testing;

1;
