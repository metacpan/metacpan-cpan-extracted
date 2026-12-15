#!/usr/bin/perl

# Numeric ranges in the terminal generator file: the values they stand for, and the mistakes they report

use strict;
use warnings;

use Test::More;
use yagg::TerminalParser;

#-----------------------------------------------------------------------------------------------------------------------

sub Parse_Range
{
  my $range = shift;

  my @warnings;
  local $SIG{__WARN__} = sub { push @warnings, @_ };

  my $parsed = eval { yagg::TerminalParser->new->Parse("%%\n$range return X;\n") };

  return ($parsed ? $parsed->{'TERMINALS'}{'X'} : undef, join('', @warnings, $@));
}

#-----------------------------------------------------------------------------------------------------------------------

# The values of a range, as printed
sub Values
{
  my $range = shift;

  my $d = $range->{'decimals'};
  my @scaled = defined $range->{'values'} ? @{$range->{'values'}} : map { $range->{'start'} + $_ * $range->{'step'} }
    0 .. $range->{'count'} - 1;

  return map { $d ? sprintf("%s%d.%0${d}d", $_ < 0 ? '-' : '', int(abs($_) / 10**$d), abs($_) % 10**$d) : $_ } @scaled;
}

# [ range, expected values ]
my @ranges = (
  ['int[1..5]', [1 .. 5]],
  ['int[ -2 .. 2 ]', [-2 .. 2]],
  ['int[0 .. 100 by 25]', [0, 25, 50, 75, 100]],
  ['int[0..10 by 4]', [0, 4, 8]],
  ['int[3..1 by -1]', [3, 2, 1]],
  ['int[5..5]', [5]],
  ['int[1e2..3e2 by 1e2]', [100, 200, 300]],
  ["float[0.0 ..\n 0.3 by 0.1]", ['0.0', '0.1', '0.2', '0.3']],
  ['float[0..1 by 0.25]', ['0.00', '0.25', '0.50', '0.75', '1.00']],
  ['float[0.0..1 by 0.3]', ['0.0', '0.3', '0.6', '0.9']],
  ['float[0.5..-0.5 by -0.5]', ['0.5', '0.0', '-0.5']],
  ['float[-.05..0.05 by 5e-2]', ['-0.05', '0.00', '0.05']],
  ['float[2.5..2.5]', ['2.5']],
);

my @errors = (
  ['int[1..2.5]', qr/must be whole numbers/],
  ['int[1..5 by 0]', qr/can't be 0/],
  ['int[5..1]', qr/goes away from its end. Use a negative step/],
  ['float[0..1 by -0.1]', qr/goes away from its end/],
  ['int[1..1e20]', qr/more than 15 digits/],
  ['int[0..5000000000]', qr/more than 4294967295 values/],
  ['int[1 to 5]', qr/Malformed range/],
  ['float[1..]', qr/Malformed range/],
);

plan tests => 2 * @ranges + 9 + 2 + @errors;

foreach my $test (@ranges)
{
  my ($text, $expected) = @$test;
  my ($range, $warnings) = Parse_Range($text);

  is($warnings, '', "$text parses");
  is_deeply([Values($range)], $expected, "values of $text");
}

# With no step, a float range has 101 values, 100 equal steps apart, as many decimals as they need to differ, and the
# exact ends
{
  my ($range, $warnings) = Parse_Range('float[0.0 .. 10.0]');
  my @values = Values($range);

  is($warnings, '', 'float range without a step parses');
  is(scalar @values, 101, 'it has 101 values');
  is($range->{'decimals'}, 1, 'with one decimal');
  is_deeply([@values[0, 1, 2, -2, -1]], ['0.0', '0.1', '0.2', '9.9', '10.0'], 'first and last values');

  my %distinct = map { $_ => 1 } @values;
  is(scalar keys %distinct, 101, 'all different');
  is_deeply(\@values, [map { sprintf('%.1f', $_ / 10) } 0 .. 100], 'every tenth');

  ($range) = Parse_Range('float[0 .. 1]');
  is_deeply([Values($range)], [map { sprintf('%.2f', $_ / 100) } 0 .. 100], 'float[0..1] has every hundredth');

  ($range) = Parse_Range('float[0 .. 1.23]');
  @values = Values($range);
  is_deeply([@values[0, 1, 2, 50, -2, -1]], ['0.00', '0.01', '0.02', '0.62', '1.22', '1.23'], 'rounded when uneven');

  ($range) = Parse_Range('float[0 .. 0.001]');
  is($range->{'decimals'}, 5, 'a narrow range gets more decimals');
}

# Without a range, int and float are bare values
{
  my $parsed = yagg::TerminalParser->new->Parse("%%\nint return A;\n( int | float ) return B;\n");
  is_deeply($parsed->{'TERMINALS'}{'A'}{'data'}, '"int"', 'int alone');
  is_deeply($parsed->{'TERMINALS'}{'B'}{'data'}, ['"int"', '"float"'], 'int and float in a list');
}

foreach my $test (@errors)
{
  my ($text, $expected) = @$test;
  my ($range, $warnings) = Parse_Range($text);

  like($warnings, $expected, "$text is an error");
}
