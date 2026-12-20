#!/usr/bin/perl -T
use strict;
use warnings;

use Test::More;
use Scalar::Util ();

BEGIN {
  if (!${^TAINT}) {
    plan skip_all => 'Perl not running in taint mode (-T)';
  }
  plan tests => 17;
}

use Class::XSAccessor ();
use Class::XSAccessor::Array ();

{
  package TaintHashObj;
  Class::XSAccessor->import(
    class            => 'TaintHashObj',
    constructor      => 'new',
    getters          => { get_x => 'x' },
    setters          => { set_x => 'x' },
    accessors        => { x => 'x' },
    lvalue_accessors => { lv => 'lv' },
  );
  Class::XSAccessor->import(
    class   => 'TaintHashObj',
    chained => 1,
    setters => { cset_x => 'x' },
  );
}

{
  package TaintArrayObj;
  Class::XSAccessor::Array->import(
    class            => 'TaintArrayObj',
    constructor      => 'new',
    getters          => { get_x => 0 },
    setters          => { set_x => 0 },
    accessors        => { x => 0 },
    lvalue_accessors => { lv => 1 },
  );
  Class::XSAccessor::Array->import(
    class   => 'TaintArrayObj',
    chained => 1,
    setters => { cset_x => 0 },
  );
}

my $taint_src = defined $ENV{PATH} ? $ENV{PATH} : $^X;
my $tainted   = substr($taint_src, 0, 0) . 'tainted_val';
my $clean     = 'clean_val';

ok(Scalar::Util::tainted($tainted),  'test setup: $tainted is tainted');
ok(!Scalar::Util::tainted($clean),   'test setup: $clean is untainted');

# 1. Hash object taint propagation
{
  my $h = TaintHashObj->new(x => $tainted);
  ok(Scalar::Util::tainted($h->get_x), 'hash constructor + getter preserves taint');

  $h->set_x($clean);
  ok(!Scalar::Util::tainted($h->get_x), 'hash setter with clean value is untainted');

  my $ret = $h->set_x($tainted);
  ok(Scalar::Util::tainted($ret),       'hash setter return value preserves taint');
  ok(Scalar::Util::tainted($h->get_x),  'hash getter after setter preserves taint');

  $h->x($clean);
  ok(!Scalar::Util::tainted($h->x),     'hash accessor overwrite with clean is untainted');
  $h->x($tainted);
  ok(Scalar::Util::tainted($h->x),      'hash accessor preserves taint');

  $h->cset_x($clean);
  $h->cset_x($tainted);
  ok(Scalar::Util::tainted($h->get_x),  'hash chained_setter preserves taint');

  $h->lv = $tainted;
  ok(Scalar::Util::tainted($h->lv),     'hash lvalue_accessor preserves taint');
}

# 2. Array object taint propagation
{
  my $a = TaintArrayObj->new();
  my $ret = $a->set_x($tainted);
  ok(Scalar::Util::tainted($ret),       'array setter return value preserves taint');
  ok(Scalar::Util::tainted($a->get_x),  'array getter preserves taint');

  $a->set_x($clean);
  ok(!Scalar::Util::tainted($a->get_x), 'array setter with clean value is untainted');

  $a->x($tainted);
  ok(Scalar::Util::tainted($a->x),      'array accessor preserves taint');

  $a->cset_x($clean);
  $a->cset_x($tainted);
  ok(Scalar::Util::tainted($a->get_x),  'array chained_setter preserves taint');

  $a->lv = $tainted;
  ok(Scalar::Util::tainted($a->lv),     'array lvalue_accessor preserves taint');
  is($a->lv, 'tainted_val',             'array lvalue_accessor value matches');
}
