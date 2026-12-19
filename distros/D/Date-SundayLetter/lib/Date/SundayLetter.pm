package Date::SundayLetter;
use strict;
use warnings;
use Carp;

require Exporter;
our @ISA       = qw(Exporter);
our @EXPORT    = qw( sundayletter letter );
our @EXPORT_OK = qw( parameter );
our $VERSION = '1.16';

# Documentation {{{

=head1 NAME

Date::SundayLetter - Calculates the Sunday Letters for a given year

=head1 SYNOPSIS

  use Date::SundayLetter;
  $letter = sundayletter( 1996 );   # 'GF'

  # - or just -

  $letter = letter( 1996 );         # 'GF'
  $letter = letter( 2026 );         # 'D'

=head1 DESCRIPTION

Sunday Letters are an important concept from calendrics. Stated very
simply, the Sunday letter says which day of the first week of January is
the first Sunday of the year. Knowing it makes it easy to work out the day
of the week of any date in that year, when Easter falls, and a variety of
other things.

Label 1 January C<A>, 2 January C<B>, and so on to 7 January C<G>, then
start again at C<A> on 8 January, all through the year. Every Sunday of the
year then has the same letter, and that is the year's Sunday letter. The
following table shows the Sunday letter for each day of the week that
1 January can fall on:

 1 January      First Sunday    Sunday Letter
 Sunday         1 January       A
 Monday         7 January       G
 Tuesday        6 January       F
 Wednesday      5 January       E
 Thursday       4 January       D
 Friday         3 January       C
 Saturday       2 January       B

In leap years, you have two Sunday Letters. The labels skip 29 February,
so from 1 March on, every Sunday carries the letter before the one it had
in January and February (with A being considered one letter after G). The
first letter is for January and February, the second for the rest of the
year: 2000 is C<BA>, and 2024 is C<GF>.

There is a full treatment of Sunday Letters in The Oxford Companion to the
Year (Blackburn and Holford-Strevens).

Given the Sunday Letter and the Golden Number (see L<Date::GoldenNumber>),
you can immediately look up the dates for Easter (Gregorian or Julian) in
a simple table. That is, if you happen to have said table.

=head2 Which calendar

The letters are for the Gregorian calendar, with its rules used for every
year, including years before it began in 1582. Year 0 is 1 BC, and negative
years count back from there, as astronomers number them. For the Julian
calendar's letters, which differ, see C<eastern_sunday_letter> in
L<DateTime::Event::Easter>.

=head1 FUNCTIONS

Both C<sundayletter> and C<letter> are exported by default.

=head2 sundayletter

  $letter = sundayletter( $year );

Returns the year's Sunday letter: one letter from C<A> to C<G>, or two in a
leap year (January and February first, then the rest of the year).

=head2 letter

  $letter = letter( $year );

The same as L</sundayletter>, with a shorter name.

=head2 parameter

  use Date::SundayLetter qw(parameter);
  $p = parameter( $year );

The "parameter" used in the calculation: a number from 0 to 6 that tracks
how far the Gregorian calendar has drifted from the Julian one, because
the Gregorian calendar skips three leap days every four centuries. It is
the same for every year of a century. Not exported unless you ask for it.

=head2 sundayletters

The function's old name, kept so code that called it keeps working. Use
L</sundayletter>.

=head1 ERRORS

All of these croak, so the message names the line of your code that made
the call.

=over 4

=item Year must be an integer, not '...'

The year is undefined, empty, a reference, or not a whole number (C<1999.5>
and C<1e3> are not years). Negative years are fine.

=item sundayletter() takes one year

=item letter() takes one year

=item parameter() takes one year

More than one argument was given.

=back

=head1 WHAT USES THIS MODULE

Nothing on CPAN depends on Date::SundayLetter (checked 18 December 2026),
and none of the author's other modules use it.

Related modules to know about:

=over 4

=item Date::GoldenNumber

Its companion for Easter tables, by the same author. It used to ship
inside Date-Passover, and is now in its own Date-GoldenNumber
distribution.

=item Date::Vruceleto

Roman Pavlov's module for the vruceleto, the Russian Sunday letters
written in Cyrillic, and the 28-year solar cycle. It points here for the
Western letters.

=item DateTime::Event::Easter

Has C<western_sunday_letter> and C<eastern_sunday_letter> (the Julian
calendar's letters), and C<golden_number>, for L<DateTime> users. Its
C<western_sunday_letter> gives the same letters as this module for every
year the tests check.

=back

=head1 SEE ALSO

L<Date::GoldenNumber>, L<DateTime::Event::Easter>, L<Date::Easter>,
L<Date::Passover>

L<https://en.wikipedia.org/wiki/Dominical_letter>, where Sunday letters are
called dominical letters.

I<The Oxford Companion to the Year>, by Bonnie Blackburn and Leofranc
Holford-Strevens (Oxford University Press, 1999).

Bugs and suggestions: L<https://github.com/rbowen/date-sundayletter/issues>.
The DateTime project's mailing list, datetime@perl.org, is a good place to
ask about calendars in general (see L<https://lists.perl.org/list/datetime.html>).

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

# }}}

# sub sundayletter {{{

sub sundayletter { return _letters( _year( 'sundayletter', @_ ) ) }
sub letter       { return _letters( _year( 'letter',       @_ ) ) }

# The name the code used to have. sundayletter() is the documented name;
# this one stays so old code keeps working.
sub sundayletters { return _letters( _year( 'sundayletters', @_ ) ) }

sub _letters {
    my $year = shift;

    my @letters = qw(A G F E D C B);

    my $p = parameter($year);

    my $q = _floor_div( $year, 4 ); # divide by 4, discard remainder
    my $t = $year + $q + $p; # Add quotient to year, and add
                             # the parameter.
    my $d = $t % 7; # Remainder when divided by 7 gives the
                    # displacement from January 1 to the first Sunday
                    # of the year.

    my $letter;
    if ( _isleap($year) ) {
        $letter = $letters[$d-1] . $letters[$d] ;
    } else {
        $letter = $letters[$d];
    }

    return $letter;
} #}}}

# sub parameter {{{

sub parameter {
# The "parameter" is a magic number that tracks how far the Gregorian
# calendar is from the Julian calendar. It has roughly to do with the
# fact that the Gregorian calendar observes leap year on the 4-century
# mark, and the Julian calendar does not.
    my $year = _year( 'parameter', @_ );

    my $S = _floor_div( $year, 100 );
    my $P = ( _floor_div( $S, 4 ) - $S ) % 7;

    return $P;
} # }}}

# One whole-number year, or croak from the caller's line.
sub _year {
    my $name = shift;
    croak "$name() takes one year" if @_ > 1;
    my $year = shift;
    croak "Year must be an integer, not " . _show($year)
        unless defined $year && !ref $year && $year =~ /\A-?\d+\z/;
    return $year;
}

sub _show {
    my $value = shift;
    return 'undef'       unless defined $value;
    return 'a reference' if ref $value;
    return "'$value'";
}

# Gregorian leap year rule.
sub _isleap {
    my $y = shift;
    return ( $y % 4 == 0 && $y % 100 != 0 ) || $y % 400 == 0;
}

# Division that rounds down, so years before 1 AD work. Perl's int()
# rounds toward zero.
sub _floor_div {
    my ( $a, $b ) = @_;
    my $q = int( $a / $b );
    $q-- if $q * $b > $a;
    return $q;
}

1;


