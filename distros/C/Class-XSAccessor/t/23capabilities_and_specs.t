use strict;
use warnings;

use Test::More tests => 47;
use Class::XSAccessor ();
use Class::XSAccessor::Array ();

# 1. Capability discovery API: capabilities() and has_capability()
{
  my $hcaps = Class::XSAccessor->capabilities;
  is(ref($hcaps), 'HASH', 'Class::XSAccessor->capabilities returns hashref');
  ok($hcaps->{getters} && $hcaps->{setters} && $hcaps->{accessors}
     && $hcaps->{lvalue_accessors} && $hcaps->{defined_predicates}
     && $hcaps->{exists_predicates} && $hcaps->{chained}
     && $hcaps->{true} && $hcaps->{false} && $hcaps->{constructors}
     && $hcaps->{per_method_spec},
     'Class::XSAccessor->capabilities contains expected core capabilities');

  # Fresh copy check: mutating returned hashref must not mutate internal table
  $hcaps->{getters} = 0;
  $hcaps->{nonexistent_cap} = 1;
  ok(Class::XSAccessor->has_capability('getters'), 'mutating capabilities() copy does not affect has_capability');
  ok(!Class::XSAccessor->has_capability('nonexistent_cap'), 'unknown capability is false');

  ok(!Class::XSAccessor->has_capability(), 'has_capability() with empty list returns false');
  ok(!Class::XSAccessor->has_capability(undef), 'has_capability(undef) returns false');
  ok(Class::XSAccessor->has_capability('getters', 'per_method_spec', 'chained'),
     'has_capability(multiple) returns true when all supported');
  ok(!Class::XSAccessor->has_capability('getters', 'not_a_cap'),
     'has_capability(multiple) returns false if any unsupported');

  my $acaps = Class::XSAccessor::Array->capabilities;
  is(ref($acaps), 'HASH', 'Class::XSAccessor::Array->capabilities returns hashref');
  ok($acaps->{getters} && $acaps->{setters} && $acaps->{accessors}
     && $acaps->{lvalue_accessors} && $acaps->{predicates}
     && $acaps->{chained} && $acaps->{true} && $acaps->{false}
     && $acaps->{constructors} && $acaps->{positional_constructors}
     && $acaps->{per_method_spec},
     'Class::XSAccessor::Array->capabilities contains expected core capabilities');
  ok(Class::XSAccessor::Array->has_capability('positional_constructors', 'per_method_spec'),
     'Array has_capability(multiple) works');
  ok(!Class::XSAccessor::Array->has_capability('exists_predicates'),
     'Array does not falsely claim hash-only exists_predicates');

  # Object/instance invocation also works
  my $dummy = bless {}, 'Class::XSAccessor';
  ok($dummy->has_capability('getters'), 'has_capability works on instance');
}

# 2. Per-method hashref specs: Hash (mixing chained and non-chained in one import)
{
  package SpecHash;
  Class::XSAccessor->import(
    constructor => 'new',
    chained     => 1,
    getters     => { get_a => { key => 'a' } },
    setters     => {
      set_a_chained => 'a',
      set_a_plain   => { key => 'a', chained => 0 },
    },
    accessors   => {
      acc_b_plain   => { key => 'b', chained => 0 },
      acc_b_chained => { key => 'b', chained => 1 },
    },
    predicates  => { has_a => { key => 'a' } },
    lvalue_accessors => { lv_a => { key => 'a' } },
  );
}

{
  my $h = SpecHash->new();
  is($h->set_a_chained('v1'), $h, 'hash: inherited chained => 1 works');
  is($h->get_a, 'v1', 'hash: per-method getter hashref spec works');
  ok($h->has_a, 'hash: per-method predicate hashref spec works');
  is($h->set_a_plain('v2'), 'v2', 'hash: per-method chained => 0 overrides top-level chained => 1');
  is($h->get_a, 'v2', 'hash: set_a_plain stored value');
  is($h->acc_b_plain('b1'), 'b1', 'hash: accessor chained => 0 returns value');
  is($h->acc_b_chained('b2'), $h, 'hash: accessor chained => 1 returns self');
  is($h->acc_b_plain, 'b2', 'hash: acc_b_chained stored value');
  $h->lv_a = 'lv';
  is($h->get_a, 'lv', 'hash: per-method lvalue_accessor hashref spec works');
}

# 3. Per-method hashref specs: Array (mixing chained and non-chained in one import)
{
  package SpecArr;
  Class::XSAccessor::Array->import(
    positional_constructor => 'new',
    getters     => { get_0 => { index => 0 } },
    setters     => {
      set_0_plain   => 0,
      set_0_chained => { index => 0, chained => 1 },
    },
    accessors   => {
      acc_1_chained => { index => 1, chained => 1 },
      acc_1_plain   => { index => 1, chained => 0 },
    },
    predicates  => { has_0 => { index => 0 } },
    lvalue_accessors => { lv_0 => { index => 0 } },
  );
}

{
  my $a = SpecArr->new();
  is($a->set_0_plain('a1'), 'a1', 'array: plain setter returns value');
  is($a->set_0_chained('a2'), $a, 'array: per-method chained => 1 returns self');
  is($a->get_0, 'a2', 'array: per-method getter hashref spec works');
  ok($a->has_0, 'array: per-method predicate hashref spec works');
  is($a->acc_1_chained('b1'), $a, 'array: per-method accessor chained => 1 returns self');
  is($a->acc_1_plain, 'b1', 'array: acc_1_chained stored value');
  $a->lv_0 = 'alv';
  is($a->get_0, 'alv', 'array: per-method lvalue_accessor hashref spec works');
}

# 4. Strict compile-time validation of per-method hashref specs
{
  my $ok = eval {
    Class::XSAccessor->import(class => 'SpecErr', getters => { g => { key => 'k', bogus => 1 } });
    1;
  };
  ok(!$ok && $@ =~ /Unknown option 'bogus'/, 'hash: rejects unknown option in spec');

  $ok = eval {
    Class::XSAccessor::Array->import(class => 'SpecErrA', getters => { g => { index => 0, bogus => 1 } });
    1;
  };
  ok(!$ok && $@ =~ /Unknown option 'bogus'/, 'array: rejects unknown option in spec');

  $ok = eval {
    Class::XSAccessor->import(class => 'SpecErr', getters => { g => { key => 'k', chained => 1 } });
    1;
  };
  ok(!$ok && $@ =~ /Option 'chained' is not supported/, 'hash: rejects explicit chained on getter');

  $ok = eval {
    Class::XSAccessor::Array->import(class => 'SpecErrA', predicates => { p => { index => 0, chained => 0 } });
    1;
  };
  ok(!$ok && $@ =~ /Option 'chained' is not supported/, 'array: rejects explicit chained on predicate');

  $ok = eval {
    Class::XSAccessor->import(class => 'SpecErr', getters => { g => { key => undef } });
    1;
  };
  ok(!$ok && $@ =~ /Cannot use undef as a hash key/, 'hash: rejects undef key inside spec');

  $ok = eval {
    Class::XSAccessor->import(class => 'SpecErr', getters => { g => {} });
    1;
  };
  ok(!$ok && $@ =~ /Cannot use undef as a hash key/, 'hash: rejects missing key inside spec');

  $ok = eval {
    Class::XSAccessor::Array->import(class => 'SpecErrA', getters => { g => { index => undef } });
    1;
  };
  ok(!$ok && $@ =~ /Cannot use undef as a array index/, 'array: rejects undef index inside spec');

  $ok = eval {
    Class::XSAccessor::Array->import(class => 'SpecErrA', getters => { g => { index => -1 } });
    1;
  };
  ok(!$ok && $@ =~ /Invalid array index/, 'array: rejects negative index inside spec');

  $ok = eval {
    Class::XSAccessor::Array->import(class => 'SpecErrA', getters => { g => {} });
    1;
  };
  ok(!$ok && $@ =~ /Cannot use undef as a array index/, 'array: rejects missing index inside spec');

  # Backward compatibility: top-level chained => 1 alongside getters/predicates still works
  Class::XSAccessor->import(
    class      => 'SpecTopChained',
    chained    => 1,
    getters    => { g => 'x' },
    predicates => { p => 'x' },
    setters    => { s => 'x' },
  );
  my $tc = bless { x => 'top' }, 'SpecTopChained';
  is($tc->g, 'top', 'top-level chained => 1 leaves getter unaffected');
  ok($tc->p, 'top-level chained => 1 leaves predicate unaffected');
  is($tc->s('new'), $tc, 'top-level chained => 1 chains setter');
}

# 4. Module error attribution, subclass capability inheritance, and Unicode index validation
{
  {
    package SpecErrModH;
    sub foo { 1 }
    package SpecErrModA;
    sub foo { 1 }
    package SpecCapSubclass;
    our @ISA = ('Class::XSAccessor');
  }

  eval { Class::XSAccessor->import(class => 'SpecErrModH', getters => { foo => 'foo' }); 1 };
  like($@, qr/'use Class::XSAccessor'\./, 'hash replace error names Class::XSAccessor');
  unlike($@, qr/Heavy/, 'hash replace error does not name Heavy');

  eval { Class::XSAccessor::Array->import(class => 'SpecErrModA', getters => { foo => 0 }); 1 };
  like($@, qr/'use Class::XSAccessor::Array'\./, 'array replace error names Class::XSAccessor::Array');
  unlike($@, qr/Heavy/, 'array replace error does not name Heavy');

  ok(SpecCapSubclass->has_capability('clearers', 'weak_ref'), 'subclass inherits has_capability');

  eval {
    Class::XSAccessor::Array->import(
      class   => 'SpecUnicodeIdx',
      getters => { u => "\x{0661}" },
    );
  };
  like($@, qr/Invalid array index/, 'rejects non-ASCII Unicode digits as array index');
}
