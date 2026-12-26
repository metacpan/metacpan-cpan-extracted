use strict;
use warnings;

use Test::More tests => 114;
use Scalar::Util qw(isweak);
use Class::XSAccessor ();
use Class::XSAccessor::Array ();

sub _hi { 'hi' }

{
  package WeakTracked;
  our $LIVE = 0;
  sub new { $LIVE++; bless { id => $_[1] }, $_[0] }
  sub DESTROY { $LIVE-- }
}

{
  package WeakHash;
  Class::XSAccessor->import(
    constructor => 'new',
    weak_ref    => 1,
    getters     => { get_p => 'p', get_c => 'c' },
    setters     => {
      set_p        => 'p',
      set_strong   => { key => 'strong', weak_ref => 0 },
      cset_p       => { key => 'p', chained => 1 },
    },
    accessors   => {
      acc_p  => 'p',
      cacc_c => { key => 'c', chained => 1 },
    },
  );
}

{
  package WeakArr;
  Class::XSAccessor::Array->import(
    positional_constructor => 'new',
    getters   => { get_0 => 0, get_1 => 1 },
    setters   => {
      set_0  => { index => 0, weak_ref => 1 },
      cset_0 => { index => 0, weak_ref => 1, chained => 1 },
    },
    accessors => {
      acc_1  => { index => 1, weak_ref => 1 },
      cacc_1 => { index => 1, weak_ref => 1, chained => 1 },
    },
  );
}

# 1. Capability discovery
ok(Class::XSAccessor->has_capability('weak_ref'), 'Hash reports weak_ref capability');
ok(Class::XSAccessor::Array->has_capability('weak_ref'), 'Array reports weak_ref capability');

# 2. Hash weak_ref: ref weakening, destruction, non-ref/undef no-op, temporary ref, chained, loops
{
  my $h = WeakHash->new();

  # Strong ref -> weakened in slot, destroyed when last strong ref drops
  local $WeakTracked::LIVE = 0;
  {
    my $ref = WeakTracked->new('h1');
    my $ret = $h->set_p($ref);
    is($ret, $ref, 'hash weak setter returns stored ref');
    ok(isweak($h->{p}), 'hash slot is weakened');
    is($WeakTracked::LIVE, 1, 'referent alive while strong ref in scope');
  }
  is($WeakTracked::LIVE, 0, 'referent destroyed when strong ref leaves scope');
  is($h->get_p, undef, 'hash weak slot becomes undef after referent destroyed');

  # Temporary unreferenced object passed directly weakens & destroys at scope exit
  {
    my $ret = $h->acc_p(WeakTracked->new('tmp'));
    isa_ok($ret, 'WeakTracked', 'hash weak accessor returns temporary while in caller');
    ok(isweak($h->{p}), 'hash slot is weakened for temporary');
  }
  is($WeakTracked::LIVE, 0, 'temporary referent destroyed');
  is($h->acc_p, undef, 'hash weak accessor read returns undef');

  # Non-ref and undef values are silent no-ops
  is($h->set_p(42), 42, 'hash weak setter stores integer without error');
  ok(!isweak($h->{p}), 'integer is not marked weak');
  is($h->acc_p(_hi() . 'ho'), 'hiho', 'hash weak accessor stores PADTMP string');
  is($h->set_p(undef), undef, 'hash weak setter stores undef');

  # Chained weak setter & accessor
  {
    my $r2 = WeakTracked->new('chain');
    is($h->cset_p($r2), $h, 'hash weak chained setter returns self');
    ok(isweak($h->{p}), 'hash weak chained setter weakened slot');
    is($h->cacc_c($r2), $h, 'hash weak chained accessor write returns self');
    ok(isweak($h->{c}), 'hash weak chained accessor weakened slot');
    is($h->cacc_c, $r2, 'hash weak chained accessor read returns ref');
  }
  is($WeakTracked::LIVE, 0, 'chained referents destroyed');
  is($h->get_p, undef, 'chained weak slot 1 became undef');
  is($h->get_c, undef, 'chained weak slot 2 became undef');

  # per-method weak_ref => 0 overrides top-level weak_ref => 1
  {
    my $strong = { keep => 1 };
    $h->set_strong($strong);
    ok(!isweak($h->{strong}), 'per-method weak_ref => 0 keeps strong ref');
  }

  # Warmed loops (void & scalar & list context)
  for my $i (1 .. 5) {
    my $r = { i => $i };
    $h->set_p($r);
    ok(isweak($h->{p}), "hash warmed weak setter ($i)");
    $h->acc_p($r);
    ok(isweak($h->{p}), "hash warmed weak accessor ($i)");
    my @l = $h->cacc_c($r);
    is_deeply(\@l, [$h], "hash warmed weak chained accessor list context ($i)");
  }
}

# 3. Array weak_ref: ref weakening, destruction, non-ref/undef, temporary, chained, warmed loops
{
  my $a = WeakArr->new();

  local $WeakTracked::LIVE = 0;
  {
    my $ref = WeakTracked->new('a1');
    my $ret = $a->set_0($ref);
    is($ret, $ref, 'array weak setter returns stored ref');
    ok(isweak($a->[0]), 'array slot is weakened');
    is($WeakTracked::LIVE, 1, 'array referent alive while strong ref in scope');
  }
  is($WeakTracked::LIVE, 0, 'array referent destroyed when strong ref leaves scope');
  is($a->get_0, undef, 'array weak slot becomes undef after referent destroyed');

  # Temporary
  {
    my $ret = $a->acc_1(WeakTracked->new('atmp'));
    isa_ok($ret, 'WeakTracked', 'array weak accessor returns temporary while in caller');
    ok(isweak($a->[1]), 'array slot is weakened for temporary');
  }
  is($WeakTracked::LIVE, 0, 'array temporary referent destroyed');
  is($a->acc_1, undef, 'array weak accessor read returns undef');

  # Non-ref / PADTMP / undef
  is($a->set_0(99), 99, 'array weak setter stores integer');
  is($a->acc_1(_hi() . 'arr'), 'hiarr', 'array weak accessor stores PADTMP string');
  is($a->set_0(undef), undef, 'array weak setter stores undef');

  # Chained
  {
    my $r2 = WeakTracked->new('achain');
    is($a->cset_0($r2), $a, 'array weak chained setter returns self');
    ok(isweak($a->[0]), 'array weak chained setter weakened slot');
    is($a->cacc_1($r2), $a, 'array weak chained accessor write returns self');
    ok(isweak($a->[1]), 'array weak chained accessor weakened slot');
    is($a->cacc_1, $r2, 'array weak chained accessor read returns ref');
  }
  is($WeakTracked::LIVE, 0, 'array chained referents destroyed');
  is($a->get_0, undef, 'array chained weak slot 0 became undef');
  is($a->get_1, undef, 'array chained weak slot 1 became undef');

  # Warmed loops
  for my $i (1 .. 5) {
    my $r = [ $i ];
    $a->set_0($r);
    ok(isweak($a->[0]), "array warmed weak setter ($i)");
    $a->acc_1($r);
    ok(isweak($a->[1]), "array warmed weak accessor ($i)");
    my @l = $a->cacc_1($r);
    is_deeply(\@l, [$a], "array warmed weak chained accessor list context ($i)");
  }
}

# 4. Arity, bad invocants, non-lvalue rejection, compile-time validation
{
  my $h = WeakHash->new();
  my $a = WeakArr->new();

  for my $pass (1, 2) {
    for my $call (
      [ 'hash weak setter 0 vals',   sub { $h->set_p() } ],
      [ 'hash weak setter 2 vals',   sub { $h->set_p(1, 2) } ],
      [ 'array weak setter 0 vals',  sub { $a->set_0() } ],
      [ 'array weak setter 2 vals',  sub { $a->set_0(1, 2) } ],
    ) {
      my ($label, $code) = @$call;
      my $ok = eval { $code->(); 1 };
      ok(!$ok && $@ =~ /Usage:/, "$label croaks with Usage (pass $pass)");
    }

    for my $expr ('$h->set_p(1) = 2', '$h->acc_p = 2', '$a->set_0(1) = 2', '$a->acc_1 = 2') {
      my $ok = eval "$expr; 1";
      ok(!$ok && $@ =~ /Can't modify non-lvalue subroutine call/, "non-lvalue rejected: $expr (pass $pass)");
    }
  }

  for my $type (qw(getters predicates clearers lvalue_accessors)) {
    my $ok = eval {
      Class::XSAccessor->import(class => 'WeakErrH', $type => { m => { key => 'k', weak_ref => 1 } });
      1;
    };
    ok(!$ok && $@ =~ /Option 'weak_ref' is not supported/, "hash rejects weak_ref on $type");

    my $ok_a = eval {
      Class::XSAccessor::Array->import(class => 'WeakErrA', $type => { m => { index => 0, weak_ref => 1 } });
      1;
    };
    ok(!$ok_a && $@ =~ /Option 'weak_ref' is not supported/, "array rejects weak_ref on $type");
  }
}

# DESTROY rehash/resize, $self-destruction, self-assignment, readonly, and FieldHash
{
  package WeakDestroyRehash;
  sub new { bless { target => $_[1], del => $_[2] }, $_[0] }
  sub DESTROY {
    my ($self) = @_;
    my $t = $self->{target};
    delete $t->{k} if $self->{del};
    for my $i (1 .. 200) {
      $t->{"pad_$i"} = $i;
    }
  }

  package WeakDestroyGrowArr;
  sub new { bless { target => $_[1] }, $_[0] }
  sub DESTROY {
    my ($self) = @_;
    my $t = $self->{target};
    push @$t, (1 .. 10000);
  }

  package WeakSelfDestroySlot;
  sub new { bless { cb => $_[1] }, $_[0] }
  sub DESTROY { $_[0]{cb}->() if $_[0]{cb} }

  package WeakEdgeObj;
  Class::XSAccessor->import(
    constructor => 'new',
    setters     => { set_k => { key => 'k', weak_ref => 1 } },
    accessors   => { acc_k => { key => 'k', weak_ref => 1 } },
  );

  package WeakEdgeArr;
  Class::XSAccessor::Array->import(
    positional_constructor => 'new',
    setters                => { set_0 => { index => 0, weak_ref => 1 } },
    accessors              => { acc_0 => { index => 0, weak_ref => 1 } },
  );
}

{
  my $h1 = WeakEdgeObj->new(k => undef);
  $h1->{k} = WeakDestroyRehash->new($h1, 1);
  my $keep1 = { ok => 1 };
  my $ret1 = $h1->set_k($keep1);
  is($ret1, ($] >= 5.026 ? undef : $keep1),
     'hash weak setter: handles self-deleting DESTROY during rehash');
  ok(!exists $h1->{k}, 'hash weak setter: key deleted after DESTROY');

  my $h2 = WeakEdgeObj->new(k => undef);
  $h2->{k} = WeakDestroyRehash->new($h2, 0);
  my $keep2 = { ok => 2 };
  my $ret2 = $h2->set_k($keep2);
  is($ret2, $keep2, 'hash weak setter: returns new ref after DESTROY rehash');
  ok(isweak($h2->{k}), 'hash weak setter: slot weakened after DESTROY rehash');

  my $a = WeakEdgeArr->new();
  $a->[0] = WeakDestroyGrowArr->new($a);
  my $keepa = [ 'arr' ];
  my $reta = $a->set_0($keepa);
  is($reta, $keepa, 'array weak setter: returns new ref after DESTROY reallocates AvARRAY');
  ok(isweak($a->[0]), 'array weak setter: slot weakened after DESTROY reallocates AvARRAY');

  my $hs1 = WeakEdgeObj->new(k => undef);
  $hs1->{k} = WeakSelfDestroySlot->new(sub { undef $hs1 });
  my $v1 = { x => 1 };
  is($hs1->set_k($v1), $v1, 'hash weak setter survives $self destruction');

  my $hs2 = WeakEdgeObj->new(k => undef);
  $hs2->{k} = WeakSelfDestroySlot->new(sub { undef $hs2 });
  my $v2 = { x => 2 };
  is($hs2->acc_k($v2), $v2, 'hash weak accessor survives $self destruction');

  my $as1 = WeakEdgeArr->new();
  $as1->[0] = WeakSelfDestroySlot->new(sub { undef $as1 });
  my $va1 = [ 'a' ];
  is($as1->set_0($va1), $va1, 'array weak setter survives $self destruction');

  my $as2 = WeakEdgeArr->new();
  $as2->[0] = WeakSelfDestroySlot->new(sub { undef $as2 });
  my $va2 = [ 'b' ];
  is($as2->acc_0($va2), $va2, 'array weak accessor survives $self destruction');

  my @warns;
  local $SIG{__WARN__} = sub { push @warns, $_[0] };
  my $r = { x => 1 };
  my $sh = WeakEdgeObj->new();
  $sh->acc_k($r);
  $sh->acc_k($sh->acc_k);
  my $sa = WeakEdgeArr->new();
  $sa->acc_0($r);
  $sa->acc_0($sa->acc_0);
  is_deeply(\@warns, [], 'weak self-assignment emits zero warnings');

  SKIP: {
    skip 'Perl < 5.8.3 cannot weaken readonly refs', 1 if $] < 5.008_003;
    my $ro_ref = \'const';
    $sh->acc_k($ro_ref);
    ok(isweak($sh->{k}), 'weak_ref weakens ref to readonly scalar');
  }

  my $has_fieldhash = eval { require Hash::Util::FieldHash; 1 };
  SKIP: {
    skip 'Hash::Util::FieldHash not available', 4 unless $has_fieldhash;
    my %fh;
    Hash::Util::FieldHash::fieldhash(%fh);
    my $fh_obj = bless \%fh, 'WeakEdgeObj';
    $fh_obj->{k} = WeakSelfDestroySlot->new(sub { delete $fh_obj->{k} });
    my $fv1 = { ok => 1 };
    my $fret1 = $fh_obj->set_k($fv1);
    is($fret1, ($] >= 5.026 ? undef : $fv1),
       'fieldhash weak setter handles self-deleting DESTROY');
    ok(!exists $fh_obj->{k}, 'fieldhash weak setter: key deleted after DESTROY');
    my $fv2 = { ok => 2 };
    is($fh_obj->acc_k($fv2), $fv2, 'fieldhash weak accessor stores ref');
    ok(isweak($fh_obj->{k}), 'fieldhash weak accessor weakens ref');
  }
}
