use strict;
use warnings;

use Test::More tests => 34;
use Scalar::Util ();
use Class::XSAccessor ();
use Class::XSAccessor::Array ();

{
  package CountingTieScalar;
  sub TIESCALAR {
    my ($class, $val, $counts) = @_;
    bless { val => $val, counts => $counts }, $class;
  }
  sub FETCH {
    my $self = shift;
    $self->{counts}{FETCH}++;
    return $self->{val};
  }
  sub STORE {
    my ($self, $val) = @_;
    $self->{counts}{STORE}++;
    $self->{val} = $val;
  }
}

{
  package MagicHashObj;
  Class::XSAccessor->import(
    class       => 'MagicHashObj',
    constructor => 'new',
    getters     => { get_x => 'x' },
    setters     => { set_x => 'x' },
    accessors   => { x => 'x' },
  );
}

{
  package MagicArrayObj;
  Class::XSAccessor::Array->import(
    class       => 'MagicArrayObj',
    constructor => 'new',
    getters     => { get_x => 0 },
    setters     => { set_x => 0 },
    accessors   => { x => 0 },
  );
}

{
  package OverloadedValue;
  use overload
    '""'     => sub { "str:" . $_[0]->{v} },
    '0+'     => sub { $_[0]->{v} + 0 },
    'bool'   => sub { $_[0]->{v} ? 1 : 0 },
    fallback => 1;
  sub new { bless { v => $_[1] }, $_[0] }
}

{
  package OverloadedHashSelf;
  use overload '""' => sub { "OverloadedHashSelf" }, 'bool' => sub { 0 }, fallback => 1;
  Class::XSAccessor->import(
    class       => 'OverloadedHashSelf',
    constructor => 'new',
    accessors   => ['x'],
  );
}

{
  package OverloadedArraySelf;
  use overload '""' => sub { "OverloadedArraySelf" }, 'bool' => sub { 0 }, fallback => 1;
  Class::XSAccessor::Array->import(
    class     => 'OverloadedArraySelf',
    accessors => { x => 0 },
  );
}

{
  package OverloadedScalarDerefHash;
  use overload '%{}' => sub { { x => 99 } }, fallback => 1;
  Class::XSAccessor->import(
    class     => 'OverloadedScalarDerefHash',
    getters   => ['x'],
  );
  sub new { my $s = 1; bless \$s, shift }
}

# 1. Regex match variable $1 (get magic on RHS)
{
  my $h = MagicHashObj->new();
  my $a = MagicArrayObj->new();

  "alpha_123" =~ /([a-z]+)_(\d+)/;
  is($h->set_x($1), 'alpha', 'hash setter with $1 returns captured value');
  is($a->set_x($2), '123',   'array setter with $2 returns captured value');

  "beta_456" =~ /([a-z]+)_(\d+)/;
  is($h->get_x, 'alpha', 'hash stored $1 did not mutate after subsequent regex');
  is($a->get_x, '123',   'array stored $2 did not mutate after subsequent regex');

  my $h2 = MagicHashObj->new(x => $1);
  "gamma_789" =~ /([a-z]+)_(\d+)/;
  is($h2->get_x, 'beta', 'hash constructor copied $1');
}

# 2. %ENV element (magic scalar on RHS)
{
  local $ENV{CXSA_TEST_MAGIC_VAR} = 'env_val_1';
  my $h = MagicHashObj->new(x => $ENV{CXSA_TEST_MAGIC_VAR});
  is($h->get_x, 'env_val_1', 'constructor with %ENV value');

  $ENV{CXSA_TEST_MAGIC_VAR} = 'env_val_2';
  is($h->get_x, 'env_val_1', 'constructor %ENV value was copied');
  is($h->set_x($ENV{CXSA_TEST_MAGIC_VAR}), 'env_val_2', 'setter with %ENV value');
  is($h->get_x, 'env_val_2', 'getter returns copied %ENV value');
}

# 3. Tied scalar on RHS and LHS
{
  my %counts;
  my $tied;
  tie $tied, 'CountingTieScalar', 'tied_init', \%counts;

  my $h = MagicHashObj->new();
  is($h->set_x($tied), 'tied_init', 'hash setter copies tied scalar RHS');
  cmp_ok($counts{FETCH}, '>=', 1, 'tied scalar RHS FETCH invoked');
  is($h->get_x, 'tied_init', 'hash getter returns copied tied scalar value');

  my $a = MagicArrayObj->new();
  is($a->set_x($tied), 'tied_init', 'array setter copies tied scalar RHS');
  is($a->get_x, 'tied_init', 'array getter returns copied tied scalar value');

  # Pre-install tied scalar as LHS slot
  my %lhs_counts;
  tie $h->{x}, 'CountingTieScalar', 'lhs_init', \%lhs_counts;
  $h->set_x('lhs_updated');
  is($h->get_x, 'lhs_updated', 'setter updates slot that held tied scalar');
  is($lhs_counts{STORE}, 1, 'tied scalar LHS slot STORE invoked on setter');
}

# 4. Dualvar
{
  my $dv = Scalar::Util::dualvar(42, 'forty-two');
  my $h  = MagicHashObj->new();
  $h->set_x($dv);
  my $got = $h->get_x;
  is("$got", 'forty-two', 'dualvar string part preserved');
  is($got + 0, 42, 'dualvar numeric part preserved');
}

# 5. Read-only RHS scalar
{
  my $ro = 'readonly_val';
  Internals::SvREADONLY($ro, 1) if defined &Internals::SvREADONLY;

  my $h = MagicHashObj->new();
  is($h->set_x($ro), 'readonly_val', 'setter accepts read-only scalar');
  is($h->get_x, 'readonly_val', 'getter returns read-only scalar copy');
  eval { $h->set_x('mutable_now') };
  is($@, '', 'overwriting previously read-only value succeeds');
  is($h->get_x, 'mutable_now', 'overwritten value is readable');
}

# 6. Overloaded objects as values and invocants
{
  my $ov = OverloadedValue->new(7);
  my $h  = MagicHashObj->new(x => $ov);
  my $got = $h->get_x;
  isa_ok($got, 'OverloadedValue');
  is("$got", 'str:7', 'overloaded value stringification preserved');
  is($got + 3, 10, 'overloaded value numification preserved');

  my $oh = OverloadedHashSelf->new(x => 'overloaded_hash_ok');
  is($oh->x, 'overloaded_hash_ok', 'overloaded hash invocant (even bool-false) works');
  is($oh->x('updated'), 'updated', 'overloaded hash invocant setter works');

  my $oa = bless ['overloaded_array_ok'], 'OverloadedArraySelf';
  is($oa->x, 'overloaded_array_ok', 'overloaded array invocant (even bool-false) works');

  my $os = OverloadedScalarDerefHash->new();
  my $ok = eval { $os->x; 1 };
  ok(!$ok, 'overloaded scalar ref with %{} fails cleanly as invalid invocant');
  like($@, qr/invalid instance method invocant: no hash ref supplied/, 'overloaded scalar ref error message');
}

# Self-deleting tied scalar FETCH in defined_predicate / Array::predicate
{
  package MagicSelfDelScalar;
  sub TIESCALAR { bless { container => $_[1], key => $_[2], val => $_[3] }, $_[0] }
  sub FETCH {
    my $self = shift;
    if (Scalar::Util::reftype($self->{container}) eq 'HASH') {
      delete $self->{container}{$self->{key}};
    }
    else {
      delete $self->{container}[$self->{key}];
    }
    return $self->{val};
  }

  package MagicPredSelfDelH;
  Class::XSAccessor->import(defined_predicates => { has_x => 'x' });

  package MagicPredSelfDelA;
  Class::XSAccessor::Array->import(predicates => { has_0 => 0 });
}

{
  my $oh = bless {}, 'MagicPredSelfDelH';
  tie $oh->{x}, 'MagicSelfDelScalar', $oh, 'x', 'ALIVE';
  ok($oh->has_x, 'hash defined_predicate survives self-deleting tied scalar (true)');

  tie $oh->{x}, 'MagicSelfDelScalar', $oh, 'x', undef;
  ok(!$oh->has_x, 'hash defined_predicate survives self-deleting tied scalar (false)');

  my $oa = bless [], 'MagicPredSelfDelA';
  tie $oa->[0], 'MagicSelfDelScalar', $oa, 0, 'ALIVE';
  ok($oa->has_0, 'array predicate survives self-deleting tied scalar (true)');

  tie $oa->[0], 'MagicSelfDelScalar', $oa, 0, undef;
  ok(!$oa->has_0, 'array predicate survives self-deleting tied scalar (false)');
}
