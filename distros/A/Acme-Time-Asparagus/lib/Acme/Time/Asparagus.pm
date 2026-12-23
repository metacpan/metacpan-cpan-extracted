package Acme::Time::Asparagus;
use strict;
use warnings;

our $VERSION = '1.29';

BEGIN {
    use Exporter();
    our (@ISA, @EXPORT, $times);
    use Acme::Time::FooClock;
    use Acme::Time::Clock ();

    @ISA       = qw (Exporter Acme::Time::FooClock);
    @EXPORT = qw ( veggietime );
    our @EXPORT_OK = qw ( realtime );

    # The twelve names live in Acme/Time/Clock/asparagus.json. Got your
    # own clock with different veggies? Write a data file. See
    # Acme::Time::Clock.
    $times = Acme::Time::Clock->new('asparagus')->hours;
}

# Documentation {{{

=head1 NAME

Acme::Time::Asparagus - Time on the vegetable clock

=head1 SYNOPSIS

  use Acme::Time::Asparagus qw(veggietime realtime);

  print veggietime('12:40'), "\n";   # Onion before Tomato
  print veggietime('2:53'), "\n";    # Red Pepper before Carrot
  print veggietime('7:45'), "\n";    # Corn before Onion
  print veggietime(), "\n";          # the time now

  print realtime('Carrot past Onion'), "\n";   # 8:15

  # In version 1.04, you could ask for a particular language, which
  # seemed like a good idea at the time, but was very restricting
  print veggietime('5:07', 'en_GB');
  # Note that this will generate a warning. So you probably don't want
  # to do this. But I didn't want to screw people up too badly.

=head1 DESCRIPTION

"And now it's time for silly songs with Larry."

Figures out time on the vegetable clock. See
http://www.DrBacchus.com/images/clock.jpg  See also the README for a URL
for a Sushi clock.

The clock has twelve vegetables where the numbers would be. The hour is
the vegetable at that number: Tomato is one o'clock, Cabbage is twelve.
Minutes are the same twelve vegetables, five minutes apiece, so Carrot
is fifteen minutes. The time is rounded to the nearest five minutes.
Up to half past, you get "Carrot past Onion". After half past, you get
"Corn before Onion". On the hour you get the hour vegetable alone.

The clock has a twelve-hour face. Midnight and noon are both Cabbage.

The other clocks in this distribution use the same rules with other
things on the face:

=over 4

=item L<Acme::Time::Aubergine>

The vegetable clock in British English.

=item L<Acme::Time::DimSum>

A dim sum clock.

=item L<Acme::Time::Donut>

A donut clock.

=item The sushi clock

The original sushi clock, from sushiclock.com. It has no module of its
own. Use it through L<Acme::Time::Clock>, or C<veggietime -c sushi>.

=item L<Acme::Time::Clock>

Reads every clock from its data file. To make a clock of your own, write
a data file. See L<Acme::Time::Clock/THE CLOCK FILE>.

=item L<Acme::Time::FooClock>

The code behind all of them.

=back

The F<veggietime> command (in F<bin/>) does the same from the shell.

=head1 FUNCTIONS

=head2 veggietime

    print veggietime('5:17');
    print veggietime;          # defaults to current time

Returns the veggie time equivalent of a time expressed in the format
hh:mm. The hour is 0 to 24 (24:00 is allowed, later than that is not),
the minute is 0 to 59. Seconds (hh:mm:ss) are accepted and ignored.
Leading and trailing spaces are ignored. Will round to the nearest
vegetable: 12:58 is Tomato, 12:57 is Red Pepper before Tomato.

With no argument, or an undefined one, it uses the current local time.
Exported by default.

The optional second argument is a language and is deprecated. Any true
value prints a warning and hands the work to L<Acme::Time::Aubergine>.

=head2 realtime

    print realtime('Carrot past Onion');   # 8:15
    print realtime('Cabbage');             # 12:00

Turns the vegetable phrase back into a time, written h:mm on a twelve-hour
face, so 8:15 could be morning or evening. Capital letters and extra
spaces do not matter. Not exported unless you ask for it. Going from time
to vegetable and back lands on the nearest five minutes.

=head1 ERRORS

Both functions C<croak>. The message names the bad value and the line of
your code that called us.

=over 4

=item Cannot understand time '%s'; use the form hh:mm

The argument is not like C<5:17>. This includes C<5> (no minutes), the
empty string, and negative numbers.

=item Hour '%s' is out of range (0 to 24)

=item Minute '%s' is out of range (0 to 59)

=item Time '%s' is past 24:00

=item Cannot understand '%s' as a time on this clock

C<realtime> was given something that is not a vegetable, or not a vegetable
phrase.

=item '%s' is not a time on this clock: use 'before' after the half hour

=item '%s' is not a time on this clock: use 'past' up to the half hour

8:45 is "Corn before Corn", not "Corn past Onion".

=back

=head1 BUGS/ToDo

I suppose one could consider the very existence of this module to be a
bug. Also, I have never been quite sure if that thing was a brussels
sprout or a cauliflower.

The language argument to C<veggietime> should go away one day.

=head1 SUPPORT

You're kidding, right? Stop being so silly!

If you must, the bug tracker is at
L<https://github.com/rbowen/acme-time-asparagus/issues>.

=head1 SEE ALSO

L<Acme::Time::Clock>, L<Acme::Time::FooClock>, L<Acme::Time::Aubergine>,
L<Acme::Time::DimSum>, L<Acme::Time::Donut>, L<http://www.sushiclock.com/>

=head1 AUTHOR

	Rich 'DrBacchus' Bowen
	CPAN ID: RBOW
	rich@DrBacchus.com
    http://www.DrBacchus.com/

Kudos to Kate L Pugh for submitting a patch, and demonstrating that
there are other people in the world as silly as I am. That stuff has now
been moved out into Acme::Time::Aubergine.

See also C<Acme::Time::FooClock> for more information.

=head1 LICENSE

Copyright 2002-2026 Rich Bowen.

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

# sub veggietime {{{

sub veggietime {
    
    # Warn folks that are trying to use the language argument
    if ($_[1]) {
        warn "\nWarning: Language argument is deprecated. You probably want to use Acme::Time::Aubergine\n";
        require Acme::Time::Aubergine;
        return Acme::Time::Aubergine::veggietime($_[0]);
    }
    return Acme::Time::FooClock::time(shift);
} # }}}

# sub realtime {{{

sub realtime {
    return Acme::Time::FooClock::untime(shift);
}    # }}}

"Look. It's a cebu!";
