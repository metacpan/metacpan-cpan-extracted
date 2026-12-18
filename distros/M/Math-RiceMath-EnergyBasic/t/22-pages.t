package main;
use strict;
use warnings;
use Carp qw(croak);
use Test2::V0;
use FindBin qw($Bin);
use File::Spec;
use File::Temp qw(tempfile);
use lib "$Bin/lib";
use Native;
BEGIN { Native::skip_all_without_library() }
use Math::RiceMath::EnergyBasic ();

# Given each example block of docs/perl.md, when the program runs, then its output equals the text block after it.
my $root = File::Spec->rel2abs("$Bin/../..");
plan( skip_all => "repository checkout required" ) if !-e "$root/.git" || !-d "$root/docs";
open my $fh, '<', "$root/docs/perl.md" or croak "Cannot read docs/perl.md: $!";
my $doc = do { local $/ = undef; <$fh> };
close $fh or croak 'Cannot close docs/perl.md';

# An example is a perl block and a text block after it, each indented by two spaces or not.
my @pairs;
my $program = qr{^([ ]*)```perl\n((?:(?!^\1```).)*?)^\1```\n\n}xms;
my $output  = qr{(?:<!--[^\n]*-->\n)?[ ]*```text\n(.*?)^[ ]*```$}xms;
while ( $doc =~ m{$program$output}xmsg ) {
    my ( $indent, $code, $want ) = ( $1, $2, $3 );
    if ( length $indent ) { s{^\Q$indent\E}{}xmsg for $code, $want; }
    push @pairs, [ $code, $want ];
}
ok( scalar(@pairs) >= 30, 'the page has the example blocks (' . scalar(@pairs) . ')' );
my $blocks = () = $doc =~ m{^[ ]*```perl$}xmsg;
is( scalar @pairs, $blocks, 'every Perl example has a checked output block' );

my $n = 0;
for my $pair (@pairs) {
    my ( $code, $want ) = @{$pair};
    $n++;
    my ( $tmp, $name ) = tempfile( SUFFIX => '.pl', UNLINK => 1 );
    print {$tmp} $code or croak 'Cannot write example';
    close $tmp         or croak 'Cannot close example';
    open my $pipe, '-|', $^X, "-I$root/perl/lib", $name or croak "Cannot run example: $!";
    my $got = do { local $/ = undef; <$pipe> };
    close $pipe;
    is( $?,   0,     "example $n exits successfully" );
    is( $got, $want, "example $n output equals the page" );
}
done_testing;
1;
