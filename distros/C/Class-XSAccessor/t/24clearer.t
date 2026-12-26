use strict;
use warnings;

use Test::More tests => 109;
use Class::XSAccessor ();
use Class::XSAccessor::Array ();

my $HAVE_HASH_UTIL;
BEGIN { $HAVE_HASH_UTIL = eval { require Hash::Util; 1 } }

{
  package ClearTracked;
  our $LIVE = 0;
  sub new { $LIVE++; bless { id => $_[1] }, $_[0] }
  sub DESTROY {
    $LIVE--;
    if ($_[0]->{grow}) {
      my @pad = (1 .. 200);
    }
  }
}

{
  package ClearHash;
  Class::XSAccessor->import(
    constructor       => 'new',
    getters           => { get_a => 'a', get_b => 'b' },
    accessors         => { a => 'a', b => 'b' },
    exists_predicates => { ex_a => 'a', ex_b => 'b' },
    clearers          => {
      clear_a     => 'a',
      clear_b     => { key => 'b' },
      clear_utf8  => "\x{e9}",
      clear_nul   => "k\0nul",
    },
  );
}

{
  package ClearArr;
  Class::XSAccessor::Array->import(
    positional_constructor => 'new',
    getters    => { get_0 => 0, get_1 => 1, get_5 => 5 },
    accessors  => { a0 => 0, a1 => 1 },
    predicates => { has_0 => 0, has_1 => 1 },
    clearers   => {
      clear_0 => 0,
      clear_1 => { index => 1 },
      clear_5 => 5,
    },
  );
}

# 1. Capability discovery
ok(Class::XSAccessor->has_capability('clearers'), 'Hash reports clearers capability');
ok(Class::XSAccessor::Array->has_capability('clearers'), 'Array reports clearers capability');
ok(Class::XSAccessor->can('newxs_clearer'), 'Class::XSAccessor->can(newxs_clearer)');
ok(Class::XSAccessor::Array->can('newxs_clearer'), 'Class::XSAccessor::Array->can(newxs_clearer)');

# 2. Hash clearer: scalar, list, void, missing, undef value, repeated warmed loops
{
  my $h = ClearHash->new(a => 'alpha', b => undef);

  # Scalar context on existing key
  is(scalar($h->clear_a), 'alpha', 'hash clearer returns deleted scalar value');
  ok(!$h->ex_a, 'hash clearer removes key (exists is false)');
  is($h->get_a, undef, 'hash getter returns undef after clear');

  # Missing key returns undef without autovivifying
  is(scalar($h->clear_a), undef, 'hash clearer on missing key returns undef');
  ok(!$h->ex_a, 'hash clearer on missing key does not autovivify');

  # List context
  $h->a('in_list');
  my @del = $h->clear_a;
  is_deeply(\@del, ['in_list'], 'hash clearer in list context returns deleted value');
  my @miss = $h->clear_a;
  is_deeply(\@miss, [undef], 'hash clearer on missing key in list context returns (undef)');

  # Existing key with undef value
  ok($h->ex_b, 'hash key b exists with undef');
  is(scalar($h->clear_b), undef, 'hash clearer on undef-valued key returns undef');
  ok(!$h->ex_b, 'hash clearer removed undef-valued key');

  # Void context + warmed loop
  for my $i (1 .. 5) {
    $h->a("v$i");
    $h->clear_a;
    ok(!$h->ex_a, "hash void clearer iteration $i removes key");
  }

  # Warmed non-void loop
  for my $i (1 .. 5) {
    $h->b("w$i");
    is($h->clear_b, "w$i", "hash warmed clearer iteration $i returns value");
    ok(!$h->ex_b, "hash warmed clearer iteration $i removes key");
  }
}

# 3. Hash refcounts & immediate DESTROY (void & non-void, plus stack-growing DESTROY)
{
  local $ClearTracked::LIVE = 0;
  my $h = ClearHash->new(a => ClearTracked->new('void'));
  is($ClearTracked::LIVE, 1, 'tracked object alive in hash');
  $h->clear_a;
  is($ClearTracked::LIVE, 0, 'hash void clearer destroys referent immediately');

  $h->a(ClearTracked->new('grow'));
  $h->a->{grow} = 1;
  $h->clear_a;
  is($ClearTracked::LIVE, 0, 'hash void clearer with stack-growing DESTROY destroys cleanly');

  $h->a(ClearTracked->new('ret'));
  {
    my $ret = $h->clear_a;
    is($ClearTracked::LIVE, 1, 'hash scalar clearer keeps returned value alive');
    is($ret->{id}, 'ret', 'hash scalar clearer returned tracked object');
  }
  is($ClearTracked::LIVE, 0, 'returned object destroyed when caller scope ends');
}

# 4. UTF-8 canonicalization & embedded NUL keys
{
  my $latin1 = "\x{e9}";
  my $utf8   = "\x{e9}";
  utf8::upgrade($utf8);
  my $h = ClearHash->new($utf8 => 'cafe');
  is($h->clear_utf8, 'cafe', 'hash clearer canonicalizes Latin-1 / UTF-8 key');
  ok(!exists $h->{$latin1}, 'hash clearer deleted upgraded UTF-8 key');

  my $hn = ClearHash->new("k\0nul" => 'nulval', "k\0other" => 'keep');
  is($hn->clear_nul, 'nulval', 'hash clearer deletes embedded NUL key');
  ok(!exists $hn->{"k\0nul"}, 'embedded NUL key deleted');
  is($hn->{"k\0other"}, 'keep', 'sibling NUL key untouched');
}

# 5. Tied and restricted hashes
{
  package TieClearHash;
  sub TIEHASH { bless { d => {}, deleted => 0 }, $_[0] }
  sub FETCH   { $_[0]{d}{$_[1]} }
  sub STORE   { $_[0]{d}{$_[1]} = $_[2] }
  sub EXISTS  { exists $_[0]{d}{$_[1]} }
  sub DELETE  { $_[0]{deleted}++; delete $_[0]{d}{$_[1]} }
}

{
  my %th;
  my $tie = tie %th, 'TieClearHash';
  my $obj = bless \%th, 'ClearHash';
  $obj->a('tied_v');
  is($obj->clear_a, 'tied_v', 'tied hash clearer returns deleted value');
  is($tie->{deleted}, 1, 'tied hash clearer invoked DELETE');
  ok(!$obj->ex_a, 'tied hash key deleted');
}

SKIP: {
  skip 'Hash::Util not available', 4 unless $HAVE_HASH_UTIL;
  my $obj = bless { a => 'r1', b => 'r2' }, 'ClearHash';
  Hash::Util::lock_keys(%$obj, 'a', 'b');
  is($obj->clear_a, 'r1', 'restricted hash clearer deletes allowed key');
  ok(!exists $obj->{a}, 'restricted hash allowed key no longer exists');

  Class::XSAccessor->import(class => 'ClearHash', clearers => { clear_bad => 'disallowed' });
  my $ok_del = eval { $obj->clear_bad; 1 };
  ok(!$ok_del && $@ =~ /disallowed/, 'restricted hash clearer croaks on disallowed key');

  Hash::Util::lock_hash(%$obj);
  my $ok_locked = eval { $obj->clear_b; 1 };
  ok(!$ok_locked && $@ =~ /restricted hash|read-only/i, 'restricted locked hash clearer croaks');
}

# 6. Array clearer: scalar, list, void, out-of-bounds, sparse, refcounts, tied array
{
  my $a = ClearArr->new('p0', 'p1', 'p2');
  is(scalar($a->clear_0), 'p0', 'array clearer returns deleted element 0');
  ok(!$a->has_0, 'array clearer clears slot 0');
  ok(!exists $a->[0], 'array clearer deletes slot 0 (exists is false)');
  is($a->get_0, undef, 'array getter returns undef after clear');
  is(scalar(@$a), 3, 'clearing middle slot preserves array length');

  # Out-of-bounds slot returns undef without autovivifying
  is(scalar($a->clear_5), undef, 'array clearer on out-of-bounds slot returns undef');
  is(scalar(@$a), 3, 'array clearer on out-of-bounds slot does not extend array');

  # List context
  my @del = $a->clear_1;
  is_deeply(\@del, ['p1'], 'array clearer in list context returns deleted value');
  my @miss = $a->clear_5;
  is_deeply(\@miss, [undef], 'array clearer on missing slot in list context returns (undef)');

  # Void context + warmed loop
  for my $i (1 .. 5) {
    $a->a0("av$i");
    $a->clear_0;
    ok(!$a->has_0, "array void clearer iteration $i clears slot");
  }
  for my $i (1 .. 5) {
    $a->a1("aw$i");
    is($a->clear_1, "aw$i", "array warmed clearer iteration $i returns value");
    ok(!$a->has_1, "array warmed clearer iteration $i clears slot");
  }

  # Refcounts
  local $ClearTracked::LIVE = 0;
  my $at = ClearArr->new(ClearTracked->new('arr_void'));
  is($ClearTracked::LIVE, 1, 'tracked object alive in array');
  $at->clear_0;
  is($ClearTracked::LIVE, 0, 'array void clearer destroys referent immediately');

  # Tied array
  {
    package TieClearArr;
    sub TIEARRAY { bless { d => [], deleted => 0 }, $_[0] }
    sub FETCH    { $_[0]{d}[$_[1]] }
    sub STORE    { $_[0]{d}[$_[1]] = $_[2] }
    sub EXISTS   { exists $_[0]{d}[$_[1]] }
    sub DELETE   { $_[0]{deleted}++; delete $_[0]{d}[$_[1]] }
  }

  my @ta;
  my $tarr = tie @ta, 'TieClearArr';
  my $aobj = bless \@ta, 'ClearArr';
  $aobj->a0('ta_val');
  is($aobj->clear_0, 'ta_val', 'tied array clearer returns deleted value');
  is($tarr->{deleted}, 1, 'tied array clearer invoked DELETE');
}

# 7. Arity, bad invocants, non-lvalue rejection, direct newxs_clearer, replace => 0/1
{
  my $h = ClearHash->new(a => 1);
  my $a = ClearArr->new('x');

  for my $pass (1, 2) {
    for my $call (
      [ 'hash clearer 0 args',    sub { ClearHash::clear_a() } ],
      [ 'hash clearer extra arg', sub { $h->clear_a('extra') } ],
      [ 'array clearer 0 args',   sub { ClearArr::clear_0() } ],
      [ 'array clearer extra',    sub { $a->clear_0('extra') } ],
    ) {
      my ($label, $code) = @$call;
      my $ok = eval { $code->(); 1 };
      ok(!$ok && $@ =~ /Usage:/, "$label croaks with Usage (pass $pass)");
    }

    for my $bad_h (undef, [], \'x', 'ClearHash') {
      my $ok = eval { ClearHash::clear_a($bad_h); 1 };
      ok(!$ok && $@ =~ /no hash ref supplied/, "hash clearer rejects bad invocant (pass $pass)");
    }
    for my $bad_a (undef, {}, \'x', 'ClearArr') {
      my $ok = eval { ClearArr::clear_0($bad_a); 1 };
      ok(!$ok && $@ =~ /no array ref supplied/, "array clearer rejects bad invocant (pass $pass)");
    }

    for my $expr ('$h->clear_a = 1', '$a->clear_0 = 1') {
      my $ok = eval "$expr; 1";
      ok(!$ok && $@ =~ /Can't modify non-lvalue subroutine call/, "non-lvalue rejected: $expr (pass $pass)");
    }
  }

  Class::XSAccessor::newxs_clearer('ClearDirect::clr', 'z');
  my $dh = bless { z => 'dz' }, 'ClearDirect';
  is($dh->clr, 'dz', 'direct Hash::newxs_clearer works');
  ok(!exists $dh->{z}, 'direct Hash::newxs_clearer deleted key');

  Class::XSAccessor::Array::newxs_clearer('ClearDirectArr::clr', 0);
  my $da = bless ['da'], 'ClearDirectArr';
  is($da->clr, 'da', 'direct Array::newxs_clearer works');
  ok(!exists $da->[0], 'direct Array::newxs_clearer deleted slot');

  my $ok_norep = eval { Class::XSAccessor->import(class => 'ClearHash', clearers => { clear_a => 'a' }); 1 };
  ok(!$ok_norep && $@ =~ /Cannot replace existing subroutine/, 'clearers respects replace => 0');

  Class::XSAccessor->import(
    class    => 'ClearShort',
    clearers => ['c1', 'c2'],
  );
  my $cs = bless { c1 => 1, c2 => 2 }, 'ClearShort';
  $cs->c1;
  $cs->c2;
  ok(!exists $cs->{c1} && !exists $cs->{c2}, 'clearers arrayref shorthand works');
}
