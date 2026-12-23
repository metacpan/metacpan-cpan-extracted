use strict;
use warnings;

use Test::More tests => 56;
use Class::XSAccessor::Array ();

{
  package PosTracked;
  our $LIVE = 0;
  sub new { $LIVE++; bless { id => $_[1] }, $_[0] }
  sub DESTROY { $LIVE-- }
}

{
  package PosArray;
  Class::XSAccessor::Array->import(
    constructor            => 'new_empty',
    positional_constructor => 'new',
    getters                => { get_0 => 0, get_1 => 1, get_2 => 2, get_199 => 199 },
    setters                => { set_0 => 0 },
    accessors              => { acc_1 => 1 },
  );
}

{
  package PosArraySub;
  our @ISA = ('PosArray');
}

{
  package PosArrayPlural;
  Class::XSAccessor::Array->import({
    positional_constructors => [ 'create', 'spawn' ],
    getters                 => { get_0 => 0, get_1 => 1 },
  });
}

{
  package PosArrayTarget;
  Class::XSAccessor::Array->import(
    class                  => 'PosArrayTarget',
    positional_constructor => 'make',
    getters                => { get_0 => 0 },
  );
}

{
  package PosReplace;
  sub build { 'orig' }
}

sub _hi { 'hi' }

# 1. 0 args -> empty blessed arrayref; coexistence with constructor => 'new_empty'
{
  my $empty = PosArray->new();
  isa_ok($empty, 'PosArray', '0-arg positional_constructor returns blessed object');
  is(ref($empty), 'PosArray', '0-arg positional_constructor ref');
  is_deeply([ @$empty ], [], '0-arg positional_constructor yields empty array');

  my $discard = PosArray->new_empty('ignored', 'args');
  is_deeply([ @$discard ], [], 'regular constructor still discards args');
}

# 2. Positional args: scalars, undef, refs, PADTMP expressions, large arg list
{
  my $ref = { k => 'v' };
  my $obj = PosArray->new('alpha', undef, $ref, _hi() . 'ho');
  is(scalar(@$obj), 4, 'positional args: 4 elements stored');
  is($obj->get_0, 'alpha', 'positional arg 0');
  is($obj->get_1, undef, 'positional arg 1 (undef preserved)');
  is($obj->get_2, $ref, 'positional arg 2 (ref preserved)');
  is($obj->[3], 'hiho', 'positional arg 3 (PADTMP copied)');

  my @many = map { "v$_" } 0 .. 199;
  my $big = PosArray->new(@many);
  is(scalar(@$big), 200, 'large arg list: 200 elements stored');
  is($big->get_0, 'v0', 'large arg list: first element');
  is($big->get_199, 'v199', 'large arg list: last element');
}

# 3. Copy semantics: mutating caller variables does not mutate object slots
{
  my ($x, $y) = ('first', 'second');
  my $obj = PosArray->new($x, $y);
  $x = 'mutated_x';
  $y = 'mutated_y';
  is($obj->get_0, 'first', 'copy semantics: slot 0 unaffected by caller mutation');
  is($obj->get_1, 'second', 'copy semantics: slot 1 unaffected by caller mutation');
}

# 4. Magical RHS ($1, tied scalar, and dying tied scalar)
{
  'pos_magic_42' =~ /(pos_magic_\d+)/;
  my $m = PosArray->new($1);
  'other_99' =~ /(other_\d+)/;
  is($m->get_0, 'pos_magic_42', 'magical $1 copied at construction time');

  {
    package TiePosScalar;
    sub TIESCALAR { bless { val => $_[1], die => $_[2] }, $_[0] }
    sub FETCH {
      die "boom in tied FETCH" if $_[0]{die};
      return $_[0]{val};
    }
  }

  my $ts;
  tie $ts, 'TiePosScalar', 'from_tie', 0;
  my $mt = PosArray->new($ts);
  is($mt->get_0, 'from_tie', 'tied scalar copied via get magic');

  local $PosTracked::LIVE = 0;
  my $td;
  tie $td, 'TiePosScalar', 'unused', 1;
  my $ok = eval { PosArray->new(PosTracked->new('before_die'), $td); 1 };
  my $err = $@ || '';
  ok(!$ok && $err =~ /boom in tied FETCH/, 'dying tied arg croaks cleanly');
  is($PosTracked::LIVE, 0, 'no leak when arg FETCH croaks mid-construction');
}

# 5. Instance call ($obj->new), subclassing, void/scalar/list context, refcounts
{
  my $base = PosArray->new('b0');
  my $clone_cls = $base->new('c0', 'c1');
  isa_ok($clone_cls, 'PosArray');
  is($clone_cls->get_0, 'c0', '$obj->new populates positional args');
  is($clone_cls->get_1, 'c1', '$obj->new populates arg 1');

  my $sub = PosArraySub->new('s0', 's1');
  isa_ok($sub, 'PosArraySub', 'subclass positional_constructor blesses into subclass');
  is($sub->get_0, 's0', 'subclass inherits XS getter');
  my $sub2 = $sub->new('s2');
  isa_ok($sub2, 'PosArraySub', '$sub->new blesses into ref($sub)');
  is($sub2->get_0, 's2', '$sub->new populates positional arg');

  local $PosTracked::LIVE = 0;
  PosArray->new(PosTracked->new('void'));
  is($PosTracked::LIVE, 0, 'void context destroys constructed object immediately');

  my @list = PosArray->new('l0', 'l1');
  is(scalar(@list), 1, 'list context returns 1 object');
  isa_ok($list[0], 'PosArray');
  is($list[0]->get_1, 'l1', 'list context object populated');

  my $outer;
  {
    $outer = do { PosArray->new(PosTracked->new('inner')) };
    is($PosTracked::LIVE, 1, 'refcount alive inside inner scope');
  }
  is($PosTracked::LIVE, 1, 'refcount survives inner scope when held outside');
  undef $outer;
  is($PosTracked::LIVE, 0, 'refcount drops to 0 on outer undef');
}

# 6. Repeated calls in a loop (cold _init -> warmed optimized entersub)
{
  for my $i (1 .. 5) {
    my $o = PosArray->new("r$i", _hi() . $i);
    is($o->get_0, "r$i", "loop iteration $i slot 0");
    is($o->get_1, "hi$i", "loop iteration $i slot 1");
  }
}

# 7. Bad invocants and embedded NUL in newxs_positional_constructor
{
  for my $bad (
    [ 'undef',         sub { PosArray::new(undef) },           qr/undefined value/ ],
    [ 'unblessed []',  sub { PosArray::new([]) },              qr/unblessed reference/ ],
    [ 'unblessed {}',  sub { PosArray::new({}) },              qr/unblessed reference/ ],
  ) {
    my ($label, $code, $re) = @$bad;
    my $ok = eval { $code->(); 1 };
    my $err = $@ || '';
    ok(!$ok && $err =~ $re, "bad invocant ($label) croaks as expected");
  }

  my $main_obj = PosArray::new('', 'in_main');
  is(ref($main_obj), 'main', 'empty string invocant blesses into main like Perl bless');

  my $ok_nul = eval { Class::XSAccessor::Array::newxs_positional_constructor("PosArray::bad\0name"); 1 };
  like($@, qr/embedded NUL byte/, 'newxs_positional_constructor rejects embedded NUL');
}

# 8. positional_constructors => [...], class => ..., hashref syntax, replace => 0/1
{
  my $p1 = PosArrayPlural->create('p1_0', 'p1_1');
  my $p2 = PosArrayPlural->spawn('p2_0');
  isa_ok($p1, 'PosArrayPlural');
  isa_ok($p2, 'PosArrayPlural');
  is($p1->get_1, 'p1_1', 'positional_constructors first alias works');
  is($p2->get_0, 'p2_0', 'positional_constructors second alias works');

  my $t = PosArrayTarget->make('target_0');
  isa_ok($t, 'PosArrayTarget');
  is($t->get_0, 'target_0', 'class => ... with positional_constructor works');

  my $ok_no_rep = eval q{
    package PosReplace;
    Class::XSAccessor::Array->import(positional_constructor => 'build');
    1;
  };
  ok(!$ok_no_rep && $@ =~ /Cannot replace existing subroutine/, 'replace => 0 refuses overwrite');

  my $ok_rep = eval q{
    package PosReplace;
    Class::XSAccessor::Array->import(
      replace                => 1,
      positional_constructor => 'build',
      getters                => { get_0 => 0 },
    );
    1;
  };
  ok($ok_rep, 'replace => 1 allows overwrite');
  is(PosReplace->build('replaced')->get_0, 'replaced', 'replaced positional_constructor works');
}
