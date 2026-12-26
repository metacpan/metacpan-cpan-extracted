use strict;
use warnings;

use Test::More tests => 39;
use Scalar::Util ();
use Class::XSAccessor ();
use Class::XSAccessor::Array ();

{
  package TrackedVal;
  our $LIVE = 0;
  sub new { $LIVE++; bless { id => $_[1] }, $_[0] }
  sub DESTROY { $LIVE-- }
}

{
  package LeakHashObj;
  our $LIVE = 0;
  Class::XSAccessor->import(
    class            => 'LeakHashObj',
    constructor      => 'new',
    getters          => { get_a => 'a', get_b => 'b' },
    setters          => { set_a => 'a' },
    accessors        => { a => 'a' },
    lvalue_accessors => { lv => 'lv' },
  );
  Class::XSAccessor->import(
    class   => 'LeakHashObj',
    chained => 1,
    setters => { cset_a => 'a' },
  );
  sub new_tracked { $LIVE++; bless { lv => $_[1] }, $_[0] }
  sub DESTROY { $LIVE-- }
}

{
  package LeakArrayObj;
  our $LIVE = 0;
  Class::XSAccessor::Array->import(
    class            => 'LeakArrayObj',
    constructor      => 'new',
    getters          => { get_a => 0 },
    setters          => { set_a => 0 },
    accessors        => { a => 0 },
    lvalue_accessors => { lv => 1 },
  );
  Class::XSAccessor::Array->import(
    class   => 'LeakArrayObj',
    chained => 1,
    setters => { cset_a => 0 },
  );
  sub new_tracked { $LIVE++; bless [ undef, $_[1] ], $_[0] }
  sub DESTROY { $LIVE-- }
}

# 1. Hash lvalue_accessor leak check
{
  local $TrackedVal::LIVE = 0;
  local $LeakHashObj::LIVE = 0;

  my $rc_before;
  my $rc_after;
  {
    my $obj = LeakHashObj->new_tracked(TrackedVal->new('h_lv'));
    is($TrackedVal::LIVE, 1, 'hash lvalue: TrackedVal alive');
    $rc_before = Internals::SvREFCNT($obj->{lv}) if defined &Internals::SvREFCNT;

    for (1 .. 50) {
      my $x = $obj->lv;
    }

    $rc_after = Internals::SvREFCNT($obj->{lv}) if defined &Internals::SvREFCNT;
  }

  is($TrackedVal::LIVE, 0, 'hash lvalue: TrackedVal destroyed after 50 reads and scope exit');
  is($LeakHashObj::LIVE, 0, 'hash lvalue: LeakHashObj destroyed');
  SKIP: {
    skip 'Internals::SvREFCNT not available', 1 unless defined &Internals::SvREFCNT;
    is($rc_after, $rc_before, 'hash lvalue: SvREFCNT does not grow across 50 calls');
  }
}

# 2. Array lvalue_accessor leak check
{
  local $TrackedVal::LIVE = 0;
  local $LeakArrayObj::LIVE = 0;

  my $rc_before;
  my $rc_after;
  {
    my $obj = LeakArrayObj->new_tracked(TrackedVal->new('a_lv'));
    is($TrackedVal::LIVE, 1, 'array lvalue: TrackedVal alive');
    $rc_before = Internals::SvREFCNT($obj->[1]) if defined &Internals::SvREFCNT;

    for (1 .. 50) {
      my $x = $obj->lv;
    }

    $rc_after = Internals::SvREFCNT($obj->[1]) if defined &Internals::SvREFCNT;
  }

  is($TrackedVal::LIVE, 0, 'array lvalue: TrackedVal destroyed after 50 reads and scope exit');
  is($LeakArrayObj::LIVE, 0, 'array lvalue: LeakArrayObj destroyed');
  SKIP: {
    skip 'Internals::SvREFCNT not available', 1 unless defined &Internals::SvREFCNT;
    is($rc_after, $rc_before, 'array lvalue: SvREFCNT does not grow across 50 calls');
  }
}

# 3. lvalue_accessor: local, sub alias, and overwrite
{
  local $TrackedVal::LIVE = 0;
  my $obj = LeakHashObj->new();
  $obj->lv = 'initial';
  substr($obj->lv, 0, 4) = 'XXXX';
  is($obj->lv, 'XXXXial', 'hash lvalue: substr lvalue write works');
  $obj->lv =~ s/XXXX/YYYY/;
  is($obj->lv, 'YYYYial', 'hash lvalue: regex substitution on lvalue works');

  my $alias_writer = sub { $_[0] = 'via_alias' };
  $alias_writer->($obj->lv);
  is($obj->lv, 'via_alias', 'hash lvalue: sub arg alias write works');

  $obj->lv = TrackedVal->new('will_be_overwritten');
  is($TrackedVal::LIVE, 1, 'hash lvalue: TrackedVal stored via lvalue');
  $obj->lv = 'plain';
  is($TrackedVal::LIVE, 0, 'hash lvalue: overwritten TrackedVal destroyed immediately');
}

# 4. Setters & accessors: immediate destruction on overwrite and undef
{
  local $TrackedVal::LIVE = 0;
  my $h = LeakHashObj->new();
  $h->set_a(TrackedVal->new('h1'));
  is($TrackedVal::LIVE, 1, 'hash setter: TrackedVal alive');
  $h->set_a(TrackedVal->new('h2'));
  is($TrackedVal::LIVE, 1, 'hash setter: old TrackedVal destroyed on overwrite');
  $h->a(undef);
  is($TrackedVal::LIVE, 0, 'hash accessor: TrackedVal destroyed on undef overwrite');

  my $a = LeakArrayObj->new();
  $a->set_a(TrackedVal->new('a1'));
  is($TrackedVal::LIVE, 1, 'array setter: TrackedVal alive');
  $a->cset_a(undef);
  is($TrackedVal::LIVE, 0, 'array chained_setter: TrackedVal destroyed on undef overwrite');
}

# 5. Weak reference stored directly in hash slot
{
  local $TrackedVal::LIVE = 0;
  my $h = LeakHashObj->new();
  {
    my $target = TrackedVal->new('weak_target');
    $h->{a} = $target;
    Scalar::Util::weaken($h->{a});
    ok(Scalar::Util::isweak($h->{a}), 'slot is weak');
    my $got = $h->get_a;
    isa_ok($got, 'TrackedVal');
    ok(Scalar::Util::isweak($h->{a}), 'getter did not unweaken slot');
  }
  is($TrackedVal::LIVE, 0, 'weakened target destroyed when strong ref leaves scope');
  is($h->get_a, undef, 'getter returns undef after weakened target destroyed');
}

# 6. Dying temporary invocants & mid-setter $self destruction (PERL_RC_STACK sensitive)
{
  my $v = LeakHashObj->new(a => 'hello')->get_a;
  is($v, 'hello', 'chained temporary invocant ->get_a');

  my $identity = sub { $_[0] };
  my $v2 = $identity->(LeakHashObj->new(a => 'world')->get_a);
  is($v2, 'world', 'temporary invocant passed through sub');

  {
    package SelfKiller;
    sub new { bless { cb => $_[1] }, $_[0] }
    sub DESTROY { $_[0]->{cb}->() if $_[0]->{cb} }
  }

  my $holder;
  my $killed_self = 0;
  {
    local $LeakHashObj::LIVE = 0;
    my $self_obj = LeakHashObj->new_tracked(undef);
    $holder = $self_obj;
    $self_obj->set_a(SelfKiller->new(sub { undef $holder; $killed_self = 1 }));
    # When set_a('replacement') overwrites SelfKiller, $holder is cleared mid-setter.
    $holder->set_a('replacement');
    is($killed_self, 1, 'mid-setter DESTROY ran');
    undef $self_obj;
    is($LeakHashObj::LIVE, 0, 'LeakHashObj destroyed cleanly after mid-setter drop');
  }

  # Scalar-context chained_setter with mid-setter drop
  $killed_self = 0;
  {
    local $LeakHashObj::LIVE = 0;
    my $self_obj = LeakHashObj->new_tracked(undef);
    $holder = $self_obj;
    $self_obj->set_a(SelfKiller->new(sub { undef $holder; $killed_self = 1 }));
    my $ret = $self_obj->cset_a('replacement2');
    isa_ok($ret, 'LeakHashObj', 'cset_a returns valid $self when another alias is cleared mid-setter');
    undef $self_obj;
    undef $ret;
    is($LeakHashObj::LIVE, 0, 'LeakHashObj destroyed after chained return value leaves scope');
  }
}

# 7. Constructor destruction
{
  local $TrackedVal::LIVE = 0;
  {
    my $h = LeakHashObj->new(a => TrackedVal->new('ctor'));
    is($TrackedVal::LIVE, 1, 'constructor: TrackedVal alive');
  }
  is($TrackedVal::LIVE, 0, 'constructor: TrackedVal destroyed when object leaves scope');
}

# 8. Tied container croaks in store paths must not leak PVLV / tied object
{
  my $tied_destroyed = 0;

  {
    package LeakDieStoreTieH;
    sub TIEHASH { bless { d => {} }, $_[0] }
    sub FETCH   { $_[0]{d}{$_[1]} }
    sub STORE   { die "boom_h\n" }
    sub DESTROY { $tied_destroyed++ }

    package LeakDieStoreTieA;
    sub TIEARRAY { bless { d => [] }, $_[0] }
    sub FETCH    { $_[0]{d}[$_[1]] }
    sub STORE    { die "boom_a\n" }
    sub DESTROY  { $tied_destroyed++ }

    package LeakDieStoreObjH;
    Class::XSAccessor->import(
      setters => {
        set_n => 'k',
        set_w => { key => 'k', weak_ref => 1 },
      },
    );

    package LeakDieStoreObjA;
    Class::XSAccessor::Array->import(
      setters => {
        set_n => 0,
        set_w => { index => 0, weak_ref => 1 },
      },
    );
  }

  for my $m (qw(set_n set_w)) {
    $tied_destroyed = 0;
    {
      my %th;
      tie %th, 'LeakDieStoreTieH';
      my $oh = bless \%th, 'LeakDieStoreObjH';
      eval { $oh->$m({ a => 1 }) };
      like($@, qr/boom_h/, "hash $m croaks from tied STORE");
    }
    is($tied_destroyed, 1, "hash $m does not leak tied hash on croak");
  }

  for my $m (qw(set_n set_w)) {
    $tied_destroyed = 0;
    {
      my @ta;
      tie @ta, 'LeakDieStoreTieA';
      my $oa = bless \@ta, 'LeakDieStoreObjA';
      eval { $oa->$m([ 1 ]) };
      like($@, qr/boom_a/, "array $m croaks from tied STORE");
    }
    is($tied_destroyed, 1, "array $m does not leak tied array on croak");
  }
}
