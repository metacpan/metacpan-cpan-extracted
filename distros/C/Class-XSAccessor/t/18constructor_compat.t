use strict;
use warnings;

use Test::More tests => 36;
use Class::XSAccessor ();
use Class::XSAccessor::Array ();

{
  package TrackedCtorVal;
  our $LIVE = 0;
  sub new { $LIVE++; bless { id => $_[1] }, $_[0] }
  sub DESTROY { $LIVE-- }
}

{
  package CtorBase;
  Class::XSAccessor->import(
    class       => 'CtorBase',
    constructor => 'new',
    getters     => { get_a => 'a', get_k99 => 'k99' },
  );
}

{
  package CtorSub;
  our @ISA = ('CtorBase');
}

{
  package CompatTest;
  Class::XSAccessor::_newxs_compat_setter('CompatTest::set_x', 'x');
  Class::XSAccessor::_newxs_compat_accessor('CompatTest::acc_x', 'x');
}

# 1. Constructor edge cases
{
  local $TrackedCtorVal::LIVE = 0;
  my $obj = CtorBase->new(
    a => TrackedCtorVal->new('first'),
    a => TrackedCtorVal->new('second'),
  );
  is($TrackedCtorVal::LIVE, 1, 'duplicate key in new(): first value destroyed immediately');
  is($obj->get_a->{id}, 'second', 'duplicate key in new(): last value wins');
  undef $obj;
  is($TrackedCtorVal::LIVE, 0, 'duplicate key in new(): surviving value destroyed with object');
}

# 2. Large argument list (200 key/value pairs triggering hash splits)
{
  my @args;
  for my $i (1 .. 200) {
    push @args, "k$i", "v$i";
  }
  my $obj = CtorBase->new(@args);
  is(scalar(keys %$obj), 200, 'large new(): all 200 keys stored');
  is($obj->get_k99, 'v99', 'large new(): getter reads key after hash splits');
}

# 3. Subclassing & $obj->new(...) & void context
{
  my $sub = CtorSub->new(a => 'from_sub');
  isa_ok($sub, 'CtorSub', 'subclass constructor blesses into subclass');
  is($sub->get_a, 'from_sub', 'subclass instance inherits XS getter');

  my $sub2 = $sub->new(a => 'cloned_class');
  isa_ok($sub2, 'CtorSub', '$obj->new() blesses into ref($obj)');
  is($sub2->get_a, 'cloned_class', '$obj->new() stores args');

  local $TrackedCtorVal::LIVE = 0;
  CtorBase->new(a => TrackedCtorVal->new('void'));
  is($TrackedCtorVal::LIVE, 0, 'void-context constructor destroys object immediately');
}

# 4. UTF-8 / magical key in constructor
{
  my $wide_k = "\x{2603}";
  my $obj = CtorBase->new($wide_k => 'snowman');
  is($obj->{$wide_k}, 'snowman', 'constructor preserves UTF-8 key');

  "magic_key_abc" =~ /(magic_key_[a-z]+)/;
  my $obj2 = CtorBase->new($1 => 'from_match');
  "other_xyz" =~ /(other_[a-z]+)/;
  is($obj2->{magic_key_abc}, 'from_match', 'constructor copies magical $1 key');
}

# 5. HashCACompat: _newxs_compat_setter and _newxs_compat_accessor
{
  my $c = bless {}, 'CompatTest';

  # Setter with 0 value args croaks with Usage
  my $ok = eval { $c->set_x(); 1 };
  ok(!$ok, 'compat setter with 0 value args croaks');
  like($@, qr/Usage:/, 'compat setter croaks with Usage error');

  # Warm up both _init and optimized entersub paths in a loop
  for my $i (1 .. 4) {
    is($c->set_x("s$i"), "s$i", "compat setter 1 arg ($i)");
    is($c->{x}, "s$i", "compat setter 1 arg stored ($i)");
  }

  # Setter with 2+ args stores arrayref copy
  my ($v1, $v2) = ('p', 'q');
  my $ret = $c->set_x($v1, $v2);
  is_deeply($ret, ['p', 'q'], 'compat setter 2 args returns arrayref');
  $v1 = 'mutated';
  is_deeply($c->{x}, ['p', 'q'], 'compat setter 2 args copied scalars');

  # Accessor with 0 value args on missing key
  my $c2 = bless {}, 'CompatTest';
  is($c2->acc_x(), undef, 'compat accessor read on missing key returns undef');

  # Accessor with 1 arg and 2+ args in loop (hits _init then optimized entersub)
  for my $i (1 .. 3) {
    is($c2->acc_x("a$i"), "a$i", "compat accessor 1 arg ($i)");
  }
  is($c2->acc_x(), 'a3', 'compat accessor read after 1-arg write');

  my $ret2 = $c2->acc_x('x1', 'x2', 'x3');
  is_deeply($ret2, ['x1', 'x2', 'x3'], 'compat accessor 3 args returns arrayref');
  is_deeply($c2->acc_x(), ['x1', 'x2', 'x3'], 'compat accessor read returns stored arrayref');
}

# Magical $class ($1) and dying key stringification in constructor
{
  package CtorKeyBoom;
  use overload '""' => sub { die "key_boom\n" }, fallback => 1;
  sub new { bless {}, $_[0] }

  package CtorValSentinel;
  our $DESTROYED = 0;
  sub new { bless {}, $_[0] }
  sub DESTROY { $DESTROYED++ }

  package CtorMagicTarget;
  Class::XSAccessor->import(constructor => 'new');
  Class::XSAccessor::Array->import(
    constructor            => 'new_a',
    positional_constructor => 'new_pa',
  );
}

{
  'CtorMagicTarget' =~ /(.*)/;
  my $oh = CtorMagicTarget::new($1, a => 1);
  isa_ok($oh, 'CtorMagicTarget', 'hash constructor accepts magical $1 class');
  my $oa = CtorMagicTarget::new_a($1);
  isa_ok($oa, 'CtorMagicTarget', 'array constructor accepts magical $1 class');
  my $opa = CtorMagicTarget::new_pa($1, 42);
  isa_ok($opa, 'CtorMagicTarget', 'array positional_constructor accepts magical $1 class');

  local $CtorValSentinel::DESTROYED = 0;
  eval { CtorMagicTarget->new(CtorKeyBoom->new => CtorValSentinel->new) };
  like($@, qr/key_boom/, 'hash constructor croaks on dying key stringification');
  is($CtorValSentinel::DESTROYED, 1, 'hash constructor does not leak value SV when key stringification croaks');
}
