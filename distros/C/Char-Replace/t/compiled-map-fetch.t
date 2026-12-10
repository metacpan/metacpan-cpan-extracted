#!/usr/bin/perl -w

# Tests that a compiled map stays usable when reading a tied input runs a
# FETCH that overwrites or frees the compiled map's table.  replace() and
# replace_inplace() run FETCH before reading the map, so they see the
# overwritten object (no longer a compiled map); the list functions read
# the table once, before the first element's FETCH.

use strict;
use warnings;

use Test2::Bundle::Extended;
use Test2::Plugin::NoWarnings;

use lib 't/lib';
use RunChild;

my $prelude = <<'CODE';
package TS;
sub TIESCALAR { bless { v => $_[1] }, $_[0] }
sub FETCH { ${$main::cm} = "z" x 100000 if $main::armed; $_[0]{v} }
sub STORE { $_[0]{v} = $_[1] }
package main;
use Char::Replace;
our $armed = 0;
our $cm = Char::Replace::compile_map([ (undef) x 97, "A" ]);
CODE

my @cases = (
    [ 'replace', <<'CODE', ( "a" x 64 ) . "\n" ],
tie my $in, "TS", "a" x 64; my $warm = $in; $armed = 1;
print Char::Replace::replace($in, $cm), "\n";
CODE
    [ 'replace_list', <<'CODE', ( "A" x 64 ) . "\n" ],
my @in; tie $in[0], "TS", "a" x 64; my $warm = $in[0]; $armed = 1;
print Char::Replace::replace_list(\@in, $cm), "\n";
CODE
    [ 'replace_inplace', <<'CODE', "0\n" ],
tie my $in, "TS", "a" x 64; my $warm = $in; $armed = 1;
print Char::Replace::replace_inplace($in, $cm), "\n";
CODE
    [ 'replace_inplace_list', <<'CODE', "64\n" ],
my @in; tie $in[0], "TS", "a" x 64; my $warm = $in[0]; $armed = 1;
print Char::Replace::replace_inplace_list(\@in, $cm), "\n";
CODE
);

for my $case (@cases) {
    my ( $label, $code, $expect ) = @$case;
    my ( $status, $out ) = run_child( $prelude . $code );
    is $status, 0,       "$label: child exits cleanly";
    is $out,    $expect, "$label: output";
}

done_testing;
