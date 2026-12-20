use strict;
use warnings;

use Test::More tests => 56;
use Tie::Hash ();
use Hash::Util ();
use Class::XSAccessor ();

{
  package CountingTieHash;
  our @ISA = ('Tie::StdHash');

  sub TIEHASH {
    my ($class, $counts) = @_;
    bless { data => {}, counts => $counts }, $class;
  }
  sub FETCH {
    my ($self, $key) = @_;
    $self->{counts}{FETCH}++;
    return $self->{data}{$key};
  }
  sub STORE {
    my ($self, $key, $val) = @_;
    $self->{counts}{STORE}++;
    return $self->{data}{$key} = $val;
  }
  sub EXISTS {
    my ($self, $key) = @_;
    $self->{counts}{EXISTS}++;
    return exists $self->{data}{$key};
  }
  sub DELETE {
    my ($self, $key) = @_;
    $self->{counts}{DELETE}++;
    return delete $self->{data}{$key};
  }
}

{
  package TiedRestrictedObj;
  Class::XSAccessor->import(
    class              => 'TiedRestrictedObj',
    getters            => { get_a => 'a', get_b => 'b', get_bad => 'disallowed' },
    setters            => { set_a => 'a', set_b => 'b', set_bad => 'disallowed' },
    accessors          => { acc_a => 'a', acc_bad => 'disallowed' },
    defined_predicates => { def_a => 'a', def_b => 'b' },
    exists_predicates  => { ex_a  => 'a', ex_b  => 'b', ex_bad => 'disallowed' },
    lvalue_accessors   => { lv_a  => 'a', lv_b  => 'b', lv_bad => 'disallowed' },
  );
  Class::XSAccessor->import(
    class     => 'TiedRestrictedObj',
    chained   => 1,
    setters   => { cset_a => 'a', cset_bad => 'disallowed' },
    accessors => { cacc_a => 'a', cacc_bad => 'disallowed' },
  );
}

# 1. Tied hash (Tie::StdHash + CountingTieHash)
{
  my %counts;
  my %h;
  tie %h, 'CountingTieHash', \%counts;
  my $obj = bless \%h, 'TiedRestrictedObj';

  ok(!$obj->ex_a, 'tied hash: exists_predicate false before store');
  is($counts{EXISTS}, 1, 'tied hash: EXISTS called once');

  ok(!$obj->def_a, 'tied hash: defined_predicate false before store');
  is($obj->set_a('v1'), 'v1', 'tied hash: setter returns value');
  is($counts{STORE}, 1, 'tied hash: STORE called once on setter');
  is($obj->get_a, 'v1', 'tied hash: getter reads stored value');

  ok($obj->ex_a, 'tied hash: exists_predicate true after store');
  ok($obj->def_a, 'tied hash: defined_predicate true after store');

  is($obj->cset_a('v2'), $obj, 'tied hash: chained_setter returns $obj');
  is($obj->acc_a, 'v2', 'tied hash: accessor read');
  is($obj->acc_a('v3'), 'v3', 'tied hash: accessor write');
  is($obj->cacc_a('v4'), $obj, 'tied hash: chained_accessor write returns $obj');
  is($obj->cacc_a, 'v4', 'tied hash: chained_accessor read');

  $obj->set_a(undef);
  ok($obj->ex_a, 'tied hash: exists_predicate true for undef');
  ok(!$obj->def_a, 'tied hash: defined_predicate false for undef');

  # lvalue_accessor on tied hash
  eval { $obj->lv_a = 'v5' };
  is($@, '', 'tied hash: lvalue_accessor assignment does not die');
  is($obj->get_a, 'v5', 'tied hash: lvalue_accessor assignment visible via getter');
}

# 2. Restricted hashes: Hash::Util::lock_keys
{
  my $obj = bless { a => 'init' }, 'TiedRestrictedObj';
  Hash::Util::lock_keys(%$obj, 'a');

  is($obj->get_a, 'init', 'locked hash: getter on allowed key works');
  is($obj->set_a('ok1'), 'ok1', 'locked hash: setter on allowed key works');
  is($obj->acc_a('ok2'), 'ok2', 'locked hash: accessor on allowed key works');
  is($obj->cset_a('ok3'), $obj, 'locked hash: chained_setter on allowed key works');
  is($obj->cacc_a('ok4'), $obj, 'locked hash: chained_accessor on allowed key works');
  is($obj->get_a, 'ok4', 'locked hash: updated value visible');

  # Disallowed key writes must throw
  for my $pair (
    [ 'setter',           sub { $obj->set_bad('x') } ],
    [ 'accessor',         sub { $obj->acc_bad('x') } ],
    [ 'chained_setter',   sub { $obj->cset_bad('x') } ],
    [ 'chained_accessor', sub { $obj->cacc_bad('x') } ],
    [ 'lvalue_accessor',  sub { $obj->lv_bad = 'x' } ],
  ) {
    my ($label, $code) = @$pair;
    my $ok = eval { $code->(); 1 };
    ok(!$ok, "locked hash: $label on disallowed key throws");
    like($@, qr/Attempt to access disallowed key|read-only/, "locked hash: $label error message");
  }

  # Disallowed key reads must throw
  for my $pair (
    [ 'getter',   sub { $obj->get_bad } ],
    [ 'accessor', sub { $obj->acc_bad } ],
  ) {
    my ($label, $code) = @$pair;
    my $ok = eval { $code->(); 1 };
    ok(!$ok, "locked hash: $label read on disallowed key throws");
    like($@, qr/Attempt to access disallowed key/, "locked hash: $label read error message");
  }
}

# 3. Leak check: failed setter on locked hash must not leak RHS copy
{
  my $destroyed = 0;
  {
    package LeakGuard;
    sub new { bless {}, shift }
    sub DESTROY { $destroyed++ }
  }

  my $obj = bless { a => 1 }, 'TiedRestrictedObj';
  Hash::Util::lock_keys(%$obj, 'a');

  {
    my $g = LeakGuard->new();
    eval { $obj->set_bad($g) };
    like($@, qr/Attempt to access disallowed key/, 'locked hash: set_bad croaks with guard arg');
  }
  is($destroyed, 1, 'locked hash: guard object destroyed when set_bad croaks');
}

# 4. lock_value and lock_hash (if available in Hash::Util)
SKIP: {
  skip 'Hash::Util::lock_value not available', 4
    unless Hash::Util->can('lock_value') && Hash::Util->can('lock_hash');

  my $obj = bless { a => 'fixed' }, 'TiedRestrictedObj';
  Hash::Util::lock_keys(%$obj, 'a');
  Hash::Util::lock_value(%$obj, 'a');

  is($obj->get_a, 'fixed', 'lock_value: getter works');
  my $ok = eval { $obj->set_a('changed'); 1 };
  ok(!$ok, 'lock_value: setter on locked value throws');
  like($@, qr/Modification of a read-only value/, 'lock_value: read-only error');

  Hash::Util::lock_hash(%$obj);
  is($obj->get_a, 'fixed', 'lock_hash: getter still works');
}

# 5. Restricted hash placeholders (unset / deleted allowed keys)
{
  my $obj = bless { a => 'init' }, 'TiedRestrictedObj';
  Hash::Util::lock_keys(%$obj, 'a', 'b');

  is($obj->get_b, undef, 'placeholder: getter on unset allowed key returns undef');
  ok(!$obj->ex_b, 'placeholder: exists_predicate false on unset allowed key');
  ok(!$obj->def_b, 'placeholder: defined_predicate false on unset allowed key');
  ok(!$obj->ex_bad, 'restricted hash: exists_predicate false on disallowed key');

  is($obj->set_b('filled'), 'filled', 'placeholder: setter populates unset allowed key');
  ok($obj->ex_b, 'placeholder: exists_predicate true after set');
  is($obj->get_b, 'filled', 'placeholder: getter returns populated value');

  delete $obj->{b};
  ok(!$obj->ex_b, 'placeholder: exists_predicate false after delete');
  $obj->lv_b = 'via_lv';
  is($obj->get_b, 'via_lv', 'placeholder: lvalue_accessor repopulates deleted allowed key');
}

# 6. Hash::Util::FieldHash (PERL_MAGIC_uvar without tie)
SKIP: {
  skip 'Hash::Util::FieldHash not available', 4
    unless eval { require Hash::Util::FieldHash; 1 };

  Hash::Util::FieldHash::fieldhash(my %fh);
  my $obj = bless \%fh, 'TiedRestrictedObj';

  is($obj->set_a('uvar_val'), 'uvar_val', 'FieldHash: setter stores value');
  is($obj->get_a, 'uvar_val', 'FieldHash: getter reads value');
  ok($obj->ex_a, 'FieldHash: exists_predicate true');
  ok($obj->def_a, 'FieldHash: defined_predicate true');
}
