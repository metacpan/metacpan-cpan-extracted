use strict;
use warnings;
use Test::More;
use Types::Equal qw( Eq Equ NumEq NumEqu );

# The Perl code of the type, which `check` does not run when the type can be inlined
sub constraint_of {
    my ($type, $value) = @_;
    local $_ = $value;
    return $type->constraint->($value);
}

# `check` runs the inlined code, `constraint` the Perl one: they must agree
for my $type ( Eq, Equ ) {
    for my $value ( q{it's}, q{a\\\\b}, q{'}, q{\\}, '$x @y', "\x{100}\n", '' ) {
        my $t = $type->of($value);
        ok $t->check($value), $t->name . " accepts its value $value";
        ok !$t->check("${value}x"), $t->name . ' rejects another string';
        ok constraint_of($t, $value), '... and so does the constraint';
        ok !constraint_of($t, "${value}x"), '... for both';
        ok !constraint_of($t, undef), '... and undef';
    }
}

for my $type ( NumEq, NumEqu ) {
    for my $value ( 1 / 3, 1 / 26, 9**9**9, -9**9**9, 0.1, 100, 0 ) {
        my $t = $type->of($value);
        ok $t->check($value), $t->name . " accepts its value $value";
        ok !$t->check(2), $t->name . " of $value rejects another number";
        ok constraint_of($t, $value), '... and so does the constraint';
        ok !constraint_of($t, 2), '... for both';
        ok !constraint_of($t, undef), '... and undef';
    }

    ok $type->of(100)->check('100.0'), 'the same number as another string';
    ok constraint_of($type->of(100), '100.0'), '... also for the constraint';

    ok $type->of($_)->can_be_inlined, "$_ can be inlined" for 0, 0.1, 100, -1;
    ok !$type->of($_)->can_be_inlined, "$_ cannot be inlined" for 1 / 3, 9**9**9, -9**9**9;
}

for my $type ( Equ, NumEqu ) {
    my $t = $type->of(undef);
    ok $t->can_be_inlined, $t->name . ' of undef can be inlined';
    ok constraint_of($t, undef), '... and its constraint accepts undef';
    ok !constraint_of($t, 0), '... but not 0';
}

# Type::Tiny asks for code which runs in its own package, such as for the `isa` of Moo
for my $t ( Eq->of('foo'), Equ->of('foo'), NumEq->of(1), NumEqu->of(1) ) {
    unlike $t->inline_check('$_[0]'), qr/package/, $t->name . ' is inlined as an expression';

    local $Type::Tiny::AvoidCallbacks = 1;
    my $code = $t->inline_check('$_[0]');
    like $code, qr/\Ado \{ \Q$Type::Tiny::SafePackage\E/, '... or in the package of Type::Tiny';

    my $check = eval "sub { $code }" or die $@;
    ok $check->($t->value), '... which accepts its value';
    ok !$check->(2), '... and rejects another one';
}

done_testing;
