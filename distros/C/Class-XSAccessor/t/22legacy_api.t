use strict;
use warnings;

use Test::More tests => 43;
use Class::XSAccessor ();
use Class::XSAccessor::Array ();

# 1. Empty import list -> silent no-op, zero warnings
{
  my @warns;
  local $SIG{__WARN__} = sub { push @warns, $_[0] };
  Class::XSAccessor->import();
  Class::XSAccessor::Array->import();
  is_deeply(\@warns, [], 'empty import() emits zero warnings');
}

# 2. Empty buckets -> silent no-op, zero warnings
{
  my @warns;
  local $SIG{__WARN__} = sub { push @warns, $_[0] };
  package LegacyEmptyBuckets;
  Class::XSAccessor->import(
    getters      => {},
    setters      => [],
    true         => [],
    constructors => [],
  );
  Class::XSAccessor::Array->import(
    getters                 => {},
    true                    => [],
    constructors            => [],
    positional_constructors => [],
  );
  ::is_deeply(\@warns, [], 'empty buckets emit zero warnings');
}

# 3. Plural precedence: constructors over constructor; positional_constructors over positional_constructor
{
  package LegacyPrecHash;
  Class::XSAccessor->import(
    constructor  => 'c0',
    constructors => ['c1'],
    getters      => { get_x => 'x' },
  );

  package LegacyPrecArr;
  Class::XSAccessor::Array->import(
    constructor             => 'c0',
    constructors            => ['c1'],
    positional_constructor  => 'p0',
    positional_constructors => ['p1'],
    getters                 => { get_0 => 0 },
  );
}

ok(!LegacyPrecHash->can('c0'), 'hash: constructors takes precedence over constructor');
ok(LegacyPrecHash->can('c1'),  'hash: constructors installs c1');
is(LegacyPrecHash->c1(x => 7)->get_x, 7, 'hash: c1 works');

ok(!LegacyPrecArr->can('c0'), 'array: constructors takes precedence over constructor');
ok(LegacyPrecArr->can('c1'),  'array: constructors installs c1');
ok(!LegacyPrecArr->can('p0'), 'array: positional_constructors takes precedence over positional_constructor');
ok(LegacyPrecArr->can('p1'),  'array: positional_constructors installs p1');
is(LegacyPrecArr->p1(42)->get_0, 42, 'array: p1 works');

# 4. replace => 0 vs replace => 1 on pure-Perl sub and XS sub, with redefine warning check
{
  package LegacyReplace;
  sub pp_sub { 'pp' }
}

{
  my $ok = eval q{
    package LegacyReplace;
    Class::XSAccessor->import(getters => { pp_sub => 'x' });
    1;
  };
  ok(!$ok && $@ =~ /Cannot replace existing subroutine/, 'replace => 0 refuses pure-Perl sub');

  my @warns;
  {
    use warnings 'redefine';
    local $SIG{__WARN__} = sub { push @warns, $_[0] };
    Class::XSAccessor->import(
      class   => 'LegacyReplace',
      replace => 1,
      getters => { pp_sub => 'x' },
    );
  }
  is_deeply(\@warns, [], 'replace => 1 on pure-Perl sub emits zero redefine warnings');

  $ok = eval q{
    Class::XSAccessor->import(
      class   => 'LegacyReplace',
      getters => { pp_sub => 'y' },
    );
    1;
  };
  ok(!$ok && $@ =~ /Cannot replace existing subroutine/, 'replace => 0 refuses existing XS sub');

  @warns = ();
  {
    use warnings 'redefine';
    local $SIG{__WARN__} = sub { push @warns, $_[0] };
    Class::XSAccessor->import(
      class   => 'LegacyReplace',
      replace => 1,
      getters => { pp_sub => 'y' },
    );
  }
  is_deeply(\@warns, [], 'replace => 1 on existing XS sub emits zero redefine warnings');
  is(bless({ y => 'ok_y' }, 'LegacyReplace')->pp_sub, 'ok_y', 'replaced XS sub uses new slot');
}

# 5. Direct calls to every public legacy newxs_* function
{
  Class::XSAccessor::newxs_constructor('LegacyDirectHash::new');
  Class::XSAccessor::newxs_getter('LegacyDirectHash::get_a', 'a');
  Class::XSAccessor::newxs_setter('LegacyDirectHash::set_a', 'a', 0);
  Class::XSAccessor::newxs_setter('LegacyDirectHash::cset_a', 'a', 1);
  Class::XSAccessor::newxs_accessor('LegacyDirectHash::acc_b', 'b', 0);
  Class::XSAccessor::newxs_accessor('LegacyDirectHash::cacc_b', 'b', 1);
  Class::XSAccessor::newxs_lvalue_accessor('LegacyDirectHash::lv_c', 'c');
  Class::XSAccessor::newxs_predicate('LegacyDirectHash::pred_a', 'a');
  Class::XSAccessor::newxs_defined_predicate('LegacyDirectHash::def_a', 'a');
  Class::XSAccessor::newxs_exists_predicate('LegacyDirectHash::ex_a', 'a');
  Class::XSAccessor::newxs_boolean('LegacyDirectHash::is_t', 1);
  Class::XSAccessor::newxs_boolean('LegacyDirectHash::is_f', 0);

  my $dh = LegacyDirectHash->new(a => undef);
  isa_ok($dh, 'LegacyDirectHash');
  ok($dh->ex_a, 'direct newxs_exists_predicate');
  ok(!$dh->def_a, 'direct newxs_defined_predicate');
  ok(!$dh->pred_a, 'direct newxs_predicate');
  is($dh->set_a('v1'), 'v1', 'direct newxs_setter');
  is($dh->get_a, 'v1', 'direct newxs_getter');
  is($dh->cset_a('v2'), $dh, 'direct newxs_setter chained');
  is($dh->acc_b('b1'), 'b1', 'direct newxs_accessor write');
  is($dh->cacc_b('b2'), $dh, 'direct newxs_accessor chained');
  is($dh->acc_b, 'b2', 'direct newxs_accessor read');
  $dh->lv_c = 'lv1';
  is($dh->lv_c, 'lv1', 'direct newxs_lvalue_accessor');
  ok($dh->is_t, 'direct newxs_boolean true');
  ok(!$dh->is_f, 'direct newxs_boolean false');

  Class::XSAccessor::Array::newxs_constructor('LegacyDirectArr::new_empty');
  Class::XSAccessor::Array::newxs_positional_constructor('LegacyDirectArr::new');
  Class::XSAccessor::Array::newxs_getter('LegacyDirectArr::get_0', 0);
  Class::XSAccessor::Array::newxs_setter('LegacyDirectArr::set_0', 0, 0);
  Class::XSAccessor::Array::newxs_setter('LegacyDirectArr::cset_0', 0, 1);
  Class::XSAccessor::Array::newxs_accessor('LegacyDirectArr::acc_1', 1, 0);
  Class::XSAccessor::Array::newxs_accessor('LegacyDirectArr::cacc_1', 1, 1);
  Class::XSAccessor::Array::newxs_lvalue_accessor('LegacyDirectArr::lv_2', 2);
  Class::XSAccessor::Array::newxs_predicate('LegacyDirectArr::has_0', 0);

  my $dae = LegacyDirectArr->new_empty('ignored');
  is_deeply([ @$dae ], [], 'direct Array::newxs_constructor');
  my $da = LegacyDirectArr->new('p0', 'p1');
  is($da->get_0, 'p0', 'direct Array::newxs_positional_constructor + newxs_getter');
  ok($da->has_0, 'direct Array::newxs_predicate');
  is($da->set_0('x0'), 'x0', 'direct Array::newxs_setter');
  is($da->cset_0('y0'), $da, 'direct Array::newxs_setter chained');
  is($da->acc_1('x1'), 'x1', 'direct Array::newxs_accessor write');
  is($da->cacc_1('y1'), $da, 'direct Array::newxs_accessor chained');
  is($da->acc_1, 'y1', 'direct Array::newxs_accessor read');
  $da->lv_2 = 'lv2';
  is($da->lv_2, 'lv2', 'direct Array::newxs_lvalue_accessor');
}

# 6. @CARP_NOT caller-location boundary
{
  my $ok_h = eval {
    Class::XSAccessor->import(class => 'LegacyCarpHash', getters => { g => undef });
    1;
  };
  my $err_h = $@ || '';
  ok(!$ok_h, 'hash import croaks on undef key');
  like($err_h, qr/\Q$0\E/, '@CARP_NOT reports caller file for Class::XSAccessor');
  unlike($err_h, qr/XSAccessor\.pm line|Heavy\.pm line/, '@CARP_NOT hides internal modules for Hash');

  my $ok_a = eval {
    Class::XSAccessor::Array->import(class => 'LegacyCarpArr', getters => { g => -1 });
    1;
  };
  my $err_a = $@ || '';
  ok(!$ok_a, 'array import croaks on negative index');
  like($err_a, qr/\Q$0\E/, '@CARP_NOT reports caller file for Class::XSAccessor::Array');
  unlike($err_a, qr/Array\.pm line|Heavy\.pm line/, '@CARP_NOT hides internal modules for Array');
}
