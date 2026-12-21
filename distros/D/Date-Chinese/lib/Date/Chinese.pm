package Date::Chinese;
use strict;
use warnings;
use Carp qw(croak);

use Exporter qw(import);
our @EXPORT = qw( yearofthe );

our $VERSION = '1.16';

sub yearofthe {
    croak 'yearofthe() takes one year' unless @_ == 1;
    my $year = shift;
    croak 'Year must be an integer, not ' . _show($year)
        unless defined $year && !ref $year && $year =~ /\A[-+]?\d+\z/;

    my $cycle = ( $year - 3 ) % 60;

    # The stem gives the element; two stems share each one.
    # my @stems = qw(jia yi bing ding wu ji geng xin ren gui);
    my $stem  = $cycle % 10;
    my @stems = qw(wood wood fire fire earth earth metal metal water water);
    $stem = $stems[ $stem - 1 ];

    my $branch = $cycle % 12;
    # my @branches = qw( zi chou yin mao chen si
    #                    wu wei shen you xu hai );
    my @branches = qw(rat ox tiger hare dragon snake horse
      sheep monkey fowl dog pig );
    my $yearofthe = $branches[ $branch - 1 ];

    return "Year of the $yearofthe, $stem";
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

Date::Chinese - Calculate dates in the Chinese calendar

=head1 SYNOPSIS

    use Date::Chinese;

    print yearofthe(2026), "\n";    # Year of the horse, fire
    print yearofthe(1999), "\n";    # Year of the hare, earth

=head1 DESCRIPTION

Date::Chinese names a year in the sixty-year cycle of the Chinese
calendar: its animal (from the twelve earthly branches) and its element
(from the ten heavenly stems).

It names the year only. It does not convert dates, and it does not know
when the Chinese new year falls. The new year comes in late January or
February, so for the weeks of a Gregorian year before it, the name
belongs to the year before. For dates, months, leap months and the new
year, use L<DateTime::Calendar::Chinese>.

The calendar, its history and more examples are at
L<https://dates.rcbowen.com/modules/date-chinese/>.

=head1 FUNCTIONS

=head2 yearofthe

    $name = yearofthe(2026);    # "Year of the horse, fire"

Takes one Gregorian year, a whole number (a string of digits is fine,
with an optional sign), and returns a string of the form "Year of the
ANIMAL, ELEMENT". The animals are rat, ox, tiger, hare, dragon, snake,
horse, sheep, monkey, fowl, dog and pig. The elements are wood, fire,
earth, metal and water. Exported by default.

Years before 1 AD work, with astronomical numbering: year 0 is 1 BC.

=head1 ERRORS

These croak, so the message names the line of your code that made the
call.

=over 4

=item yearofthe() takes one year

There were no arguments, or more than one.

=item Year must be an integer, not ...

The year is undefined, empty, a reference, or not a whole number
(C<'19x9'>, C<2024.5>, C<'1e3'>). Earlier versions gave an answer for
these, with a warning or without one.

=back

=head1 ABOUT THE CHINESE CALENDAR

The Chinese calendar follows both the moon and the sun. Its months begin
at the new moon, and about seven years in every nineteen have a
thirteenth month to keep it in step with the seasons.

Years are also named in a cycle of sixty. There is a cycle of ten stems
and a cycle of twelve branches, running side by side. Each stem has an
element (wood, fire, earth, metal, water), a yang (fir, kindling, hill,
weapons, waves), a yin (bamboo, lamp-flame, plain, kettle, brooks), a
cardinal point (east, south, centre, west, north) and a planet
(Jupiter, Mars, Saturn, Venus, Mercury). Each branch has an animal, an
element, a double-hour, a compass point and a sign of the zodiac.

All of these cycles run at the same time, and the combinations they make
have their own meanings. There is a great deal more to it than the twelve
animals most people know.

There are, of course, many folks that have more knowledge of how this
all works than I do. I just used to be a mathematician.

My reference was I<The Oxford Companion to the Year>, by Bonnie Blackburn
and Leofranc Holford-Strevens (Oxford University Press, 1999), pages 696
to 707. Helmer Aslaksen's "The Mathematics of the Chinese Calendar",
L<http://www.math.nus.edu.sg/aslaksen/calendar/chinese.shtml>, is a good
place to start.

=head1 SEE ALSO

L<DateTime::Calendar::Chinese>, for dates in the Chinese calendar.

My other date modules are listed at L<https://dates.rcbowen.com/>.

The source is at L<https://github.com/rbowen/date-chinese>. Bugs and
suggestions: L<https://github.com/rbowen/date-chinese/issues>. The
DateTime project's mailing list, datetime@perl.org, is a good place to
ask about calendars in general
(L<https://lists.perl.org/list/datetime.html>).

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
