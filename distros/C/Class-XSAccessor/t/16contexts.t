use strict;
use warnings;

use Test::More tests => 42;
use Class::XSAccessor ();
use Class::XSAccessor::Array ();

{
  package HashCtx;
  Class::XSAccessor->import(
    class              => 'HashCtx',
    constructor        => 'new',
    getters            => { get_a => 'a', get_missing => 'missing' },
    setters            => { set_a => 'a' },
    accessors          => { acc_a => 'a', acc_missing => 'missing' },
    defined_predicates => { def_a => 'a', def_missing => 'missing' },
    exists_predicates  => { ex_a  => 'a', ex_missing  => 'missing' },
    lvalue_accessors   => { lv_a  => 'a' },
    true               => ['is_true'],
    false              => ['is_false'],
  );
  Class::XSAccessor->import(
    class     => 'HashCtx',
    chained   => 1,
    setters   => { cset_a => 'a' },
    accessors => { cacc_a => 'a' },
  );
}

{
  package ArrayCtx;
  Class::XSAccessor::Array->import(
    class       => 'ArrayCtx',
    constructor => 'new',
    getters     => { get_0 => 0, get_5 => 5 },
    setters     => { set_0 => 0 },
    accessors   => { acc_0 => 0, acc_5 => 5 },
    predicates  => { has_0 => 0, has_5 => 5 },
    lvalue_accessors => { lv_0 => 0 },
    true        => ['is_true'],
    false       => ['is_false'],
  );
  Class::XSAccessor::Array->import(
    class     => 'ArrayCtx',
    chained   => 1,
    setters   => { cset_0 => 0 },
    accessors => { cacc_0 => 0 },
  );
}

# 1. Hash contexts: void, scalar, list
{
  my $h = HashCtx->new(a => 'val');

  # Void context (must not die or corrupt stack)
  $h->get_a;
  $h->get_missing;
  $h->set_a('v1');
  $h->cset_a('v2');
  $h->acc_a('v3');
  $h->cacc_a('v4');
  $h->def_a;
  $h->ex_a;
  $h->is_true;
  $h->is_false;
  $h->lv_a;
  HashCtx->new(a => 'discard');
  pass('hash: void-context calls completed cleanly');

  # Scalar context
  is(scalar($h->get_a),       'v4',   'hash: scalar getter');
  is(scalar($h->get_missing), undef,  'hash: scalar missing getter');
  is(scalar($h->set_a('s1')), 's1',   'hash: scalar setter');
  is(scalar($h->cset_a('s2')), $h,    'hash: scalar chained_setter');
  is(scalar($h->acc_a),       's2',   'hash: scalar accessor read');
  is(scalar($h->acc_a('s3')), 's3',   'hash: scalar accessor write');
  is(scalar($h->cacc_a),      's3',   'hash: scalar chained_accessor read');
  is(scalar($h->cacc_a('s4')), $h,    'hash: scalar chained_accessor write');
  is(scalar($h->acc_missing), undef,  'hash: scalar missing accessor read');

  # List context
  my @g   = $h->get_a;
  is_deeply(\@g, ['s4'], 'hash: list getter');

  my @gm  = $h->get_missing;
  is_deeply(\@gm, [undef], 'hash: list missing getter returns (undef)');

  my @am  = $h->acc_missing;
  is_deeply(\@am, [undef], 'hash: list missing accessor returns (undef)');

  my @s   = $h->set_a('l1');
  is_deeply(\@s, ['l1'], 'hash: list setter');

  my @cs  = $h->cset_a('l2');
  is_deeply(\@cs, [$h], 'hash: list chained_setter');

  my @ca  = $h->cacc_a('l3');
  is_deeply(\@ca, [$h], 'hash: list chained_accessor write');

  my @pred = ($h->def_a, $h->ex_a, $h->def_missing, $h->ex_missing);
  ok($pred[0] && $pred[1] && !$pred[2] && !$pred[3], 'hash: list predicates');

  my @ct = HashCtx->new(a => 'in_list');
  is(scalar(@ct), 1, 'hash: list constructor returns 1 element');
  isa_ok($ct[0], 'HashCtx');
}

# 2. true/false constants: immutability and extra args behavior
{
  my $h = HashCtx->new();
  my @t = $h->is_true;
  my @f = $h->is_false;
  is(scalar(@t), 1, 'true returns 1 value in list context');
  is(scalar(@f), 1, 'false returns 1 value in list context');
  ok($t[0], 'true is true');
  ok(!$f[0], 'false is false');

  # Test immutability directly rather than via Internals::SvREADONLY($_[0]):
  # on Perl 5.10.1, loading Test2::API can leave SVs_PADTMP set on PL_sv_yes,
  # causing srefgen (from SvREADONLY's prototype) to copy it to a mutable temp
  # before checking SvREADONLY(), even though PL_sv_yes itself is read-only.
  for my $pass (1, 2) {
    my $ok_t  = eval { sub { $_[0] = 0 }->($h->is_true); 1 };
    my $err_t = $@;
    ok(!$ok_t && $err_t =~ /Modification of a read-only value attempted/,
       "true returns read-only value (pass $pass)");
    my $ok_f  = eval { sub { $_[0] = 1 }->($h->is_false); 1 };
    my $err_f = $@;
    ok(!$ok_f && $err_f =~ /Modification of a read-only value attempted/,
       "false returns read-only value (pass $pass)");
  }

  # Extra arguments to true/false are currently rejected by Usage check
  my $ok_extra = eval { $h->is_true('extra'); 1 };
  ok(!$ok_extra, 'true rejects extra arguments');
}

# 3. Array contexts & non-autovivification on read/predicate
{
  my $a = ArrayCtx->new();
  is(scalar(@$a), 0, 'array: new array is empty');

  # Void & list calls
  $a->get_0;
  $a->has_0;
  my @agm = $a->get_5;
  is_deeply(\@agm, [undef], 'array: list missing getter returns (undef)');

  my @aam = $a->acc_5;
  is_deeply(\@aam, [undef], 'array: list missing accessor read returns (undef)');

  ok(!$a->has_5, 'array: missing predicate is false');
  is(scalar(@$a), 0, 'array: getter/predicate/accessor read must not autovivify @$a');

  is(scalar($a->set_0('x0')),  'x0', 'array: scalar setter');
  is(scalar($a->cset_0('x1')), $a,   'array: scalar chained_setter');
  is(scalar($a->acc_0),        'x1', 'array: scalar accessor read');
  is(scalar($a->cacc_0('x2')), $a,   'array: scalar chained_accessor write');
  is(scalar($a->get_0),        'x2', 'array: scalar getter');
  ok($a->has_0, 'array: predicate true after write');

  my @at = ($a->is_true, $a->is_false);
  ok($at[0] && !$at[1], 'array: true/false constants');
}

# Void-context comma expression stack cleanup / timely DESTROY
{
  my $destroyed = 0;
  {
    package VoidCtxSentinel;
    sub new { bless {}, $_[0] }
    sub DESTROY { $destroyed++ }

    package VoidCtxObj;
    Class::XSAccessor->import(
      constructor => 'new',
      getters     => {
        g  => 'x',
        lg => { key => 'lx', default => 'd' },
      },
      clearers    => { c => 'x', lc => 'lx' },
    );
  }

  my $o = VoidCtxObj->new(x => VoidCtxSentinel->new);
  $o->g, $o->c;
  is($destroyed, 1, 'void getter before clearer does not delay DESTROY');

  $destroyed = 0;
  $o->{lx} = VoidCtxSentinel->new;
  $o->lg, $o->lc;
  is($destroyed, 1, 'void lazy_getter before clearer does not delay DESTROY');
}
