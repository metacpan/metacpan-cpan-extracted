use strict;
use warnings;

use Test::More tests => 2 * 23 + 5;

use Getargs::Long;

package BAR;

sub make { return bless {}, shift }

package FOO;

our @ISA = qw(BAR);

package main;

my $FOO = FOO->make;
my $BAR = BAR->make;

#-----------------------------------------------------------------------------------------------------------------------

# The same definitions for getargs() and cgetargs(): all mandatory, all optional, and scalar types

sub try_g { return getargs(@_, qw(x=i y=ARRAY z t=FOO)) }
sub try_c { return cgetargs(@_, qw(x=i y=ARRAY z t=FOO)) }

sub tryw_g { return getargs(@_, [qw(x=i y=ARRAY z t=FOO)]) }
sub tryw_c { return cgetargs(@_, [qw(x=i y=ARRAY z t=FOO)]) }

sub nums_g { return join(' ', getargs(@_, [qw(i=i n=n)])) }
sub nums_c { return join(' ', cgetargs(@_, [qw(i=i n=n)])) }

#-----------------------------------------------------------------------------------------------------------------------

foreach my $family (['getargs', \&try_g, \&tryw_g, \&nums_g], ['cgetargs', \&try_c, \&tryw_c, \&nums_c])
{
  my ($name, $try, $tryw, $nums) = @$family;

  eval { $try->(-x => -2, -t => $FOO, -Other => 1, -y => [], -z => undef) };
  like($@, qr/switch: -Other\b/, "$name: unknown argument");

  eval { $try->(-x => -2, -t => $FOO, -Y => [], -z => undef) };
  like($@, qr/\bargument 'y' missing\b/, "$name: case-sensitive by default");

  my ($x, $y, $z, $t) = $try->(-x => -2, -t => $FOO, -y => [qw(A C)], -z => undef);
  is($x, -2, "$name: integer");
  is_deeply($y, [qw(A C)], "$name: ARRAY");
  ok(!defined $z, "$name: untyped mandatory argument can be undef");
  is(ref $t, 'FOO', "$name: object");

  eval { $tryw->(-x => -2, -t => $FOO, -Other => 1, -y => [], -z => undef) };
  like($@, qr/switch: -Other\b/, "$name: optional, unknown argument");

  ($x, $y, $z, $t) = $tryw->(-t => $FOO, -z => []);
  ok(!defined $x, "$name: missing optional argument");
  ok(!defined $y, "$name: missing optional argument");
  is(ref $z, 'ARRAY', "$name: optional untyped argument");
  is(ref $t, 'FOO', "$name: optional object");

  # A class name is not an object of that class
  eval { $tryw->(-t => 'FOO') };
  like($@, qr/'t' must be of type FOO but is not a reference/, "$name: class name for an object");

  eval { $tryw->(-t => $BAR) };
  like($@, qr/'t' must be of type FOO but is BAR\b/, "$name: parent class object");

  eval { $tryw->(-y => {}) };
  like($@, qr/'y' must be of type ARRAY but is HASH\b/, "$name: wrong reference type");

  is($nums->(i => -3, n => '-20.4'), '-3 -20.4', "$name: integer and number");

  eval { $nums->(i => 'abc') };
  like($@, qr/'i' must be an integer \(type 'i'\) but is abc/, "$name: string for an integer");

  eval { $nums->(i => 1.5) };
  like($@, qr/'i' must be an integer/, "$name: decimal for an integer");

  eval { $nums->(n => '1x') };
  like($@, qr/'n' must be a number \(type 'n'\) but is 1x/, "$name: string for a number");

  eval { $nums->(n => []) };
  like($@, qr/'n' must be scalar/, "$name: reference for a number");

  # Errors are reported where the routine was called, not at its getargs() call
  my $line = __LINE__ + 1;
  eval { $try->(-x => 1) };
  like($@, qr/missing at \S+ line $line\.$/, "$name: location of a missing argument");

  $line = __LINE__ + 1;
  eval { $tryw->(-t => 1) };
  like($@, qr/must be of type FOO but is not a reference at \S+ line $line\.$/, "$name: location of a wrong type");

  $line = __LINE__ + 1;
  eval { $tryw->(-bogus => 1) };
  like($@, qr/Unknown switch: -bogus at \S+ line $line\.$/, "$name: location of an unknown argument");

  eval { $tryw->(-x => 1, 'y') };
  like($@, qr/Expected an even number of arguments/, "$name: odd number of arguments");
}

#-----------------------------------------------------------------------------------------------------------------------

# Errors in the argument definitions

my @args;

eval { xgetargs(@args, [] => 'i') };
like($@, qr/Argument name must be scalar, not ARRAY/);

eval { xgetargs(@args, 'x') };
like($@, qr/even amount of arguments in extended mode/);

eval { getargs(@args, qw(x x)) };
like($@, qr/Duplicate argument definition for 'x'/);

eval { getargs(@args, { -bogus => 1 }, 'x') };
like($@, qr/Unknown switch -bogus/);

{
  my $warning = '';
  local $SIG{__WARN__} = sub { $warning .= shift };
  getargs(@args, { -inplace => 1 }, ['x']);
  like($warning, qr/Ignoring -inplace when -strict/);
}
