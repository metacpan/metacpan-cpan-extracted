package main;
use strict;
use warnings;
use Carp qw(croak);
use Test2::V0;
use FindBin                       ();
use Math::RiceMath::FluidFittings ();

plan skip_all => 'repository checkout required'
    if !-e "$FindBin::Bin/../../.git";
my $root = "$FindBin::Bin/../..";

sub read_text {
    my ($path) = @_;
    open my $fh, '<', $path or croak "$path: $!";
    local $/ = undef;
    my $text = <$fh>;
    close $fh or croak "$path: $!";
    return $text;
}

# Given the document and example, when checked, then their source and output agree.
my $doc      = read_text("$root/docs/perl.md");
my $script   = read_text("$root/perl/examples/example.pl");
my ($source) = $doc =~ m{^```perl\n(.*?)^```$}xms;
is( $source, $script, 'document Perl block equals examples/example.pl' );
my $marker = '<!-- expected output of perl/examples/example.pl -->';
my ($expected) = $doc =~ m{\Q$marker\E \s* ^```text\n (.*?) ^```$}xms;
ok( defined $expected, 'document has the marked expected output block' );
open my $pipe, '-|', $^X, "-I$root/perl/lib", "$root/perl/examples/example.pl"
    or croak "example: $!";
my @actual  = <$pipe>;
my $success = close $pipe;
ok( $success, 'example exits successfully' );
my @expected = split /(?<=\n)/xms, $expected // q{};
is( scalar @actual, scalar @expected, 'example output line count' );

for my $i ( 0 .. $#expected ) {
    is( $actual[$i], $expected[$i], 'example output line ' . ( $i + 1 ) );
}
for my $name (@Math::RiceMath::FluidFittings::EXPORT_OK) {
    like( $doc, qr/`\Q$name\E`/xms, "$name is documented" );
}
done_testing;
1;
