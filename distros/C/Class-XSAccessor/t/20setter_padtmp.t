use strict;
use warnings;
use Test::More tests => 36;
use Class::XSAccessor ();
use Class::XSAccessor::Array ();

# Regression tests for RT #184305:
# Setters and accessors must not steal the PV buffer from PADTMP/TEMP
# arguments (such as concatenation, uc(), sprintf(), or interpolation), which
# would otherwise leave the returned argument as undef.

{
  package HashPadTmp;
  Class::XSAccessor->import(
    class       => 'HashPadTmp',
    constructor => 'new',
    accessors   => { foo => 'foo', baz => 'baz', bar => 'bar' },
    setters     => { set_foo => 'foo' },
    predicates  => { has_bar => 'bar' },
  );
}

{
  package ArrayPadTmp;
  Class::XSAccessor::Array->import(
    class       => 'ArrayPadTmp',
    constructor => 'new',
    accessors   => { foo => 0 },
    setters     => { set_foo => 0 },
  );
}

sub _hi { 'hi' }

# 1. Exact RT #184305 accessor-return.t reproducer (plus repeated/entersub-optimized passes)
{
  my $f = HashPadTmp->new;
  for my $pass (1 .. 3) {
    my $from_set = $f->foo(_hi() . "ho$pass");
    is($from_set, "hiho$pass", "hash accessor returns concatenated PADTMP (pass $pass)");
    is($f->foo,   "hiho$pass", "hash accessor stored concatenated PADTMP (pass $pass)");
  }

  for my $pass (1 .. 3) {
    my $from_set = $f->set_foo(_hi() . "set$pass");
    is($from_set, "hiset$pass", "hash setter returns concatenated PADTMP (pass $pass)");
    is($f->foo,   "hiset$pass", "hash setter stored concatenated PADTMP (pass $pass)");
  }
}

# 2. Array accessor and setter with PADTMP/TEMP in scalar & list context
{
  my $a = ArrayPadTmp->new;
  for my $pass (1 .. 3) {
    my $from_set = $a->foo(_hi() . "arr$pass");
    is($from_set, "hiarr$pass", "array accessor returns concatenated PADTMP (pass $pass)");
    is($a->foo,   "hiarr$pass", "array accessor stored concatenated PADTMP (pass $pass)");
  }

  for my $pass (1 .. 3) {
    my $from_set = $a->set_foo(sprintf("fmt-%s-%d", _hi(), $pass));
    is($from_set, "fmt-hi-$pass", "array setter returns sprintf PADTMP (pass $pass)");
    is($a->foo,   "fmt-hi-$pass", "array setter stored sprintf PADTMP (pass $pass)");
  }

  my @list_h = HashPadTmp->new->foo(_hi() . "list");
  is_deeply(\@list_h, ["hilist"], "hash accessor returns PADTMP in list context");

  my @list_a = $a->set_foo(_hi() . "alist");
  is_deeply(\@list_a, ["hialist"], "array setter returns PADTMP in list context");
}

# 3. Lazy-accessor around-modifier PoC from RT #184305 (plain closure wrapper)
{
  my $orig_bar = \&HashPadTmp::bar;
  no warnings 'redefine';
  *HashPadTmp::bar = sub {
    my $self = shift;
    if (@_) {
      return $self->$orig_bar(@_);
    }
    return $self->$orig_bar if $self->has_bar;
    return $self->$orig_bar(uc($self->baz));
  };

  my $obj = HashPadTmp->new;
  is($obj->baz('bo'), 'bo', 'lazy PoC: baz setter returns value');
  is($obj->baz, 'bo', 'lazy PoC: baz getter returns value');
  ok(!$obj->has_bar, 'lazy PoC: has_bar initially false');
  is($obj->bar, 'BO', 'lazy PoC: around-wrapped bar returns uc(baz) on first call');
  ok($obj->has_bar, 'lazy PoC: has_bar true after lazy init');
  is($obj->bar, 'BO', 'lazy PoC: subsequent bar call returns cached value');
}

# 4. Tied hash and tied array with PADTMP writes
{
  package TiePadHash;
  sub TIEHASH { bless {}, shift }
  sub FETCH   { $_[0]{$_[1]} }
  sub STORE   { $_[0]{$_[1]} = $_[2] }
  sub EXISTS  { exists $_[0]{$_[1]} }

  package TiePadArray;
  sub TIEARRAY { bless [], shift }
  sub FETCH    { $_[0][$_[1]] }
  sub STORE    { $_[0][$_[1]] = $_[2] }
}

{
  my %th;
  tie %th, 'TiePadHash';
  my $obj = bless \%th, 'HashPadTmp';
  my $ret = $obj->set_foo(_hi() . "tied");
  is($ret, "hitied", "tied hash setter returns PADTMP");
  is($obj->foo, "hitied", "tied hash stored PADTMP");

  my @ta;
  tie @ta, 'TiePadArray';
  my $aobj = bless \@ta, 'ArrayPadTmp';
  my $aret = $aobj->foo(_hi() . "atied");
  is($aret, "hiatied", "tied array accessor returns PADTMP");
  is($aobj->foo, "hiatied", "tied array stored PADTMP");
}
