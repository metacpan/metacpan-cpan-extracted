package main;

use 5.020;
use strict;
use warnings;
use Test2::V0;
use Cwd     qw(abs_path);
use Carp    qw(croak);
use FindBin qw($Bin);

BEGIN {
    plan( skip_all => 'repository checkout required' ) if !-e "$Bin/../../.git";
}
use Math::RiceMath::Solar ();

sub read_text {
    my ($path) = @_;
    open my $input, '<', $path or croak "Cannot read $path: $!";
    my $text = do { local $/ = undef; <$input> };
    close $input or croak "Cannot close $path: $!";
    return $text;
}

# Given the document, when the example runs, then source and output match its fenced blocks.
my $document = read_text("$Bin/../../docs/perl.md");
my $script   = read_text("$Bin/../examples/example.pl");
my ($source) = $document =~ /^```perl\n(.*?)^```/xmsg;
is( $source, $script, 'documented Perl block equals example.pl' );
my $marker = '<!-- expected output of perl/examples/example.pl -->';
my ( $prefix, $expected ) = $document =~ /\A(.*?\Q$marker\E\n\n```text\n)(.*?)^```/xms;
ok( defined $expected, 'expected output marker and text block exist' );
my $library = abs_path("$Bin/../lib");
open my $run, '-|', $^X, "-I$library", "$Bin/../examples/example.pl"
    or croak "Cannot run example: $!";
my @actual = <$run>;
ok( close $run, 'example exits successfully' );
my @expected = split /(?<=\n)/xms, $expected // q{};
is( scalar @actual, scalar @expected, 'example output line count' );
my $line = 1 + ( ( $prefix // q{} ) =~ tr/\n/\n/ );

for my $index ( 0 .. $#expected ) {
    is( $actual[$index], $expected[$index], 'docs/perl.md line ' . ( $line + $index ) );
}
for my $name ( @Math::RiceMath::Solar::EXPORT_OK, @Math::RiceMath::Solar::EXPORT_PART3 ) {
    like( $document, qr/`\Q$name\E`/xms, "$name documented" );
}
done_testing;
1;
