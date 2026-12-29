use strict;
use warnings;
use Test::More;

# Literal SQL for IN loses the parentheses around it, and the rules for that are subtle (SQL::Abstract uses
# Text::Balanced). Every string of up to six characters that matter here, and random longer ones, have to come out
# the way SQL::Abstract::Pg generates them. An empty result is an error in SQL::Abstract::XS.
plan skip_all => 'SQL::Abstract::Pg required' unless eval 'use SQL::Abstract::Pg; 1';

use SQL::Abstract::XS;

my ($pg, $xs) = (SQL::Abstract::Pg->new, SQL::Abstract::XS->new);
my @chars = ('(', ')', ' ', '\\', 'x', "\n");
my ($same, $empty, @different) = (0, 0);

sub compare {
  my $literal = shift;
  my $want    = eval { scalar $pg->where({a => {-in => \$literal}}) } // 'DIED';
  my $got     = eval { scalar $xs->where({a => {-in => \$literal}}) } // 'DIED';
  if    ($got eq $want)                                                                  { $same++ }
  elsif ($got eq 'DIED' && $@ =~ /^Literal SQL must not be empty/ && $want =~ /\(\s*\)/) { $empty++ }
  else                                                                                   { push @different, $literal }
}

my @strings = ('');
for my $length (1 .. 6) {
  @strings = map {
    my $s = $_;
    map {"$s$_"} @chars
  } @strings;
  compare($_) for @strings;
}

# Park-Miller, so every run tests the same strings
my $seed = 42;
sub random { $seed = $seed * 48271 % 2147483647; $seed % shift }
for (1 .. ($ENV{TEST_STATEMENTS} || 100_000)) {
  compare(join '', map { $chars[random(9) % 6] } 0 .. 6 + random(30));
}

is scalar @different, 0, 'nothing is different' or diag map { s/\n/\\n/gr . "\n" } @different[0 .. 20];
diag "$same identical, $empty empty";

done_testing;
