package main;
use 5.020;
use strict;
use warnings;
require Test2::V0;
Test2::V0->import;
use autodie                   qw(open close);
use FindBin                   qw($Bin);
use Math::RiceMath::PhysStats ();

sub read_text {
    my ($path) = @_;
    open my $fh, '<', $path;
    local $/ = undef;
    my $text = <$fh>;
    close $fh;
    return $text;
}

plan( skip_all => 'repository checkout required' )
    if !-e "$Bin/../../.git";

# Given the guide, when the example runs, then every output line matches the marked block.
my $doc        = read_text("$Bin/../../docs/perl.md");
my $marker     = '<!-- expected output of perl/examples/example.pl -->';
my ($expected) = $doc =~ /\Q$marker\E \s* ```text\n (.*?) ^```/xms;
ok( defined $expected, 'marked expected output block exists' );
my ($source) = $doc =~ /^```perl\n (.*?) ^```/xms;
is( $source, read_text("$Bin/../examples/example.pl"), 'Perl block equals the example script' );
open my $child, '-|', $^X, '-I', "$Bin/../lib", "$Bin/../examples/example.pl";
my @actual = <$child>;
close $child;
my @expected = split /(?<=\n)/xms, $expected // q{};
is( scalar @actual, scalar @expected, 'example output line count' );

for my $index ( 0 .. $#expected ) {
    is( $actual[$index], $expected[$index], 'example output line ' . ( $index + 1 ) );
}

# Given the exports, when the API table is read, then every public name has a row.
for my $name (@Math::RiceMath::PhysStats::EXPORT_OK) {
    like( $doc, qr/^\|\s `\Q$name\E`\s \|/xms, "API table names $name" );
}
done_testing();
1;
