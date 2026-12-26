use strict;
use warnings;

use Test::More tests => 256;
use File::Temp qw(tempfile);
use Class::XSAccessor ();
use Class::XSAccessor::Array ();

sub _hi { 'hi' }

# 1. Plural constructors => [...] for Hash and Array
{
  package CompHashCtors;
  Class::XSAccessor->import(
    constructors => [ 'new_a', 'new_b' ],
    getters      => { get_x => 'x' },
  );

  package CompArrayCtors;
  Class::XSAccessor::Array->import(
    constructors => [ 'new_a', 'new_b' ],
    accessors    => { acc_0 => 0 },
  );
}

# 2. Scalar shorthand in Class::XSAccessor
{
  package CompHashScalar;
  Class::XSAccessor->import(
    constructor      => 'new',
    getters          => 'g_foo',
    setters          => 's_bar',
    accessors        => 'a_baz',
    predicates       => 'a_baz_pred',
    lvalue_accessors => 'lv_qux',
  );
}

# 3. Full method suite for Hash and Array (for arity, invocants, chaining, lvalue)
{
  package CompHashAll;
  Class::XSAccessor->import(
    constructor        => 'new',
    getters            => { get_a => 'a' },
    setters            => { set_a => 'a' },
    accessors          => { acc_a => 'a' },
    defined_predicates => { def_a => 'a' },
    exists_predicates  => { ex_a  => 'a' },
    lvalue_accessors   => { lv_a  => 'a' },
    true               => ['is_true'],
    false              => ['is_false'],
  );
  Class::XSAccessor->import(
    chained   => 1,
    setters   => { cset_a => 'a' },
    accessors => { cacc_b => 'b' },
  );

  package CompArrayAll;
  Class::XSAccessor::Array->import(
    positional_constructor => 'new',
    getters                => { get_0 => 0 },
    setters                => { set_0 => 0 },
    accessors              => { acc_0 => 0 },
    predicates             => { has_0 => 0 },
    lvalue_accessors       => { lv_0  => 0, lv_5 => 5 },
    true                   => ['is_true'],
    false                  => ['is_false'],
  );
  Class::XSAccessor::Array->import(
    chained   => 1,
    setters   => { cset_0 => 0 },
    accessors => { cacc_1 => 1 },
  );
}

{
  package CompCompat;
  Class::XSAccessor::_newxs_compat_setter('CompCompat::set_x', 'x');
  Class::XSAccessor::_newxs_compat_accessor('CompCompat::acc_x', 'x');
}

# --- Section 1: Plural constructors => [...] ---
{
  my $ha = CompHashCtors->new_a(x => 1);
  my $hb = CompHashCtors->new_b(x => 2);
  isa_ok($ha, 'CompHashCtors');
  isa_ok($hb, 'CompHashCtors');
  is($ha->get_x, 1, 'hash constructors[0]');
  is($hb->get_x, 2, 'hash constructors[1]');

  my $aa = CompArrayCtors->new_a('ignored');
  my $ab = CompArrayCtors->new_b('ignored');
  isa_ok($aa, 'CompArrayCtors');
  isa_ok($ab, 'CompArrayCtors');
  is_deeply([ @$aa ], [], 'array constructors[0] discards args');
  is_deeply([ @$ab ], [], 'array constructors[1] discards args');
}

# --- Section 2: Scalar shorthand in Class::XSAccessor ---
{
  my $hs = CompHashScalar->new(g_foo => 'gf');
  is($hs->g_foo, 'gf', 'scalar shorthand getter');
  is($hs->s_bar('sb'), 'sb', 'scalar shorthand setter');
  is($hs->{s_bar}, 'sb', 'scalar shorthand setter key');
  ok(!$hs->a_baz_pred, 'scalar shorthand predicate false before set');
  is($hs->a_baz('ab'), 'ab', 'scalar shorthand accessor write');
  is($hs->a_baz, 'ab', 'scalar shorthand accessor read');
  $hs->lv_qux = 'lv';
  is($hs->{lv_qux}, 'lv', 'scalar shorthand lvalue_accessor');
}

# --- Section 3: Import-time error paths, replace => 0/1, qualified names, class => ---
{
  my $ok = eval {
    Class::XSAccessor->import(class => 'CompImpErr', getters => { g => undef });
    1;
  };
  ok(!$ok && $@ =~ /Cannot use undef as a hash key/, 'hash rejects undef key');

  $ok = eval {
    Class::XSAccessor::Array->import(class => 'CompImpErrArr', getters => { g => undef });
    1;
  };
  ok(!$ok && $@ =~ /Cannot use undef as a array index/, 'array rejects undef index');

  # replace => 0 refusal and replace => 1 acceptance for constructor/true/false/predicates/lvalue
  {
    package CompRepHash;
    sub c { 'orig' }
    sub t { 'orig' }
    sub f { 'orig' }
    sub p { 'orig' }
    sub l { 'orig' }

    package CompRepArr;
    sub c { 'orig' }
    sub t { 'orig' }
    sub f { 'orig' }
    sub p { 'orig' }
    sub l { 'orig' }
  }

  for my $spec (
    [ 'hash constructor',  'Class::XSAccessor',        'CompRepHash', constructor      => 'c' ],
    [ 'hash true',         'Class::XSAccessor',        'CompRepHash', true             => ['t'] ],
    [ 'hash false',        'Class::XSAccessor',        'CompRepHash', false            => ['f'] ],
    [ 'hash predicate',    'Class::XSAccessor',        'CompRepHash', predicates       => { p => 'p' } ],
    [ 'hash lvalue',       'Class::XSAccessor',        'CompRepHash', lvalue_accessors => { l => 'l' } ],
    [ 'array constructor', 'Class::XSAccessor::Array', 'CompRepArr',  constructor      => 'c' ],
    [ 'array true',        'Class::XSAccessor::Array', 'CompRepArr',  true             => ['t'] ],
    [ 'array false',       'Class::XSAccessor::Array', 'CompRepArr',  false            => ['f'] ],
    [ 'array predicate',   'Class::XSAccessor::Array', 'CompRepArr',  predicates       => { p => 0 } ],
    [ 'array lvalue',      'Class::XSAccessor::Array', 'CompRepArr',  lvalue_accessors => { l => 0 } ],
  ) {
    my ($label, $mod, $pkg, $opt, $val) = @$spec;
    my $no_rep = eval { $mod->import(class => $pkg, $opt => $val); 1 };
    ok(!$no_rep && $@ =~ /Cannot replace existing subroutine/, "$label: replace => 0 refuses");
    my $yes_rep = eval { $mod->import(class => $pkg, replace => 1, $opt => $val); 1 };
    ok($yes_rep, "$label: replace => 1 succeeds");
  }

  # Fully-qualified method names and class => ... with constructors
  Class::XSAccessor->import(
    class       => 'CompQualHash',
    constructor => 'new',
    getters     => { 'CompQualHashOther::get_q' => 'q' },
  );
  my $qh = CompQualHash->new(q => 'qual_h');
  is(CompQualHashOther::get_q($qh), 'qual_h', 'hash qualified subname + class constructor');

  Class::XSAccessor::Array->import(
    class       => 'CompQualArr',
    constructor => 'new',
    setters     => { 'CompQualArrOther::set_q' => 0 },
    getters     => { get_q => 0 },
  );
  my $qa = CompQualArr->new();
  CompQualArrOther::set_q($qa, 'qual_a');
  is($qa->get_q, 'qual_a', 'array qualified subname + class constructor');
}

# --- Section 4: Arity, bad invocants, and non-lvalue checks (cold and warmed) ---
{
  my $h = CompHashAll->new(a => 'init', b => 'b0');
  my $a = CompArrayAll->new('init', 'b0');

  # Warm up all methods first, then also test cold & warm bad calls via loop
  for my $pass (1, 2) {
    # Arity: setters/chained_setters with 0 value args or 3+ args
    for my $call (
      [ 'hash setter 0 vals',          sub { $h->set_a() } ],
      [ 'hash setter 2 vals',          sub { $h->set_a(1, 2) } ],
      [ 'hash chained_setter 0 vals',  sub { $h->cset_a() } ],
      [ 'hash chained_setter 2 vals',  sub { $h->cset_a(1, 2) } ],
      [ 'array setter 0 vals',         sub { $a->set_0() } ],
      [ 'array setter 2 vals',         sub { $a->set_0(1, 2) } ],
      [ 'array chained_setter 0 vals', sub { $a->cset_0() } ],
      [ 'array chained_setter 2 vals', sub { $a->cset_0(1, 2) } ],
    ) {
      my ($label, $code) = @$call;
      my $ok = eval { $code->(); 1 };
      ok(!$ok && $@ =~ /Usage:/, "$label croaks with Usage (pass $pass)");
    }

    # Arity: 1-arg methods with 0 args or extra args
    for my $call (
      [ 'hash getter 0 args',      sub { CompHashAll::get_a() } ],
      [ 'hash getter extra arg',   sub { $h->get_a('x') } ],
      [ 'hash lvalue 0 args',      sub { CompHashAll::lv_a() } ],
      [ 'hash lvalue extra arg',   sub { $h->lv_a('x') } ],
      [ 'hash def_pred 0 args',    sub { CompHashAll::def_a() } ],
      [ 'hash def_pred extra arg', sub { $h->def_a('x') } ],
      [ 'hash ex_pred 0 args',     sub { CompHashAll::ex_a() } ],
      [ 'hash ex_pred extra arg',  sub { $h->ex_a('x') } ],
      [ 'hash true 0 args',        sub { CompHashAll::is_true() } ],
      [ 'hash true extra arg',     sub { $h->is_true('x') } ],
      [ 'hash false 0 args',       sub { CompHashAll::is_false() } ],
      [ 'hash false extra arg',    sub { $h->is_false('x') } ],
      [ 'array getter 0 args',     sub { CompArrayAll::get_0() } ],
      [ 'array getter extra arg',  sub { $a->get_0('x') } ],
      [ 'array lvalue 0 args',     sub { CompArrayAll::lv_0() } ],
      [ 'array lvalue extra arg',  sub { $a->lv_0('x') } ],
      [ 'array pred 0 args',       sub { CompArrayAll::has_0() } ],
      [ 'array pred extra arg',    sub { $a->has_0('x') } ],
      [ 'array true 0 args',       sub { CompArrayAll::is_true() } ],
      [ 'array true extra arg',    sub { $a->is_true('x') } ],
      [ 'array false 0 args',      sub { CompArrayAll::is_false() } ],
      [ 'array false extra arg',   sub { $a->is_false('x') } ],
    ) {
      my ($label, $code) = @$call;
      my $ok = eval { $code->(); 1 };
      ok(!$ok && $@ =~ /Usage:/, "$label croaks with Usage (pass $pass)");
    }

    # Bad invocants across method types
    for my $bad_h (undef, [], \'x', 'CompHashAll') {
      my $desc = defined($bad_h) ? (ref($bad_h) || $bad_h) : 'undef';
      for my $m (
        [ 'setter',          sub { CompHashAll::set_a($bad_h, 1) } ],
        [ 'chained_setter',  sub { CompHashAll::cset_a($bad_h, 1) } ],
        [ 'chained_acc',     sub { CompHashAll::cacc_b($bad_h) } ],
        [ 'def_predicate',   sub { CompHashAll::def_a($bad_h) } ],
        [ 'ex_predicate',    sub { CompHashAll::ex_a($bad_h) } ],
        [ 'lvalue_accessor', sub { CompHashAll::lv_a($bad_h) } ],
      ) {
        my ($mname, $code) = @$m;
        my $ok = eval { $code->(); 1 };
        ok(!$ok && $@ =~ /no hash ref supplied/, "hash $mname rejects $desc (pass $pass)");
      }
    }

    for my $bad_a (undef, {}, \'x', 'CompArrayAll') {
      my $desc = defined($bad_a) ? (ref($bad_a) || $bad_a) : 'undef';
      for my $m (
        [ 'setter',          sub { CompArrayAll::set_0($bad_a, 1) } ],
        [ 'chained_setter',  sub { CompArrayAll::cset_0($bad_a, 1) } ],
        [ 'chained_acc',     sub { CompArrayAll::cacc_1($bad_a) } ],
        [ 'predicate',       sub { CompArrayAll::has_0($bad_a) } ],
        [ 'lvalue_accessor', sub { CompArrayAll::lv_0($bad_a) } ],
      ) {
        my ($mname, $code) = @$m;
        my $ok = eval { $code->(); 1 };
        ok(!$ok && $@ =~ /no array ref supplied/, "array $mname rejects $desc (pass $pass)");
      }
    }

    # Non-lvalue assignment rejection across all non-lvalue method types
    for my $expr (
      '$h->get_a = 42',
      '$h->set_a(1) = 42',
      '$h->cset_a(1) = 42',
      '$h->cacc_b = 42',
      '$h->def_a = 42',
      '$h->ex_a = 42',
      '$h->is_true = 42',
      '$h->is_false = 42',
      '$a->get_0 = 42',
      '$a->set_0(1) = 42',
      '$a->cset_0(1) = 42',
      '$a->cacc_1 = 42',
      '$a->has_0 = 42',
      '$a->is_true = 42',
      '$a->is_false = 42',
    ) {
      my $ok = eval "$expr; 1";
      ok(!$ok && $@ =~ /Can't modify non-lvalue subroutine call/,
         "non-lvalue rejected: $expr (pass $pass)");
    }
  }
}

# --- Section 5: Array lvalue_accessor edge cases ---
{
  my $arr = CompArrayAll->new();
  $arr->lv_5 = 'sparse';
  is(scalar(@$arr), 6, 'array lvalue sparse assignment extends array');
  is($arr->[5], 'sparse', 'array lvalue sparse slot value');
  ok(!defined($arr->[2]), 'array lvalue sparse intermediate slot undef');

  my $inner = CompArrayAll->new();
  $arr->lv_0 = $inner;
  $arr->lv_0->lv_0 = 12;
  is($inner->get_0, 12, 'array chained lvalue assignment');

  $arr->lv_0 = _hi() . 'lv';
  is($arr->get_0, 'hilv', 'array lvalue PADTMP assignment');
  $arr->lv_0 = undef;
  ok(!defined($arr->get_0), 'array lvalue undef assignment');
}

# --- Section 6: Multi-step chaining & PADTMP in chained setters/accessors ---
{
  my $h = CompHashAll->new();
  my $ret_h = $h->cset_a(_hi() . '1')->cacc_b(_hi() . '2');
  is($ret_h, $h, 'hash multi-step chain returns self');
  is($h->get_a, 'hi1', 'hash multi-step chain stored cset_a PADTMP');
  is($h->cacc_b, 'hi2', 'hash multi-step chain stored cacc_b PADTMP');

  my $a = CompArrayAll->new();
  my $ret_a = $a->cset_0(_hi() . '1')->cacc_1(_hi() . '2');
  is($ret_a, $a, 'array multi-step chain returns self');
  is($a->get_0, 'hi1', 'array multi-step chain stored cset_0 PADTMP');
  is($a->cacc_1, 'hi2', 'array multi-step chain stored cacc_1 PADTMP');
}

# --- Section 7: HashCACompat edge cases ---
{
  my $c = bless {}, 'CompCompat';

  # PADTMP in 1-arg and multi-arg calls
  for my $i (1 .. 3) {
    is($c->set_x(_hi() . $i), "hi$i", "compat setter PADTMP 1 arg ($i)");
    is($c->{x}, "hi$i", "compat setter PADTMP 1 arg stored ($i)");
  }
  my $r = $c->acc_x(_hi() . 'a', _hi() . 'b');
  is_deeply($r, ['hia', 'hib'], 'compat accessor PADTMP multi-arg returns arrayref');
  is_deeply($c->acc_x, ['hia', 'hib'], 'compat accessor PADTMP multi-arg stored');

  # Overwrite and undef
  is($c->set_x(undef), undef, 'compat setter stores undef');
  ok(exists($c->{x}) && !defined($c->{x}), 'compat setter undef exists');

  # Bad invocants
  for my $bad (undef, [], 'CompCompat') {
    my $desc = defined($bad) ? (ref($bad) || $bad) : 'undef';
    my $ok_s = eval { CompCompat::set_x($bad, 1); 1 };
    ok(!$ok_s && $@ =~ /no hash ref supplied/, "compat setter rejects $desc");
    my $ok_a = eval { CompCompat::acc_x($bad); 1 };
    ok(!$ok_a && $@ =~ /no hash ref supplied/, "compat accessor rejects $desc");
  }
  my $ok_0 = eval { CompCompat::acc_x(); 1 };
  ok(!$ok_0, 'compat accessor 0 args croaks');

  # Direct _newxs_compat_* with single/multi-arg and tied hash STORE
  {
    package CompCompatTieH;
    sub TIEHASH { bless { d => {}, stores => 0 }, $_[0] }
    sub FETCH   { $_[0]{d}{$_[1]} }
    sub STORE   { $_[0]{stores}++; $_[0]{d}{$_[1]} = $_[2] }

    package CompCompatDirect;
    Class::XSAccessor::_newxs_compat_setter('CompCompatDirect::c_set', 'cs');
    Class::XSAccessor::_newxs_compat_accessor('CompCompatDirect::c_acc', 'ca');
  }

  my $cd = bless {}, 'CompCompatDirect';
  is($cd->c_set(10), 10, 'compat setter single arg');
  is_deeply($cd->c_set(1, 2, 3), [1, 2, 3], 'compat setter multi arg');
  is($cd->c_acc, undef, 'compat accessor unset');
  is($cd->c_acc('x'), 'x', 'compat accessor single arg');
  is($cd->c_acc, 'x', 'compat accessor get');
  is_deeply($cd->c_acc(4, 5), [4, 5], 'compat accessor multi arg');

  my %th;
  my $tie = tie %th, 'CompCompatTieH';
  my $ot = bless \%th, 'CompCompatDirect';
  $ot->c_set('t1');
  $ot->c_acc('t2');
  is($tie->{stores}, 2, 'compat setter/accessor invoke tied STORE');
}

# --- Section 8: Load-time -w warning check (cross-platform via File::Temp) ---
{
  my ($sfh, $script_file) = tempfile(UNLINK => 1);
  print {$sfh} "require Class::XSAccessor;\n"
             . "require Class::XSAccessor::Array;\n"
             . "print qq{OK\\n};\n";
  close $sfh;

  my ($ofh, $out_file) = tempfile(UNLINK => 1);
  close $ofh;
  my ($efh, $err_file) = tempfile(UNLINK => 1);
  close $efh;

  my $rc;
  {
    open my $saved_out, '>&', \*STDOUT or die "dup STDOUT: $!";
    open my $saved_err, '>&', \*STDERR or die "dup STDERR: $!";
    open STDOUT, '>', $out_file or die "redirect STDOUT: $!";
    open STDERR, '>', $err_file or die "redirect STDERR: $!";
    $rc = system($^X, '-Iblib/lib', '-Iblib/arch', '-w', $script_file);
    open STDOUT, '>&', $saved_out or die "restore STDOUT: $!";
    open STDERR, '>&', $saved_err or die "restore STDERR: $!";
  }

  local $/;
  open my $ro, '<', $out_file or die "read $out_file: $!";
  my $stdout = <$ro>;
  close $ro;
  open my $re, '<', $err_file or die "read $err_file: $!";
  my $stderr = <$re>;
  close $re;

  $stdout = '' unless defined $stdout;
  $stderr = '' unless defined $stderr;
  $stdout =~ s/\r\n/\n/g;
  is($rc >> 8, 0, 'perl -w require exits 0');
  is($stdout, "OK\n", 'perl -w require prints OK');
  is($stderr, '', 'perl -w require emits zero warnings');
}
