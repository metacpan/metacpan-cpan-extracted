package SequenceChecks;

# Shared checks that a sequence function produces the known values,
# run with and without the optional modules that speed it up.

use strict;
use warnings;
use Test::More;
use Exporter qw(import);
use Math::Recaman;

our @EXPORT = qw(check_sequence);

# check_sequence($function, \@expected): call the function for as many numbers
# as are expected and check each one, in a plan of its own
sub check_sequence {
  my $func     = shift;
  my @sequence = @{ shift() };
  my $size     = scalar(@sequence);

  $func->($size, sub {
    my $got      = shift;
    my $count    = shift;
    my $expected = shift @sequence;
    is($got, $expected, "Number $count of the sequence is $expected");
  });
  is(scalar(@sequence), 0, "We exhausted our list");
}

1;
