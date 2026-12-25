use strict;
use warnings;

use Test::More tests => 31;

BEGIN { use_ok('Class::XSAccessor') };

package Hash;

use Class::XSAccessor {
    accessors   => [ qw(foo bar) ],
    constructor => 'new'
};

package main;

my $hash = Hash->new();

isa_ok $hash, 'Hash';
can_ok $hash, 'foo', 'bar';

$hash->foo('FOO');
$hash->bar('BAR');

is $hash->foo, 'FOO';
is $hash->bar, 'BAR';

my $ok;
my $err;

$ok = eval { Hash->foo; 1 };
$err = $@ || 'Zombie error';
ok(!$ok);
like $err, qr{Class::XSAccessor: invalid instance method invocant: no hash ref supplied };

$ok = eval { Hash->bar; 1 };
$err = $@ || 'Zombie error';
ok(!$ok);
like $err, qr{Class::XSAccessor: invalid instance method invocant: no hash ref supplied };

$ok = eval { Hash::foo() };
$err = $@ || 'Zombie error';
ok(!$ok);

# package name introduced in 5.10.1
SKIP: {
  skip "Old perl behaves funny. You should upgrade.", 1 if $] < 5.010001;
  like $err, qr{Usage: (Hash::)?foo\(self, \.\.\.\) };
}

$ok = eval { Hash::bar(); 1 };
$err = $@ || 'Zombie error';
ok(!$ok);

SKIP: {
  skip "Old perl behaves funny. You should upgrade.", 1 if $] < 5.010001;
  like $err, qr{Usage: (Hash::)?bar\(self, \.\.\.\) };
}

$ok = eval { Hash::foo( [] ); 1 };
$err = $@ || 'Zombie error';
ok(!$ok);
like $err, qr{Class::XSAccessor: invalid instance method invocant: no hash ref supplied };

$ok = eval { Hash::bar( '' ); 1 };
$err = $@ || 'Zombie error';
ok(!$ok);
like $err, qr{Class::XSAccessor: invalid instance method invocant: no hash ref supplied };

is Hash::foo($hash), 'FOO';
is Hash::bar($hash), 'BAR';

# Reject lvalue assignment to non-lvalue accessors (Perl RT #117947 on 5.16.0-5.18.0)
$ok = eval '$hash->foo = 42; 1';
$err = $@ || '';
ok(!$ok && $err =~ /Can't modify non-lvalue subroutine call/, 'hash accessor rejects lvalue assignment');
is $hash->foo, 'FOO', 'hash accessor value unchanged after rejected lvalue assignment';

$ok = eval '$hash->foo++; 1';
$err = $@ || '';
ok(!$ok && $err =~ /Can't modify non-lvalue subroutine call/, 'hash accessor rejects postincrement');
is $hash->foo, 'FOO', 'hash accessor value unchanged after rejected postincrement';

# Non-lvalue INARGS contexts (for, refgen, grep) and goto must succeed
my $for_val;
for my $v ($hash->foo) {
    $for_val = $v;
}
is $for_val, 'FOO', 'hash accessor works in for-loop list';

my $ref_val = \($hash->foo);
is $$ref_val, 'FOO', 'hash accessor works in refgen';

my @grep_val = grep { $_ eq 'FOO' } $hash->foo;
is_deeply \@grep_val, ['FOO'], 'hash accessor works in grep';

is sub { goto &Hash::foo }->($hash), 'FOO', 'hash accessor works via goto';

# Indeterminate context via :lvalue wrapper sub
SKIP: {
    skip "Context-sensitive lvalue subs require Perl 5.16", 4 if $] < 5.016;
    eval 'sub lv_wrap_hash :lvalue { $_[0]->foo }; 1' or die $@;
    my $lv_scalar = lv_wrap_hash($hash);
    is $lv_scalar, 'FOO', 'hash accessor works in scalar :lvalue wrapper';
    is lv_wrap_hash($hash), 'FOO', 'hash accessor works in sub-arg :lvalue wrapper';

    $ok = eval 'lv_wrap_hash($hash) = 42; 1';
    $err = $@ || '';
    ok(!$ok && $err =~ /Can't modify non-lvalue subroutine call/, 'hash accessor rejects lvalue assignment via :lvalue wrapper');
    is $hash->foo, 'FOO', 'hash accessor value unchanged after rejected :lvalue wrapper assignment';
}
