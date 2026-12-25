use strict;
use warnings;

use Test::More tests => 25;

BEGIN { use_ok('Class::XSAccessor') };

package Array;

use Class::XSAccessor::Array {
    accessors => {
        foo => 0,
        bar => 1
    },
    constructor => 'new'
};

package main;

my $array = Array->new();

isa_ok $array, 'Array';
can_ok $array, 'foo', 'bar';

$array->foo('FOO');
$array->bar('BAR');

is $array->foo, 'FOO';
is $array->bar, 'BAR';

eval { Array->foo };

like $@, qr{Class::XSAccessor: invalid instance method invocant: no array ref supplied };

eval { Array->bar };

like $@, qr{Class::XSAccessor: invalid instance method invocant: no array ref supplied };

eval { Array::foo() };

# package name introduced in 5.10.1
like $@, qr{Usage: (Array::)?foo\(self, \.\.\.\) };

eval { Array::bar() };

like $@, qr{Usage: (Array::)?bar\(self, \.\.\.\) };

eval { Array::foo( {} ) };

like $@, qr{Class::XSAccessor: invalid instance method invocant: no array ref supplied };

eval { Array::bar( '' ) };

like $@, qr{Class::XSAccessor: invalid instance method invocant: no array ref supplied };

is Array::foo($array), 'FOO';
is Array::bar($array), 'BAR';

# Reject lvalue assignment to non-lvalue accessors (Perl RT #117947 on 5.16.0-5.18.0)
my $ok = eval '$array->foo = 42; 1';
my $err = $@ || '';
ok(!$ok && $err =~ /Can't modify non-lvalue subroutine call/, 'array accessor rejects lvalue assignment');
is $array->foo, 'FOO', 'array accessor value unchanged after rejected lvalue assignment';

$ok = eval '$array->foo++; 1';
$err = $@ || '';
ok(!$ok && $err =~ /Can't modify non-lvalue subroutine call/, 'array accessor rejects postincrement');
is $array->foo, 'FOO', 'array accessor value unchanged after rejected postincrement';

# Non-lvalue INARGS contexts (for, refgen, grep) and goto must succeed
my $for_val;
for my $v ($array->foo) {
    $for_val = $v;
}
is $for_val, 'FOO', 'array accessor works in for-loop list';

my $ref_val = \($array->foo);
is $$ref_val, 'FOO', 'array accessor works in refgen';

my @grep_val = grep { $_ eq 'FOO' } $array->foo;
is_deeply \@grep_val, ['FOO'], 'array accessor works in grep';

is sub { goto &Array::foo }->($array), 'FOO', 'array accessor works via goto';

# Indeterminate context via :lvalue wrapper sub
SKIP: {
    skip "Context-sensitive lvalue subs require Perl 5.16", 4 if $] < 5.016;
    eval 'sub lv_wrap_array :lvalue { $_[0]->foo }; 1' or die $@;
    my $lv_scalar = lv_wrap_array($array);
    is $lv_scalar, 'FOO', 'array accessor works in scalar :lvalue wrapper';
    is lv_wrap_array($array), 'FOO', 'array accessor works in sub-arg :lvalue wrapper';

    $ok = eval 'lv_wrap_array($array) = 42; 1';
    $err = $@ || '';
    ok(!$ok && $err =~ /Can't modify non-lvalue subroutine call/, 'array accessor rejects lvalue assignment via :lvalue wrapper');
    is $array->foo, 'FOO', 'array accessor value unchanged after rejected :lvalue wrapper assignment';
}
