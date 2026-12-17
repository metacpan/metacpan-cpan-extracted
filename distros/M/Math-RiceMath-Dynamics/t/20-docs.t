package main;

use 5.020;
use strict;
use warnings;

use Test2::V0;
use Carp                     qw(croak);
use Cwd                      qw(abs_path);
use FindBin                  qw($Bin);
use Math::RiceMath::Dynamics ();

my $dist = abs_path("$Bin/..");
plan( skip_all => 'repository checkout required' ) if !-e "$dist/../.git";

sub read_text {
    my ($path) = @_;
    open my $handle, '<', $path or croak "Cannot open $path: $!";
    my $text = do { local $/ = undef; <$handle> };
    close $handle or croak "Cannot close $path: $!";
    return $text;
}

# Given the document, when the example runs, then code and each output line agree.
my $doc = read_text("$dist/../docs/perl.md");
my ($script) = $doc =~ /```perl\n(.*?)```/xms;
is( $script, read_text("$dist/examples/example.pl"), 'document Perl block equals script' );
my $marker = '<!-- expected output of perl/examples/example.pl -->';
my $start  = qr/\Q$marker\E\n```text\n/xms;
my ( $prefix, $expected ) = $doc =~ /\A(.*?$start)(.*?)```/xms;
ok( defined $expected, 'expected output marker and text block exist' );
open my $child, '-|', $^X, "-I$dist/lib", "$dist/examples/example.pl"
    or croak "Cannot run example: $!";
my @actual = <$child>;
ok( close($child), 'example exits successfully' );
my @expected = split /(?<=\n)/xms, $expected // q{};
is( scalar @actual, scalar @expected, 'example output line count' );
my $line = 1 + ( ( $prefix // q{} ) =~ tr/\n/\n/ );

for my $index ( 0 .. $#expected ) {
    is( $actual[$index], $expected[$index], 'docs/perl.md output line ' . ( $line + $index ) );
}

# Given all exports, when the document is read, then each name is present exactly.
for my $name (@Math::RiceMath::Dynamics::EXPORT_OK) {
    like( $doc, qr/`\Q$name\E`/xms, "document names $name" );
}

done_testing;

1;
