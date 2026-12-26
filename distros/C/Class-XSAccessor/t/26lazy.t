use strict;
use warnings;

use Config;
use Test::More tests => 163;
use Scalar::Util qw(isweak);
use Class::XSAccessor ();
use Class::XSAccessor::Array ();

my $CAN_ITHREADS = $Config{useithreads} && eval { require threads; 1 };

{
  package LazyTracked;
  our $LIVE = 0;
  sub new { $LIVE++; bless { id => $_[1] }, $_[0] }
  sub DESTROY { $LIVE-- }
}

{
  package LazyHash;
  our $CODE_CALLS    = 0;
  our $BUILDER_CALLS = 0;
  our $UNDEF_CALLS   = 0;
  our $DIE_NEXT      = 1;

  Class::XSAccessor->import(
    constructor       => 'new',
    exists_predicates => { has_u => 'u', has_d => 'd', has_c => 'c' },
    clearers          => { clear_c => 'c', clear_b => 'b' },
    getters           => {
      g_static => { key => 's', default => 'static_val' },
      g_zero   => { key => 'z', default => 0 },
      g_empty  => { key => 'e', default => '' },
      g_undef  => { key => 'ud', default => undef },
      g_code   => { key => 'c', default => sub { $CODE_CALLS++; "code_" . ($_[0]->{seed} || 0) } },
      g_build  => { key => 'b', builder => '_build_b' },
      g_undefb => { key => 'u', builder => '_build_undef' },
      g_die    => { key => 'd', builder => '_build_die' },
      g_weak   => { key => 'w', builder => '_build_weak', weak_ref => 1 },
      g_reent  => { key => 'r', builder => '_build_reent' },
    },
    accessors         => {
      a_code   => { key => 'ac', default => sub { $CODE_CALLS++; 'acc_def' } },
      ca_build => { key => 'cab', builder => '_build_b', chained => 1 },
      wa_code  => { key => 'wac', default => sub { $_[0]->{strong_hold} }, weak_ref => 1 },
      wa_anon  => { key => 'waa', default => sub { {} }, weak_ref => 1 },
    },
  );

  sub _build_b {
    $BUILDER_CALLS++;
    return 'base_built';
  }
  sub _build_undef {
    $UNDEF_CALLS++;
    return undef;
  }
  sub _build_die {
    die "lazy build failed" if $DIE_NEXT;
    return 'recovered';
  }
  sub _build_weak {
    return $_[0]->{strong_hold};
  }
  sub _build_reent {
    my ($self) = @_;
    my @grow = (1 .. 500);
    return $self->g_static . ":" . scalar(@grow);
  }
}

{
  package LazyHashSub;
  our @ISA = ('LazyHash');
  sub _build_b { 'sub_built' }
}

{
  package LazyArr;
  our $CODE_CALLS    = 0;
  our $BUILDER_CALLS = 0;
  our $UNDEF_CALLS   = 0;
  our $DIE_NEXT      = 1;

  Class::XSAccessor::Array->import(
    positional_constructor => 'new',
    predicates => { has_2 => 2 },
    clearers   => { clear_1 => 1 },
    getters    => {
      g_static => { index => 0, default => 'arr_static' },
      g_code   => { index => 1, default => sub { $CODE_CALLS++; "acode_" . ($_[0]->[9] || 0) } },
      g_build  => { index => 2, builder => '_build_b' },
      g_undefb => { index => 3, builder => '_build_undef' },
      g_die    => { index => 4, builder => '_build_die' },
      g_weak   => { index => 5, builder => '_build_weak', weak_ref => 1 },
      g_reent  => { index => 6, builder => '_build_reent' },
    },
    accessors  => {
      a_code   => { index => 7, default => sub { $CODE_CALLS++; 'a_acc_def' } },
      ca_build => { index => 8, builder => '_build_b', chained => 1 },
    },
  );

  sub _build_b     { $BUILDER_CALLS++; 'arr_built' }
  sub _build_undef { $UNDEF_CALLS++; undef }
  sub _build_die   { die "arr lazy failed" if $DIE_NEXT; 'arr_recovered' }
  sub _build_weak  { $_[0]->[10] }
  sub _build_reent {
    my ($self) = @_;
    my @grow = (1 .. 500);
    return $self->g_static . ":" . scalar(@grow);
  }
}

{
  package LazyArrSub;
  our @ISA = ('LazyArr');
  sub _build_b { 'arr_sub_built' }
}

# 1. Capability discovery
ok(Class::XSAccessor->has_capability('lazy_default', 'lazy_builder'), 'Hash reports lazy capabilities');
ok(Class::XSAccessor::Array->has_capability('lazy_default', 'lazy_builder'), 'Array reports lazy capabilities');

# 2. Hash lazy defaults & builders
{
  local $LazyHash::CODE_CALLS    = 0;
  local $LazyHash::BUILDER_CALLS = 0;
  local $LazyHash::UNDEF_CALLS   = 0;
  local $LazyHash::DIE_NEXT      = 1;

  my $h1 = LazyHash->new(seed => 7);
  my $h2 = LazyHash->new(seed => 8);

  is($h1->g_static, 'static_val', 'hash static default');
  is($h2->g_static, 'static_val', 'hash static default on second obj');
  $h1->{s} = 'mutated';
  is($h2->g_static, 'static_val', 'hash static default is copied per object');
  is($h1->g_zero, 0, 'hash static default 0');
  is($h1->g_empty, '', 'hash static default empty string');
  is($h1->g_undef, undef, 'hash static default undef');
  ok(exists $h1->{ud}, 'hash static default undef stored key');

  # Coderef default: called once on miss, cached on warmed hits
  for my $i (1 .. 6) {
    is($h1->g_code, 'code_7', "hash coderef default hit/miss ($i)");
  }
  is($LazyHash::CODE_CALLS, 1, 'hash coderef default invoked exactly once');

  # Clearer re-triggers lazy build
  is($h1->clear_c, 'code_7', 'hash clearer returns lazy value');
  ok(!$h1->has_c, 'hash clearer removes key');
  is($h1->g_code, 'code_7', 'hash lazy coderef re-builds after clear');
  is($LazyHash::CODE_CALLS, 2, 'hash coderef default invoked again after clear');

  # Builder method + subclass override
  is($h1->g_build, 'base_built', 'hash builder on base class');
  is($h1->g_build, 'base_built', 'hash builder cached on second call');
  is($LazyHash::BUILDER_CALLS, 1, 'hash builder invoked once');

  my $sub = LazyHashSub->new();
  is($sub->g_build, 'sub_built', 'hash builder respects subclass override');

  # Builder returning undef: exists becomes true, not re-invoked
  is($h1->g_undefb, undef, 'hash undef builder returns undef');
  ok($h1->has_u, 'hash undef builder stores key (exists is true)');
  is($h1->g_undefb, undef, 'hash undef builder cached returns undef');
  is($LazyHash::UNDEF_CALLS, 1, 'hash undef builder not re-invoked');

  # Dying builder leaves key unset and recovers on retry
  my $ok = eval { $h1->g_die; 1 };
  ok(!$ok && $@ =~ /lazy build failed/, 'hash dying builder croaks');
  ok(!$h1->has_d, 'hash dying builder leaves slot unset');
  $LazyHash::DIE_NEXT = 0;
  is($h1->g_die, 'recovered', 'hash builder recovers on subsequent read');

  # Re-entrant stack-growing builder
  is($h1->g_reent, 'mutated:500', 'hash re-entrant stack-growing builder works');

  # Lazy accessors: write skips builder, chained works
  $h1->a_code('written');
  is($LazyHash::CODE_CALLS, 2, 'hash lazy accessor write skips default');
  is($h1->a_code, 'written', 'hash lazy accessor read returns written value');
  is($h2->a_code, 'acc_def', 'hash lazy accessor read on unset builds default');
  is($LazyHash::CODE_CALLS, 3, 'hash lazy accessor built default');
  is($h2->ca_build, 'base_built', 'hash lazy chained accessor read builds');
  is($h2->ca_build('cw'), $h2, 'hash lazy chained accessor write returns self');
  is($h2->ca_build, 'cw', 'hash lazy chained accessor read returns written value');

  # Composable weak_ref on lazy getter and lazy accessor
  local $LazyTracked::LIVE = 0;
  {
    my $wt = LazyTracked->new('hw');
    $h1->{strong_hold} = $wt;
    is($h1->g_weak, $wt, 'hash weak lazy getter returns built ref');
    ok(isweak($h1->{w}), 'hash weak lazy getter weakens stored ref');
    is($h1->wa_code, $wt, 'hash weak lazy accessor returns built ref');
    ok(isweak($h1->{wac}), 'hash weak lazy accessor weakens stored ref');
    delete $h1->{strong_hold};
  }
  is($LazyTracked::LIVE, 0, 'hash weak lazy referent destroyed when strong ref drops');
  is($h1->g_weak, undef, 'hash weak lazy slot becomes undef');
  is($h1->wa_code, undef, 'hash weak lazy accessor slot becomes undef');
  is($h1->wa_anon, undef, 'hash weak lazy anonymous ref returns undef immediately');
  is($h1->{waa}, undef, 'hash weak lazy anonymous ref slot is undef');
}

# 3. Array lazy defaults & builders
{
  local $LazyArr::CODE_CALLS    = 0;
  local $LazyArr::BUILDER_CALLS = 0;
  local $LazyArr::UNDEF_CALLS   = 0;
  local $LazyArr::DIE_NEXT      = 1;

  my $a1 = LazyArr->new();
  $a1->[9] = 5;

  is($a1->g_static, 'arr_static', 'array static default');
  for my $i (1 .. 5) {
    is($a1->g_code, 'acode_5', "array coderef default ($i)");
  }
  is($LazyArr::CODE_CALLS, 1, 'array coderef default invoked once');

  is($a1->clear_1, 'acode_5', 'array clearer returns lazy value');
  is($a1->g_code, 'acode_5', 'array lazy coderef re-builds after clear');
  is($LazyArr::CODE_CALLS, 2, 'array coderef default invoked again after clear');

  is($a1->g_build, 'arr_built', 'array builder on base class');
  is($a1->g_build, 'arr_built', 'array builder cached');
  is($LazyArr::BUILDER_CALLS, 1, 'array builder invoked once');

  my $asub = LazyArrSub->new();
  is($asub->g_build, 'arr_sub_built', 'array builder respects subclass override');

  is($a1->g_undefb, undef, 'array undef builder returns undef');
  ok(exists $a1->[3], 'array undef builder stores slot (exists is true)');
  is($a1->g_undefb, undef, 'array undef builder cached returns undef');
  is($LazyArr::UNDEF_CALLS, 1, 'array undef builder not re-invoked');

  my $ok = eval { $a1->g_die; 1 };
  ok(!$ok && $@ =~ /arr lazy failed/, 'array dying builder croaks');
  ok(!exists $a1->[4], 'array dying builder leaves slot unset');
  $LazyArr::DIE_NEXT = 0;
  is($a1->g_die, 'arr_recovered', 'array builder recovers on subsequent read');

  is($a1->g_reent, 'arr_static:500', 'array re-entrant stack-growing builder works');

  $a1->a_code('awritten');
  is($LazyArr::CODE_CALLS, 2, 'array lazy accessor write skips default');
  is($a1->a_code, 'awritten', 'array lazy accessor read returns written value');

  my $a2 = LazyArr->new();
  is($a2->a_code, 'a_acc_def', 'array lazy accessor read builds default');
  is($a2->ca_build, 'arr_built', 'array lazy chained accessor read builds');
  is($a2->ca_build('acw'), $a2, 'array lazy chained accessor write returns self');
  is($a2->ca_build, 'acw', 'array lazy chained accessor read returns written value');

  local $LazyTracked::LIVE = 0;
  {
    my $wt = LazyTracked->new('aw');
    $a1->[10] = $wt;
    is($a1->g_weak, $wt, 'array weak lazy getter returns built ref');
    ok(isweak($a1->[5]), 'array weak lazy getter weakens stored ref');
    $a1->[10] = undef;
  }
  is($LazyTracked::LIVE, 0, 'array weak lazy referent destroyed');
  is($a1->g_weak, undef, 'array weak lazy slot becomes undef');
}

# 4. Compile-time validation of lazy specs
{
  for my $case (
    [ 'both default and builder', sub { Class::XSAccessor->import(class => 'LErr', getters => { g => { key => 'k', default => 1, builder => 'b' } }) }, qr/both 'default' and 'builder'/ ],
    [ 'default on setter',        sub { Class::XSAccessor->import(class => 'LErr', setters => { s => { key => 'k', default => 1 } }) }, qr/not supported/ ],
    [ 'builder on predicate',     sub { Class::XSAccessor->import(class => 'LErr', predicates => { p => { key => 'k', builder => 'b' } }) }, qr/not supported/ ],
    [ 'arrayref default',         sub { Class::XSAccessor->import(class => 'LErr', getters => { g => { key => 'k', default => [] } }) }, qr/Invalid 'default'/ ],
    [ 'empty builder',            sub { Class::XSAccessor->import(class => 'LErr', getters => { g => { key => 'k', builder => '' } }) }, qr/Invalid 'builder'/ ],
    [ 'undef builder',            sub { Class::XSAccessor->import(class => 'LErr', getters => { g => { key => 'k', builder => undef } }) }, qr/Invalid 'builder'/ ],
    [ 'arrayref builder',         sub { Class::XSAccessor::Array->import(class => 'LErrA', getters => { g => { index => 0, builder => [] } }) }, qr/Invalid 'builder'/ ],
  ) {
    my ($label, $code, $re) = @$case;
    my $ok = eval { $code->(); 1 };
    ok(!$ok && $@ =~ $re, "compile-time validation: $label");
  }
}

# 5. ithreads test for lazy coderef default
SKIP: {
  skip 'ithreads not enabled', 2 unless $CAN_ITHREADS;
  my $t = threads->create({'context' => 'list'}, sub {
    my $h = LazyHash->new(seed => 99);
    my $a = LazyArr->new();
    $a->[9] = 77;
    return ($h->g_code, $a->g_code);
  });
  my ($hv, $av) = $t->join();
  is($hv, 'code_99', 'ithreads: hash lazy coderef default works in thread');
  is($av, 'acode_77', 'ithreads: array lazy coderef default works in thread');
}

# 6. Tied containers, single EXISTS evaluation, and reentrant/self-mutating builders
{
  package LazyTieHash;
  sub TIEHASH { bless { d => {}, fetches => 0, exists_calls => 0, undef_sub => $_[1] }, $_[0] }
  sub FETCH   { $_[0]{fetches}++; $_[0]{d}{$_[1]} }
  sub STORE   { $_[0]{d}{$_[1]} = $_[2] }
  sub EXISTS  {
    $_[0]{exists_calls}++;
    if ($_[0]{undef_sub}) {
      my $name = delete $_[0]{undef_sub};
      no strict 'refs';
      undef &{$name};
    }
    exists $_[0]{d}{$_[1]};
  }

  package LazyTieArr;
  sub TIEARRAY { bless { d => [], fetches => 0, exists_calls => 0, undef_sub => $_[1] }, $_[0] }
  sub FETCH    { $_[0]{fetches}++; $_[0]{d}[$_[1]] }
  sub STORE    { $_[0]{d}[$_[1]] = $_[2] }
  sub EXISTS   {
    $_[0]{exists_calls}++;
    if ($_[0]{undef_sub}) {
      my $name = delete $_[0]{undef_sub};
      no strict 'refs';
      undef &{$name};
    }
    exists $_[0]{d}[$_[1]];
  }

  package LazyTieObjH;
  Class::XSAccessor->import(
    getters => {
      g_stat => { key => 's', default => 'STAT_H' },
      g_bld  => { key => 'b', builder => '_build_b' },
    },
    accessors => {
      a_stat => { key => 'a', default => 'ASTAT_H' },
    },
  );
  sub _build_b { 'BUILT_H' }

  package LazyTieObjA;
  Class::XSAccessor::Array->import(
    getters => {
      g_stat => { index => 0, default => 'STAT_A' },
      g_bld  => { index => 1, builder => '_build_b' },
    },
    accessors => {
      a_stat => { index => 2, default => 'ASTAT_A' },
    },
  );
  sub _build_b { 'BUILT_A' }
}

{
  my %th;
  my $tie_h = tie %th, 'LazyTieHash';
  my $oh = bless \%th, 'LazyTieObjH';
  is($oh->g_stat, 'STAT_H', 'tied hash lazy static default');
  is($oh->g_bld, 'BUILT_H', 'tied hash lazy builder');
  is($oh->g_bld, 'BUILT_H', 'tied hash lazy builder cached');

  my %th_void;
  my $tie_hv = tie %th_void, 'LazyTieHash';
  my $ohv = bless \%th_void, 'LazyTieObjH';
  $ohv->g_bld;
  is($tie_hv->{fetches}, 0, 'tied hash void lazy build triggers zero FETCH calls');

  my @ta;
  my $tie_a = tie @ta, 'LazyTieArr';
  my $oa = bless \@ta, 'LazyTieObjA';
  is($oa->g_stat, 'STAT_A', 'tied array lazy static default');
  is($oa->g_bld, 'BUILT_A', 'tied array lazy builder');
  is($oa->g_bld, 'BUILT_A', 'tied array lazy builder cached');

  my @ta_void;
  my $tie_av = tie @ta_void, 'LazyTieArr';
  my $oav = bless \@ta_void, 'LazyTieObjA';
  $oav->g_bld;
  is($tie_av->{fetches}, 0, 'tied array void lazy build triggers zero FETCH calls');

  # Warmed-up entersub ops must call TIE*::EXISTS once on miss
  my $warm_h = bless { s => 1, a => 1 }, 'LazyTieObjH';
  $warm_h->g_stat; $warm_h->a_stat;
  my $warm_a = bless [ 1, 1, 1 ], 'LazyTieObjA';
  $warm_a->g_stat; $warm_a->a_stat;

  my %th_ex;
  my $tie_hex = tie %th_ex, 'LazyTieHash';
  my $ohex = bless \%th_ex, 'LazyTieObjH';
  is($ohex->g_stat, 'STAT_H', 'warmed tied hash lazy getter returns default');
  is($tie_hex->{exists_calls}, 1, 'warmed tied hash lazy getter calls EXISTS once on miss');
  is($ohex->a_stat, 'ASTAT_H', 'warmed tied hash lazy accessor returns default');
  is($tie_hex->{exists_calls}, 2, 'warmed tied hash lazy accessor calls EXISTS once on miss');

  my @ta_ex;
  my $tie_aex = tie @ta_ex, 'LazyTieArr';
  my $oaex = bless \@ta_ex, 'LazyTieObjA';
  is($oaex->g_stat, 'STAT_A', 'warmed tied array lazy getter returns default');
  is($tie_aex->{exists_calls}, 1, 'warmed tied array lazy getter calls EXISTS once on miss');
  is($oaex->a_stat, 'ASTAT_A', 'warmed tied array lazy accessor returns default');
  is($tie_aex->{exists_calls}, 2, 'warmed tied array lazy accessor calls EXISTS once on miss');

  # Reentrant undef during EXISTS
  Class::XSAccessor->import(
    replace => 1,
    getters => { 'LazyTieObjH::g_re' => { key => 'k', default => 'RE_H' } },
  );
  my $warm_re = bless { k => 1 }, 'LazyTieObjH';
  $warm_re->g_re;
  my %th_re;
  tie %th_re, 'LazyTieHash', 'LazyTieObjH::g_re';
  my $oh_re = bless \%th_re, 'LazyTieObjH';
  is($oh_re->g_re, 'RE_H', 'tied hash lazy getter survives undef &sub in EXISTS');
}

# 7. Builder mutating $_[0], dropping $self, or undefining its own sub
{
  package LazyMutateSelfH;
  Class::XSAccessor->import(
    constructor => 'new',
    getters     => {
      g_mut  => { key => 'm', builder => '_b_mut' },
      g_drop => { key => 'd', builder => '_b_drop' },
      g_uc   => { key => 'uc', default => sub { undef &LazyMutateSelfH::g_uc; 'UC_H' } },
      g_ub   => { key => 'ub', builder => '_b_undef' },
    },
  );
  our $HOLDER;
  sub _b_mut   { $_[0] = 'corrupted'; return 42 }
  sub _b_drop  { undef $HOLDER; return 'survivor_h' }
  sub _b_undef { undef &LazyMutateSelfH::g_ub; return 'UB_H' }

  package LazyMutateSelfA;
  Class::XSAccessor::Array->import(
    positional_constructor => 'new',
    getters                => {
      g_mut  => { index => 0, builder => '_b_mut' },
      g_drop => { index => 1, builder => '_b_drop' },
      g_uc   => { index => 2, default => sub { undef &LazyMutateSelfA::g_uc; 'UC_A' } },
      g_ub   => { index => 3, builder => '_b_undef' },
    },
  );
  our $HOLDER;
  sub _b_mut   { $_[0] = 'corrupted'; return 43 }
  sub _b_drop  { undef $HOLDER; return 'survivor_a' }
  sub _b_undef { undef &LazyMutateSelfA::g_ub; return 'UB_A' }
}

{
  my $hm = LazyMutateSelfH->new();
  my $hm_ref = $hm;
  is($hm->g_mut, 42, 'hash builder mutating $_[0] returns 42 without SIGSEGV');
  is($hm_ref->{m}, 42, 'hash builder mutating $_[0] still stored in hash');

  $LazyMutateSelfH::HOLDER = LazyMutateSelfH->new();
  is($LazyMutateSelfH::HOLDER->g_drop, 'survivor_h', 'hash builder dropping $self survives cleanly');
  my $hu = LazyMutateSelfH->new();
  is($hu->g_uc, 'UC_H', 'hash lazy CODE default survives undef &self');
  is($hu->g_ub, 'UB_H', 'hash lazy builder survives undef &self');

  my $am = LazyMutateSelfA->new();
  my $am_ref = $am;
  is($am->g_mut, 43, 'array builder mutating $_[0] returns 43 without SIGSEGV');
  is($am_ref->[0], 43, 'array builder mutating $_[0] still stored in array');

  $LazyMutateSelfA::HOLDER = LazyMutateSelfA->new();
  is($LazyMutateSelfA::HOLDER->g_drop, 'survivor_a', 'array builder dropping $self survives cleanly');
  my $au = LazyMutateSelfA->new();
  is($au->g_uc, 'UC_A', 'array lazy CODE default survives undef &self');
  is($au->g_ub, 'UB_A', 'array lazy builder survives undef &self');
}

# 8. UTF-8 builder names, embedded NULs, closure lifetime, tied/direct newxs_lazy_* validation
{
  package LazyUtf8BuilderH;
  Class::XSAccessor->import(
    constructor => 'new',
    getters     => { g_pi => { key => 'pi', builder => "_build_\x{3c0}" } },
  );
  {
    no strict 'refs';
    *{"LazyUtf8BuilderH::_build_\x{3c0}"} = sub { 'pi_hash' };
  }

  package LazyUtf8BuilderA;
  Class::XSAccessor::Array->import(
    positional_constructor => 'new',
    getters                => { g_pi => { index => 0, builder => "_build_\x{3c0}" } },
  );
  {
    no strict 'refs';
    *{"LazyUtf8BuilderA::_build_\x{3c0}"} = sub { 'pi_arr' };
  }

  package LazySpecTie;
  sub TIESCALAR { bless { val => $_[1], die => $_[2] }, $_[0] }
  sub FETCH     { die "spec_boom\n" if $_[0]{die}; $_[0]{val} }

  package LazyDirectMagic;
  sub existing { 'ORIG' }
}

{
  my $uh = LazyUtf8BuilderH->new();
  is($uh->g_pi, 'pi_hash', 'hash UTF-8 builder method name works');
  is($uh->g_pi, 'pi_hash', 'hash UTF-8 builder cached');

  my $ua = LazyUtf8BuilderA->new();
  is($ua->g_pi, 'pi_arr', 'array UTF-8 builder method name works');
  is($ua->g_pi, 'pi_arr', 'array UTF-8 builder cached');

  my $ok_nul = eval {
    Class::XSAccessor->import(class => 'LazyNulB', getters => { g => { key => 'k', builder => "a\0b" } });
    1;
  };
  ok(!$ok_nul && $@ =~ /embedded NUL/, 'import rejects embedded NUL in builder name');

  local $LazyTracked::LIVE = 0;
  my $t1 = LazyTracked->new('u1');
  my $sub1 = do { my $c1 = $t1; sub { my $x = $c1; 'v1' } };
  Class::XSAccessor->import(
    class   => 'LazyUndefReinstall',
    getters => { g => { key => 'k', default => $sub1 } },
  );
  undef $sub1;
  undef $t1;
  is($LazyTracked::LIVE, 1, 'closure 1 alive while installed');

  undef &LazyUndefReinstall::g;
  my $t2 = LazyTracked->new('u2');
  my $sub2 = do { my $c2 = $t2; sub { my $x = $c2; 'v2' } };
  Class::XSAccessor->import(
    class   => 'LazyUndefReinstall',
    replace => 1,
    getters => { g => { key => 'k', default => $sub2 } },
  );
  undef $sub2;
  undef $t2;
  is($LazyTracked::LIVE, 1, 'undef &sub + reinstall frees previous lazy closure');

  Class::XSAccessor->import(
    class   => 'LazyUndefReinstall',
    replace => 1,
    getters => { g => 'k' },
  );
  is($LazyTracked::LIVE, 0, 'reinstalling non-lazy sub frees prior lazy closure');

  for my $bad (
    [ 'mode 0',        sub { Class::XSAccessor::newxs_lazy_getter('LazyDirectBad::g0', 'k', 0, 'x') } ],
    [ 'mode 99',       sub { Class::XSAccessor::newxs_lazy_getter('LazyDirectBad::g99', 'k', 99, 'x') } ],
    [ 'code non-CV',   sub { Class::XSAccessor::newxs_lazy_getter('LazyDirectBad::gc', 'k', 2, 'not_code') } ],
    [ 'builder empty', sub { Class::XSAccessor::newxs_lazy_getter('LazyDirectBad::gb', 'k', 3, '') } ],
    [ 'builder NUL',   sub { Class::XSAccessor::newxs_lazy_getter('LazyDirectBad::gn', 'k', 3, "a\0b") } ],
  ) {
    my ($label, $code) = @$bad;
    my $ok = eval { $code->(); 1 };
    ok(!$ok, "direct newxs_lazy_getter rejects $label");
  }
  ok(!LazyDirectBad->can('g0'), 'rejected direct newxs_lazy_getter did not install broken sub');

  tie my $stat_spec, 'LazySpecTie', 'MAGIC_DEF', 0;
  Class::XSAccessor::newxs_lazy_getter('LazyDirectMagic::lg_magic', 'k', 1, $stat_spec, 0);
  tie my $die_spec, 'LazySpecTie', 'IGNORED', 1;
  eval { Class::XSAccessor::newxs_lazy_getter('LazyDirectMagic::existing', 'k', 1, $die_spec, 0) };
  like($@, qr/spec_boom/, 'dying tied spec FETCH croaks');
  is(LazyDirectMagic->existing, 'ORIG', 'failed newxs_lazy_getter leaves existing sub intact');
  is((bless {}, 'LazyDirectMagic')->lg_magic, 'MAGIC_DEF', 'tied static spec works via SvGETMAGIC');
}

# 9. ithreads with lexical closure in lazy default
SKIP: {
  skip 'ithreads not enabled', 2 unless $CAN_ITHREADS;
  my $prefix = 'lex_';
  Class::XSAccessor->import(
    class       => 'LazyThreadLex',
    constructor => 'new',
    getters     => { g => { key => 'v', default => sub { $prefix . $_[0]->{id} } } },
  );
  Class::XSAccessor::Array->import(
    class                  => 'LazyThreadLexArr',
    positional_constructor => 'new',
    getters                => { g => { index => 2, default => sub { $prefix . $_[0]->[1] } } },
  );
  my $t = threads->create({'context' => 'list'}, sub {
    my $h = LazyThreadLex->new(id => 7);
    my $a = LazyThreadLexArr->new(undef, 8);
    return ($h->g, $a->g);
  });
  my ($hv, $av) = $t->join();
  is($hv, 'lex_7', 'ithreads: hash lazy lexical closure works');
  is($av, 'lex_8', 'ithreads: array lazy lexical closure works');
}

# 10. Warmed-up entersub write fast paths, stack reallocation, and reentrancy
{
  my $builder_calls = 0;
  sub _lazy_write_hi { 'hi' }

  {
    package LazyWriteDestroy;
    sub new { bless { cb => $_[1] }, $_[0] }
    sub DESTROY { $_[0]{cb}->() if $_[0]{cb} }

    package LazyWriteTieH;
    sub TIEHASH { bless { d => {}, die => $_[1] }, $_[0] }
    sub FETCH   { $_[0]{d}{$_[1]} }
    sub STORE   { die "lwtie_h\n" if $_[0]{die}; $_[0]{d}{$_[1]} = $_[2] }
    sub EXISTS  { exists $_[0]{d}{$_[1]} }

    package LazyWriteTieA;
    sub TIEARRAY { bless { d => [], die => $_[1] }, $_[0] }
    sub FETCH    { $_[0]{d}[$_[1]] }
    sub STORE    { die "lwtie_a\n" if $_[0]{die}; $_[0]{d}[$_[1]] = $_[2] }
    sub EXISTS   { exists $_[0]{d}[$_[1]] }

    package LazyWriteH;
    Class::XSAccessor->import(
      constructor => 'new',
      accessors   => {
        acc   => { key => 'a',   builder => '_bld' },
        cacc  => { key => 'ca',  builder => '_bld', chained => 1 },
        wacc  => { key => 'wa',  builder => '_bld', weak_ref => 1 },
        wcacc => { key => 'wca', builder => '_bld', weak_ref => 1, chained => 1 },
        side  => 'side',
      },
    );
    sub _bld { $builder_calls++; 'BUILT' }

    package LazyWriteA;
    Class::XSAccessor::Array->import(
      positional_constructor => 'new',
      accessors   => {
        acc   => { index => 0, builder => '_bld' },
        cacc  => { index => 1, builder => '_bld', chained => 1 },
        wacc  => { index => 2, builder => '_bld', weak_ref => 1 },
        wcacc => { index => 3, builder => '_bld', weak_ref => 1, chained => 1 },
        side  => 4,
      },
    );
    sub _bld { $builder_calls++; 'BUILT' }
  }

  my $h = LazyWriteH->new();
  my $a = LazyWriteA->new();
  my $ref = { ok => 1 };

  # Warm up all 4 variants on Hash and Array
  for my $i (1 .. 3) {
    is($h->acc(_lazy_write_hi() . $i), "hi$i", "warmed hash lazy_accessor PADTMP write ($i)") if $i == 3;
    $h->cacc("c$i");
    $h->wacc($ref);
    $h->wcacc($ref);

    is($a->acc(_lazy_write_hi() . $i), "hi$i", "warmed array lazy_accessor PADTMP write ($i)") if $i == 3;
    $a->cacc("c$i");
    $a->wacc($ref);
    $a->wcacc($ref);
  }
  is($builder_calls, 0, 'warmed lazy writes never invoke builder');
  is($h->cacc('c_end'), $h, 'warmed hash lazy_chained_accessor write returns $self');
  is($h->wcacc($ref), $h, 'warmed hash lazy_weak_chained_accessor write returns $self');
  is($a->cacc('c_end'), $a, 'warmed array lazy_chained_accessor write returns $self');
  is($a->wcacc($ref), $a, 'warmed array lazy_weak_chained_accessor write returns $self');

  # Void context writes
  $h->acc('void_h');
  $a->acc('void_a');
  is($h->acc, 'void_h', 'void hash lazy write stored');
  is($a->acc, 'void_a', 'void array lazy write stored');

  # Weak clearing
  ok(isweak($h->{wa}) && isweak($h->{wca}), 'warmed hash lazy_weak_* weakened slots');
  ok(isweak($a->[2]) && isweak($a->[3]), 'warmed array lazy_weak_* weakened slots');

  # Stack reallocation + reentrant XS call during DESTROY on warmed-up lazy write
  for my $pass (1 .. 2) {
    $h->{a} = LazyWriteDestroy->new(sub {
      my @big = (1 .. 10000);
      $h->side(scalar @big);
    });
    is($h->acc("after_realloc_$pass"), "after_realloc_$pass", "hash lazy_accessor write survives stack realloc ($pass)") if $pass == 2;
    $h->{ca} = LazyWriteDestroy->new(sub {
      my @big = (1 .. 10000);
      $h->side(scalar @big);
    });
    is($h->cacc("c_realloc_$pass"), $h, "hash lazy_chained_accessor write survives stack realloc ($pass)") if $pass == 2;

    $a->[0] = LazyWriteDestroy->new(sub {
      my @big = (1 .. 10000);
      $a->side(scalar @big);
    });
    is($a->acc("after_realloc_$pass"), "after_realloc_$pass", "array lazy_accessor write survives stack realloc ($pass)") if $pass == 2;
    $a->[2] = LazyWriteDestroy->new(sub {
      my @big = (1 .. 10000);
      $a->side(scalar @big);
    });
    is($a->wacc($ref), $ref, "array lazy_weak_accessor write survives stack realloc ($pass)") if $pass == 2;
  }
  is($h->side, 10000, 'reentrant hash XS call during DESTROY succeeded');
  is($a->side, 10000, 'reentrant array XS call during DESTROY succeeded');

  # Reentrant undef &sub during DESTROY on warmed-up lazy write
  Class::XSAccessor->import(
    class     => 'LazyWriteRedefH',
    accessors => { r_acc => { key => 'r', default => 'd' } },
  );
  my $hr = bless {}, 'LazyWriteRedefH';
  $hr->r_acc('warm1');
  $hr->r_acc('warm2');
  $hr->{r} = LazyWriteDestroy->new(sub { undef &LazyWriteRedefH::r_acc });
  is($hr->r_acc('survived'), 'survived', 'warmed hash lazy_accessor write survives undef &self in DESTROY');

  Class::XSAccessor::Array->import(
    class     => 'LazyWriteRedefA',
    accessors => { r_acc => { index => 0, default => 'd' } },
  );
  my $ar = bless [], 'LazyWriteRedefA';
  $ar->r_acc('warm1');
  $ar->r_acc('warm2');
  $ar->[0] = LazyWriteDestroy->new(sub { undef &LazyWriteRedefA::r_acc });
  is($ar->r_acc('survived'), 'survived', 'warmed array lazy_accessor write survives undef &self in DESTROY');

  # Self-destruction during DESTROY on warmed-up lazy_weak_accessor write
  my $h_self = LazyWriteH->new();
  $h_self->wacc($ref);
  $h_self->wacc($ref);
  $h_self->{wa} = LazyWriteDestroy->new(sub { undef $h_self });
  is($h_self->wacc($ref), $ref, 'warmed hash lazy_weak_accessor write survives $self destruction');

  my $a_self = LazyWriteA->new();
  $a_self->wacc($ref);
  $a_self->wacc($ref);
  $a_self->[2] = LazyWriteDestroy->new(sub { undef $a_self });
  is($a_self->wacc($ref), $ref, 'warmed array lazy_weak_accessor write survives $self destruction');

  # Tied container STORE (normal and dying) and bad arity / bad invocant
  my (%th_ok, %th_die, @ta_ok, @ta_die);
  tie %th_ok,  'LazyWriteTieH', 0;
  tie %th_die, 'LazyWriteTieH', 1;
  tie @ta_ok,  'LazyWriteTieA', 0;
  tie @ta_die, 'LazyWriteTieA', 1;
  my $oh_tie = bless \%th_ok,  'LazyWriteH';
  my $oh_die = bless \%th_die, 'LazyWriteH';
  my $oa_tie = bless \@ta_ok,  'LazyWriteA';
  my $oa_die = bless \@ta_die, 'LazyWriteA';

  is($oh_tie->acc('t_h'), 't_h', 'warmed hash lazy_accessor tied STORE works');
  eval { $oh_die->acc('x') };
  like($@, qr/lwtie_h/, 'warmed hash lazy_accessor dying tied STORE croaks');

  is($oa_tie->acc('t_a'), 't_a', 'warmed array lazy_accessor tied STORE works');
  eval { $oa_die->acc('x') };
  like($@, qr/lwtie_a/, 'warmed array lazy_accessor dying tied STORE croaks');

  eval { LazyWriteH::acc() };
  like($@, qr/Usage:/, 'warmed hash lazy_accessor rejects 0 args');
  is($h->acc('x_extra', 'ignored'), 'x_extra', 'warmed hash lazy_accessor extra args fall back to XSUB');
  eval { LazyWriteH::acc('not_a_ref', 'x') };
  like($@, qr/invalid instance method invocant/, 'warmed hash lazy_accessor rejects non-ref invocant');
}
