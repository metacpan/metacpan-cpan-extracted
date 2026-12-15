package main;
use strict;
use warnings;
use Carp qw(croak);
use Test2::V0;
use FindBin qw($Bin);
use lib "$FindBin::Bin/../lib";
use Math::RiceMath::Gum;

sub read_text {
    my ($path) = @_;
    open my $fh, '<', $path or croak "$path: $!";
    local $/ = undef;
    my $text = <$fh>;
    close $fh or croak "$path: $!";
    return $text;
}

sub same_lines {
    my ( $got, $want, $label, $first ) = @_;
    my @got  = split /\n/x, $got,  -1;
    my @want = split /\n/x, $want, -1;
    is( scalar @got, scalar @want, "$label: line count" );
    for my $i ( 0 .. $#want ) {
        is( $got[$i], $want[$i], "$label: docs/perl.md line " . ( $first + $i ) );
    }
    return;
}

plan( skip_all => 'repository checkout required' )
    if !-f "$Bin/../../docs/perl.md" || !-f "$Bin/../Makefile.PL";
my $doc    = read_text("$Bin/../../docs/perl.md");
my $script = "$Bin/../examples/example.pl";
my ($code) = $doc =~ /```perl\n(.*?)```/xs;
ok( defined $code,                 'Given the guide, when read, then it has the Perl example' );
ok( defined $code && length $code, 'the example source is nonempty' );
if ( defined $code ) {
    my $first = 1 + ( substr( $doc, 0, $-[1] ) =~ tr/\n/\n/ );
    same_lines( read_text($script), $code, 'example source', $first );
}
my $marker = '<!-- expected output of perl/examples/example.pl -->';
my ($expected) = $doc =~ /\Q$marker\E\n\n```text\n(.*?)```/xs;
ok( defined $expected, 'Given the output marker, when read, then a text block follows' );
ok( defined $expected && length $expected, 'the expected output is nonempty' );
if ( defined $expected ) {
    my $first = 1 + ( substr( $doc, 0, $-[1] ) =~ tr/\n/\n/ );
    open my $run, '-|', $^X, $script or croak "example: $!";
    my $actual = do { local $/ = undef; <$run> };
    ok( close($run), 'Given the example, when executed, then it exits successfully' );
    same_lines( $actual, $expected, 'example output', $first );
}
for my $name (@Math::RiceMath::Gum::EXPORT_OK) {
    like(
        $doc,
        qr/^\|\s*\[?`\Q$name\E`(?:\]\([^)]*\))?\s*\|/mx,
        "Given export $name, when the API table is read, then it has a row"
    );
}
done_testing;
1;
