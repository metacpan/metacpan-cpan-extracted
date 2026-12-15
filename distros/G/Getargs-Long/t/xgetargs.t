use strict;
use warnings;

use Test::More tests => 2 * 18 + 5;

use Getargs::Long qw(ignorecase);

package BAR;

sub make { return bless {}, shift }

package FOO;

our @ISA = qw(BAR);

package main;

my $FOO = FOO->make;
my $BAR = BAR->make;

#-----------------------------------------------------------------------------------------------------------------------

# The same definitions for xgetargs() and cxgetargs(). try() isn't strict and edits @_ in place, tryw() is strict.

sub try_x
{
  my ($x, $y, $z, $t, $o, @other) = xgetargs(@_,
    { -strict => 0, -extra => 0, -inplace => 1 },
    'x' => ['i', 1],
    -y  => ['ARRAY', ['a', 'b']],
    'z' => [],
    't' => ['FOO', $FOO],
    -o  => 'i',
  );

  return ([$x, $y, $z, $t, $o], \@other, [@_]);
}

sub try_cx
{
  my ($x, $y, $z, $t, $o, @other) = cxgetargs(@_,
    { -strict => 0, -extra => 0, -inplace => 1 },
    'x' => ['i', 1],
    -y  => ['ARRAY', ['a', 'b']],
    'z' => [],
    't' => ['FOO', $FOO],
    -o  => 'i',
  );

  return ([$x, $y, $z, $t, $o], \@other, [@_]);
}

sub tryw_x
{
  return xgetargs(@_, 'x' => ['i'], 'y' => ['ARRAY', ['a', 'b']], 'l' => [], 'z' => undef, 't' => 'BAR');
}

sub tryw_cx
{
  return cxgetargs(@_, 'x' => ['i'], 'y' => ['ARRAY', ['a', 'b']], 'l' => [], 'z' => undef, 't' => 'BAR');
}

#-----------------------------------------------------------------------------------------------------------------------

foreach my $family (['xgetargs', \&try_x, \&tryw_x], ['cxgetargs', \&try_cx, \&tryw_cx])
{
  my ($name, $try, $tryw) = @$family;

  my ($values, $other, $args) = $try->(-o => -2, -t => $FOO, -Other => 2, ONE => 3);
  my ($x, $y, $z, $t, $o) = @$values;
  is($x, 1, "$name: default");
  is_deeply($y, ['a', 'b'], "$name: reference default");
  ok(!defined $z, "$name: optional without default");
  is(ref $t, 'FOO', "$name: object default");
  is($o, -2, "$name: mandatory");
  is(scalar @$other, 0, "$name: no extra arguments with -extra => 0");
  is("@$args", '-Other 2 ONE 3', "$name: -inplace leaves the unknown arguments");

  eval { $try->(-t => $FOO) };
  like($@, qr/\bargument 'o' missing\b/, "$name: missing mandatory argument");

  ($values) = $try->(-o => 1, -z => 'z', y => [], x => 5);
  ($x, $y, $z) = @$values;
  is($x, 5, "$name: given value replaces the default");
  is($z, 'z', "$name: optional without type");
  is_deeply($y, [], "$name: given reference replaces the default");

  eval { $try->(-o => undef, -z => 'z', y => [], x => 5) };
  like($@, qr/'o' cannot be undef\b/, "$name: typed argument can't be undef");

  eval { $tryw->(-Z => 'BIG Z', y => [], x => 5) };
  like($@, qr/\bargument 't' missing\b/, "$name: ignorecase, missing mandatory argument");

  my @r = $tryw->(-Z => 'BIG Z', y => [], x => 5, -t => $FOO);
  is($r[3], 'BIG Z', "$name: ignorecase");
  is(ref $r[4], 'FOO', "$name: subclass object");

  eval { $tryw->(-T => 1, -Z => 'BIG Z', y => [], x => 5) };
  like($@, qr/'t' must be of type BAR but/, "$name: wrong type");

  eval { $tryw->(-T => $BAR, -Z => 'BIG Z', y => [], x => 5, -ExtraArg => 'extra-VALUE') };
  like($@, qr/\bswitch: -extraarg\b/, "$name: unknown argument when strict");

  eval { $tryw->(-T => $BAR, -Z => 'BIG Z', -z => 1) };
  like($@, qr/\bMultiple switches given for: -z\b/, "$name: duplicate argument");
}

#-----------------------------------------------------------------------------------------------------------------------

# Each call site has its own cache, even in anonymous subroutines and evals
my $anon_x = sub { cgetargs(@_, qw(x)) };
my $anon_y = sub { cxgetargs(@_, y => ['s', 'default']) };
is(join(',', $anon_x->(x => 1)), '1');
is(join(',', eval { $anon_y->() }), 'default');
is(join(',', eval { cgetargs(@{[z => 3]}, qw(z)) }), '3');

# Defaults are copied for each call, except code references, which can't be
sub defaults
{
  return cxgetargs(@_, cb => ['CODE', sub { 42 }], h => ['HASH', { n => 1 }]);
}

my ($cb, $h) = defaults();
is($cb->(), 42);
$h->{n} = 2;
my @again = defaults();
is($again[1]{n}, 1);
