package main;
use 5.020;
use strict;
use warnings;
use Cwd     qw(abs_path);
use Carp    qw(croak);
use FindBin qw($Bin);
use Test2::V0;
use Math::RiceMath::Acoustics ();

plan( skip_all => 'repository checkout required' ) if !-e "$Bin/../../.git";

sub contents {
    my ($path) = @_;
    open my $file, '<', $path or croak "Cannot open $path: $!";
    my $text = do { local $/ = undef; <$file> };
    close $file or croak "Cannot close $path: $!";
    return $text;
}

# Given the guide, when the example runs, then source and output match its blocks.
my $document = contents("$Bin/../../docs/perl.md");
my $script   = contents("$Bin/../examples/example.pl");
my ($source) = $document =~ /^```perl\n(.*?)^```$/xmsg;
is( $source, $script, 'documented Perl block equals example.pl' );
my $marker = '<!-- expected output of perl/examples/example.pl -->';
my ($expected) = $document =~ /^\Q$marker\E\n\s*```text\n(.*?)^```$/xmsg;
ok( defined $expected && length $expected, 'marked expected output block exists' );
open my $example, '-|', $^X, '-I', abs_path("$Bin/../lib"), "$Bin/../examples/example.pl"
    or croak "Cannot run example: $!";
my $actual = do { local $/ = undef; <$example> };
ok( close($example), 'example exits successfully' );

# Compare lines individually so a changed line has a precise diagnostic.
my @expected = split /\n/xms, $expected // q{}, -1;
my @actual   = split /\n/xms, $actual   // q{}, -1;
is( scalar @actual, scalar @expected, 'output line count' );
for my $i ( 0 .. $#expected ) {
    is( $actual[$i], $expected[$i], 'example output line ' . ( $i + 1 ) );
}
for my $name (@Math::RiceMath::Acoustics::EXPORT_OK) {
    like( $document, qr/`\Q$name\E`/xms, "$name is documented" );
}
done_testing;
1;
