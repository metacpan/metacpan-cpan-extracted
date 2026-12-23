use strict;
use warnings;
use Test::More;

BEGIN {
  eval { require Test::Valgrind; 1 }
    or plan skip_all => 'Test::Valgrind is required to run this author test';
}

use Test::Valgrind;

{
  package VG::HashObj;
  use Class::XSAccessor
    constructor        => 'new',
    getters            => { get_foo => 'foo', get_bar => 'bar' },
    setters            => ['foo'],
    accessors          => { bar => 'bar' },
    lvalue_accessors   => { lv => 'lv' },
    exists_predicates  => { exists_bar => 'bar' },
    defined_predicates => { def_bar => 'bar' },
    true               => ['is_true'],
    false              => ['is_false'];
  use Class::XSAccessor
    chained => 1,
    setters => { cset_foo => 'foo' };
}

{
  package VG::ArrayObj;
  use Class::XSAccessor::Array
    constructor            => 'new',
    positional_constructor => 'new_pos',
    getters                => { get_0 => 0 },
    setters          => { set_0 => 0 },
    accessors        => { acc_0 => 0 },
    predicates       => { has_0 => 0 },
    lvalue_accessors => { lv_0 => 0 };
}

{
  package VG::X2;
  use Class::XSAccessor {
    constructor => 'new',
    getters     => [qw/err params/],
  };
}

{
  package VG::DestroyObj;
  use Class::XSAccessor
    constructor => 'new',
    accessors   => { val => 'val' };
  sub DESTROY {
    my ($self) = @_;
    my $v = $self->val;
    $self->val("${v}_bye");
  }
}

# 1. Basic hash & array accessors including PADTMP writes
my $h = VG::HashObj->new(foo => 'a', bar => 'b');
for (1 .. 10) {
  $h->foo("v$_");
  my $r = $h->bar("pad$_" . "_x");
  is($r, "pad${_}_x", "hash accessor PADTMP return ($_)");
}
is($h->get_foo, 'v10', 'hash getter');
is($h->cset_foo('chain'), $h, 'hash chained setter');
$h->lv = 'lvval';
is($h->lv, 'lvval', 'hash lvalue');
ok($h->exists_bar && $h->def_bar, 'hash predicates');
ok($h->is_true && !$h->is_false, 'hash constants');

my $a = VG::ArrayObj->new();
for (1 .. 10) {
  $a->set_0("arr$_");
  my $r = $a->acc_0("ap$_" . "_y");
  is($r, "ap${_}_y", "array accessor PADTMP return ($_)");
}
is($a->get_0, 'ap10_y', 'array getter');
$a->lv_0 = 'alv';
is($a->lv_0, 'alv', 'array lvalue');
ok($a->has_0, 'array predicate');

my $apos = VG::ArrayObj->new_pos('pos0', 'pos1');
is($apos->get_0, 'pos0', 'array positional_constructor');

# 2. Uneven constructor arguments exception loop (must not leak)
for (1 .. 500) {
  eval { VG::X2->new('something'); };
}
like($@, qr/Uneven number of arguments/, 'uneven constructor args croaks cleanly');

# 3. Object surviving until global destruction (DESTROY uses XS accessor)
our $GLOBAL_DESTROY_OBJ = VG::DestroyObj->new(val => 'gd');
ok(defined $GLOBAL_DESTROY_OBJ, 'global destruction test object created');

done_testing();
