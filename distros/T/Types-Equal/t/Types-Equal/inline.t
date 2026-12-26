use strict;
use warnings;
use Test::More;
use Types::Equal qw( Eq Equ NumEq NumEqu );

# `check` runs the inlined code, `constraint` the Perl one: they must agree
for my $type ( Eq, Equ ) {
    for my $value ( q{it's}, q{a\\\\b}, q{'}, q{\\}, '$x @y', "\x{100}\n" ) {
        my $t = $type->of($value);
        ok $t->check($value), $t->name . " accepts its value $value";
        ok !$t->check("${value}x"), $t->name . ' rejects another string';
    }
}

for my $type ( NumEq, NumEqu ) {
    for my $value ( 1 / 3, 1 / 26, 9**9**9, -9**9**9, 0.1, 100 ) {
        my $t = $type->of($value);
        ok $t->check($value), $t->name . " accepts its value $value";
        ok !$t->check(2), $t->name . " of $value rejects another number";
    }
}

done_testing;
