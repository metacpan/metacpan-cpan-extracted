#!/usr/bin/perl -w

# Tests that the list functions survive a tied element whose FETCH grows,
# clears or frees the array being walked.

use strict;
use warnings;

use Test2::Bundle::Extended;
use Test2::Plugin::NoWarnings;

use lib 't/lib';
use RunChild;

my $call = <<'CODE';
my @r = $fn eq 'trim_list' ? Char::Replace::trim_list($aref, '<')
      : $fn eq 'replace_inplace_list' ? Char::Replace::replace_inplace_list($aref, $map)
      : Char::Replace::replace_list($aref, $map);
print join('|', map { defined $_ ? $_ : 'U' } @r), "\n";
CODE

my %setup = (
    'FETCH grows the array' => <<'CODE',
package TS; sub TIESCALAR { bless [$_[1], $_[2]], $_[0] } sub FETCH { my $s = shift; push @{$s->[1]}, ('pad') x 5000; $s->[0] } sub STORE { $_[0][0] = $_[1] }
package main; use Char::Replace;
my @s = ('a<', 'b<'); tie $s[1], 'TS', 'c<', \@s; my $aref = \@s;
CODE
    'FETCH clears the array' => <<'CODE',
package TS; sub TIESCALAR { bless [$_[1], $_[2]], $_[0] } sub FETCH { my $s = shift; my $v = $s->[0]; @{$s->[1]} = (); $v } sub STORE {}
package main; use Char::Replace;
my @s = ('a<', 'b<', 'c<'); tie $s[0], 'TS', 'x<', \@s; my $aref = \@s;
CODE
    'FETCH frees the array' => <<'CODE',
package TS; sub TIESCALAR { bless [$_[1]], $_[0] } sub FETCH { undef $main::aref; $_[0][0] } sub STORE {}
package main; use Char::Replace;
our $aref = ['<x<', '<b<', '<c<']; tie $aref->[0], 'TS', '<x<';
CODE
);

my %expect = (
    'FETCH grows the array'  => { replace_list => "aY|cY", replace_inplace_list => "1|1", trim_list => "a|c" },
    'FETCH clears the array' => { replace_list => "xY|U|U", replace_inplace_list => "1|0|0", trim_list => "x|U|U" },
    'FETCH frees the array'  => { replace_list => "YxY|YbY|YcY", replace_inplace_list => "2|2|2", trim_list => "x|b|c" },
);

for my $case ( sort keys %setup ) {
    for my $fn (qw(replace_list replace_inplace_list trim_list)) {
        my $code = $setup{$case} . "my \$fn = '$fn'; my \$map = []; \$map->[ord '<'] = 'Y';\n" . $call;
        my ( $status, $out ) = run_child($code);
        is $status, 0, "$case, $fn: child exits cleanly";
        is $out, "$expect{$case}{$fn}\n", "$case, $fn: results";
    }
}

done_testing;
