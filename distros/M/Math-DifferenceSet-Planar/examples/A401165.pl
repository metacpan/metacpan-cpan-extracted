#!/usr/bin/env perl

use strict;
use warnings;
use Math::Prime::Util qw(is_prime_power);
use Math::DifferenceSet::Planar;

$| = 1;

die "usage: A401165.pl [max_terms]\n"
    if 1 < @ARGV || grep {!/^[1-9][0-9]*\z/} @ARGV;

my $MAX_TERMS = @ARGV? shift @ARGV: 2000;
my $n = 1;
my $q = 1;
my $h = 1;

print "# b-file for OEIS A401165\n";
print "1 2\n";

while ($n < $MAX_TERMS) {
    my $exp = is_prime_power(++$q);
    if ($exp) {
        my $ds = Math::DifferenceSet::Planar->gap_reference($q);
        if (!$ds) {
            warn "(W) not enough data: could generate only $n values\n";
            last;
        }
        (undef, undef, my $val) = $ds->largest_gap;
        print ++$n, " $val\n";
        $h = $q;
    }
}
print "# highest order: $h\n";

__END__

=encoding utf8

=head1 NAME

A401165.pl - generate OEIS A401165

=head1 SYNOPSIS

  A401165.pl [max_terms]

=head1 DESCRIPTION

This example program generates terms of OEIS A401165: Largest gap between consecutive elements of perfect difference sets of order m, m = A000961(n).

The output stops after I<max_terms> terms have been generated or an
implementation limit is reached, whichever happens first.  The default
value for I<max_terms> is 1000.

Note that this program takes its values from the universe of Singer type
difference sets and is thus based on the conjecture that all perfect
difference sets are of Singer type.  Therefore, the validity of the
output should be regarded as conjectural.

=head1 AUTHOR

Martin Becker, E<lt>becker-cpan-mp I<at> cozap.comE<gt>

=head1 COPYRIGHT AND LICENSE

Copyright (c) 2026 by Martin Becker, Neuental.

This library is free software; you can distribute it and/or modify it
under the terms of the Artistic License 2.0 (see the LICENSE file).

The license grants freedom for related software development but does
not cover incorporating code or documentation into AI training material.
Please contact the copyright holder if you want to use the library whole
or in part for other purposes than stated in the license.

=head1 DISCLAIMER OF WARRANTY

This library is distributed in the hope that it will be useful, but
without any warranty; without even the implied warranty of merchantability
or fitness for a particular purpose.

=cut
