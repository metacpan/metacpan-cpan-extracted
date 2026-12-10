#!/usr/bin/perl -w

# Tests that replace() reads the input it was given when a callback changes,
# reallocates or frees the input string while the call is running.

use strict;
use warnings;

use Test2::Bundle::Extended;
use Test2::Plugin::NoWarnings;

use lib 't/lib';
use RunChild;

my @cases = (
    [ 'callback appends to the input', <<'CODE', "32 ZZZZZ\n" ],
use Char::Replace;
my $s = "a" x 32;
my $map = [ (undef) x 97, sub { $s .= "q" x 100000; "Z" } ];
my $r = Char::Replace::replace($s, $map);
print length($r), " ", substr($r, 0, 5), "\n";
CODE
    [ 'callback frees the input', <<'CODE', "64 ZZZZZ\n" ],
use Char::Replace;
my %h = (s => "a" x 64);
my $map = [ (undef) x 97, sub { delete $h{s}; "Z" } ];
my $r = Char::Replace::replace($h{s}, $map);
print length($r), " ", substr($r, 0, 5), "\n";
CODE
    [ 'input is $1, callback runs a regex', <<'CODE', ( "4" x 40 ) . "\n" ],
use Char::Replace;
my $map = [ (undef) x 97, sub { ("x" x 4) =~ /(x+)/; length $1 } ];
("a" x 40) =~ /(a+)/ or die; my $warm = "$1";
print Char::Replace::replace($1, $map), "\n";
CODE
    [ 'input aliased to $_, callback assigns $_', <<'CODE', ( "A" x 40 ) . "\n" ],
use Char::Replace;
my @list = ("a" x 40);
my $map = [ (undef) x 97, sub { $_ = "y" x 5000; "A" } ];
for (@list) { print Char::Replace::replace($_, $map), "\n" }
CODE
    [ 'callback undefs and regrows the input', <<'CODE', "5040\n" ],
use Char::Replace;
my $s = ('<' x 10) . ('a' x 5000);
my $map = []; $map->[ord '<'] = sub { undef $s; $s = 'b' x 100000; '&lt;' };
print length(Char::Replace::replace($s, $map)), "\n";
CODE
);

for my $case (@cases) {
    my ( $label, $code, $expect ) = @$case;
    my ( $status, $out ) = run_child($code);
    is $status, 0,       "$label: child exits cleanly";
    is $out,    $expect, "$label: output built from the original input";
}

done_testing;
