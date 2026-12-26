use strict;
use warnings;

# Skipped without the libraries: the other tests of this distribution only need Test::More
BEGIN {
    unless (eval { require Test2::V0; require Test2::Tools::FastCheck; 1 }) {
        require Test::More;
        Test::More::plan(skip_all => 'Test2::V0 and Test2::Tools::FastCheck are needed');
    }
}

use Test2::V0;
use Test2::Tools::FastCheck;
use Types::Equal qw( Eq Equ NumEq NumEqu );

my $string = fc->string(unit => fc->constant_from(q{a}, q{'}, q{\\}, q{"}, q{$}, q{@}, "\n", "\x{100}"), max_length => 6);
my $number = fc->oneof(
    fc->integer(min => -3, max => 3),
    fc->tuple(fc->integer(min => -100, max => 100), fc->integer(min => 1, max => 100))->map(sub { $_[0][0] / $_[0][1] }),
    fc->constant_from(9**9**9, -9**9**9),
);

for my $type ( Eq, Equ ) {
    property $type->name . ' accepts exactly its string' => [ $string, $string ], sub {
        my ($value, $other) = @_;
        my $t = $type->of($value);
        ok $t->check($value), 'the value itself';
        is !!$t->check($other), $value eq $other, 'another string';
    };
}

for my $type ( NumEq, NumEqu ) {
    property $type->name . ' accepts exactly its number' => [ $number, $number ], sub {
        my ($value, $other) = @_;
        my $t = $type->of($value);
        ok $t->check($value), 'the value itself';
        is !!$t->check($other), $value == $other, 'another number';
    };
}

done_testing;
