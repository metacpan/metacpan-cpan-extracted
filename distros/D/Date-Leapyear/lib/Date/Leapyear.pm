package Date::Leapyear;
use strict;
use warnings;
use Carp qw(croak);

use Exporter qw(import);
our @EXPORT = qw( isleap );

our $VERSION = '1.76';

sub isleap {
    croak 'isleap() takes one year' unless @_ == 1;
    my ($year) = @_;
    croak 'Year must be an integer, not ' . _show($year)
        unless defined $year && !ref $year && $year =~ /\A[-+]?\d+\z/;
    return 1 if ( ( $year % 400 ) == 0 );    # 400's are leap
    return 0 if ( ( $year % 100 ) == 0 );    # Other centuries are not
    return 1 if ( ( $year % 4 ) == 0 );      # All other 4's are leap
    return 0;                                # Everything else is not
}

sub _show {
    my $value = shift;
    return 'undef'       unless defined $value;
    return 'a reference' if ref $value;
    return "'$value'";
}

1;

__END__

=head1 NAME

Date::Leapyear - Is a particular year a leap year?

=head1 SYNOPSIS

    use Date::Leapyear;

    if ( isleap(2024) ) {
        print "2024 has a 29 February\n";
    }

    isleap(1900);    # 0: century years are not leap ...
    isleap(2000);    # 1: ... unless they divide by 400

=head1 DESCRIPTION

Date::Leapyear exports one function, C<isleap>, which returns 1 if a year
is a leap year and 0 if it is not.

It uses the Gregorian rule: a year is leap if it divides by 4, except
century years, which are leap only if they divide by 400. So 1600 and
2000 are leap years, and 1700, 1800, 1900 and 2100 are not.

The rule is used for every year, including years before the Gregorian
calendar began in 1582. That is called the proleptic Gregorian calendar.
Year 0 and negative years work, with astronomical numbering: year 0 is
1 BC and is leap, and year -1 is 2 BC. For a year written in the Julian
calendar, where every fourth year is leap, this module gives the wrong
answer for 1700, 1800 and 1900, and for any century year before 1582
that does not divide by 400.

The calendar, its history and more examples are at
L<https://dates.rcbowen.com/modules/date-leapyear/>.

=head1 FUNCTIONS

=head2 isleap

    $leap = isleap(2004);    # 1
    $leap = isleap(2001);    # 0

Takes one year, a whole number (a string of digits is fine, with an
optional sign). Returns 1 in a leap year and 0 otherwise. Exported by
default.

=head1 ERRORS

These croak, so the message names the line of your code that made the
call.

=over 4

=item isleap() takes one year

There were no arguments, or more than one.

=item Year must be an integer, not ...

The year is undefined, empty, a reference, or not a whole number
(C<'19x9'>, C<2024.5>, C<'1e3'>). Earlier versions gave an answer for
these, with a warning or without one.

=back

=head1 WHAT USES THIS MODULE

L<Date::ICal> uses it to know how long February is.

=head1 SEE ALSO

L<DateTime> has C<is_leap_year>, and so does L<Time::Piece>, which comes
with Perl. Use them if you are already using those modules.

L<Date::DayOfWeek>, L<Date::Easter> and my other date modules are listed
at L<https://dates.rcbowen.com/>.

The source is at L<https://github.com/rbowen/date-leapyear>. Bugs and
suggestions: L<https://github.com/rbowen/date-leapyear/issues>.

=head1 AUTHOR

Rich Bowen (rbowen@rcbowen.com), CPAN ID RBOW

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

=cut
