package Date::GoldenNumber;
use strict;
use warnings;
use Carp;
use Exporter ();

our $VERSION     = '1.17';
our @ISA         = qw(Exporter);
# Give a hoot don't pollute, do not export more than needed by default
our @EXPORT      = qw(golden);
our @EXPORT_OK   = ();
our %EXPORT_TAGS = ();

=head1 NAME

Date::GoldenNumber - Calculates the golden number used in John Conway's date calculations

=head1 SYNOPSIS

  use Date::GoldenNumber;
  $g = golden( 1992 );    # 17

=head1 DESCRIPTION

Most of John Conway's date calculation algorithms need the golden
number, which is Remainder(Y/19) + 1. Yes, this is very simple, but it
is inconvenient to have to remember this.

The golden number says where a year falls in the 19 year Metonic cycle, after
which the phases of the moon repeat on nearly the same dates. It is 1 to 19.
Year 1 has golden number 2, and the number repeats every 19 years.

Date::Passover used this in version 1 and no longer needs it, since it now
calculates the Hebrew calendar exactly. It stays here for anyone using
Conway's methods, such as the Easter calculations.

=head1 FUNCTIONS

=head2 golden( YEAR )

Returns the golden number, 1 to 19, of the year. C<golden> is exported by
default. Years before 1 work too: C<golden(0)> is 1 and C<golden(-1)> is 19.

=head1 ERRORS

C<golden> croaks if the year is missing or is not an integer.

=head1 SUPPORT

datetime@perl.org

=head1 AUTHOR

	Rich Bowen
	CPAN ID: RBOW
	rbowen@rcbowen.com
	http://www.rcbowen.com

=head1 LICENSE

Copyright 2001-2026 Rich Bowen.

Licensed under the Apache License, Version 2.0 (the "License"); you may
not use this file except in compliance with the License. You may obtain a
copy of the License in the F<LICENSE> file, or at
L<https://www.apache.org/licenses/LICENSE-2.0>.

Unless required by applicable law or agreed to in writing, software
distributed under the License is distributed on an "AS IS" BASIS, WITHOUT
WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied. See the
License for the specific language governing permissions and limitations
under the License.

=head1 SEE ALSO

 perl
 Date::Easter
 Date::Passover

The source is at L<https://github.com/rbowen/date-passover>.

=cut

sub golden {
    my $year = shift;
    croak "golden: a year is required" unless defined $year;
    croak "golden: year '$year' is not an integer"
      unless $year =~ /\A[+-]?\d+\z/;
    my $g = ( $year % 19 ) + 1;
    return $g;
}

1;

