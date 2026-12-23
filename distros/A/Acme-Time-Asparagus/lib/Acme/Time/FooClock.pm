package Acme::Time::FooClock;
use strict;
use warnings;

our $VERSION = '1.27';

BEGIN {
}

# Documentation {{{

=head1 NAME

Acme::Time::FooClock - Base class for picture clocks

=head1 SYNOPSIS

Used for making arbitrary picture-clock classes.

 package Acme::Time::MyClock;
 use Acme::Time::FooClock;
 use Exporter;
 our @ISA    = qw(Exporter);
 our @EXPORT = qw(footime);
 our $times  = [
        'Tomato',      'Eggplant',       'Carrot',     'Garlic',
        'Green Onion', 'Pumpkin',        'Asparagus',  'Onion',
        'Corn',        'Brussels Sprout', 'Red Pepper', 'Cabbage',
    ];

 sub footime {
     return Acme::Time::FooClock::time(shift);
 }

 sub realtime {
     return Acme::Time::FooClock::untime(shift);
 }

 1;

Then, elsewhere:

 use Acme::Time::MyClock;
 print footime('7:45');    # Corn before Onion

=head1 DESCRIPTION

"And now it's time for silly songs with Larry."

Figures out time on the vegetable clock. See
http://DrBacchus.com/images/clock.jpg

This module holds the code for L<Acme::Time::Asparagus>,
L<Acme::Time::Aubergine>, L<Acme::Time::DimSum> and L<Acme::Time::Donut>.
A clock module only has to provide a package variable C<$times>: a list
reference with twelve names, from the thing at one o'clock to the thing
at twelve o'clock. The functions below find that list in the package that
called them. Do not pass the list in. If the package has no C<$times>
list of exactly twelve things, they croak.

=head1 FUNCTIONS

=head2 Acme::Time::FooClock::time

    print Acme::Time::FooClock::time('5:17');
    print Acme::Time::FooClock::time;          # defaults to current time

Returns the veggie time equivalent of a time expressed in the format
hh:mm. Will round to the nearest five minutes. The hour may be 0 to 24
and the minute 0 to 59; C<hh:mm:ss> is accepted and the seconds are
ignored. With no argument (or undef) the current local time is used.
Bad input croaks. See L<Acme::Time::Asparagus/ERRORS>.

Up to half past the answer reads "Carrot past Onion". After that it reads
"Corn before Onion". On the hour it is the name of the hour alone. Noon,
midnight and 24:00 are all the twelfth name.

=head2 Acme::Time::FooClock::untime

    print Acme::Time::FooClock::untime('Carrot past Onion');   # 8:15

The reverse of C<time>. It returns C<h:mm> on a twelve-hour face. Capital
letters and extra spaces do not matter. A phrase that the clock would not
say ("Corn past Onion", "Carrot before Onion") croaks, and so does anything
that is not made of names from the list.

=head1 BUGS/ToDo

I suppose one could consider the very existence of this module to be a
bug. Also, I have never been quite sure if that thing was a brussel
sprout or a cauliflower.

For years this section said I should make it easier to add other
clocks, to make the module more useful to the sushi crowd. That is done:
a new clock is now just a data file. See L<Acme::Time::Clock>. You can
still write a module the way the SYNOPSIS shows, and it will keep
working.

=head1 SUPPORT

You're kidding, right? Stop being so silly!

=head1 SEE ALSO

L<Acme::Time::Asparagus>, L<Acme::Time::Clock>

=head1 AUTHOR

	Rich 'DrBacchus' Bowen
	CPAN ID: RBOW
	rbowen@rcbowen.com
    http://www.DrBacchus.com/

Kudos to Kate L Pugh for submitting a patch, and demonstrating that
there are other people in the world as silly as I am.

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

# sub time {{{

use Carp ();

# Errors should point at the code that called a clock, not at this module.
our @CARP_NOT = qw(
    Acme::Time::Asparagus Acme::Time::Aubergine
    Acme::Time::DimSum Acme::Time::Donut
    Acme::Time::Clock
);

# Find the list of twelve things for the module that called us.
sub _times_for {
    my $class = shift;
    my $times;
    {
        no strict 'refs';
        $times = ${ $class . '::times' };
    }
    Carp::croak("$class has no \$times list of twelve things")
        unless ref $times eq 'ARRAY' && @$times == 12;
    return $times;
}

# Turn 'H:MM' (or 'H:MM:SS') into hour and minute, or croak.
sub _parse {
    my $time = shift;
    Carp::croak('Time must be in the form hh:mm, not a reference')
        if ref $time;
    my ( $h, $m ) = $time =~ /^\s*(\d{1,2}):(\d{1,2})(?::(\d{1,2}))?\s*$/
        or Carp::croak("Cannot understand time '$time'; use the form hh:mm");
    Carp::croak("Hour '$h' is out of range (0 to 24)") if $h > 24;
    Carp::croak("Minute '$m' is out of range (0 to 59)") if $m > 59;
    Carp::croak("Time '$time' is past 24:00") if $h == 24 && $m > 0;
    return ( $h, $m );
}

sub time {
    my $time  = shift;
    return _phrase( _times_for( scalar caller() ), $time );
}

# The phrase for a time, given the twelve names. Acme::Time::Clock calls
# this with the hours from a data file.
sub _phrase {
    my ( $times, $time ) = @_;

    my ( $h, $m );

    if ( defined $time ) {
        ( $h, $m ) = _parse($time);
    }
    else {
        my @t = localtime;
        $h = $t[2];
        $m = $t[1];
    }

    # o/~ We are the pirates who don't do anything o/~
    # Round to the nearest five minutes. 58 minutes past rounds up to
    # the next hour.
    my $v = int( ( $m + 2 ) / 5 );
    if ( $v == 12 ) {
        $v = 0;
        $h += 1;
    }

    # 0 and 24 are twelve o'clock
    $h = $h % 12 || 12;

    if ( $v == 0 ) {
        return $times->[ $h - 1 ];
    }
    elsif ( $v > 6 ) {    # Won't you join me in my irritating little song?
        $h = $h % 12 + 1;
        return $times->[ $v - 1 ] . ' before ' . $times->[ $h - 1 ];
    }
    else {                # It would be an honor!
        return $times->[ $v - 1 ] . ' past ' . $times->[ $h - 1 ];
    }
}    # }}}

# sub untime {{{

# The other direction: 'Carrot past Onion' becomes '8:15'. The answer
# is on a twelve-hour face, so there is no telling morning from evening.
sub untime {
    my $phrase = shift;
    return _time_of( _times_for( scalar caller() ), $phrase );
}

# The time for a phrase, given the twelve names.
sub _time_of {
    my ( $times, $phrase ) = @_;

    Carp::croak('A vegetable phrase is required')
        unless defined $phrase && !ref $phrase;

    my %index;
    @index{ map { lc } @$times } = ( 0 .. $#$times );
    my $name = join '|',
        map { quotemeta } sort { length $b <=> length $a } map { lc } @$times;

    ( my $text = lc $phrase ) =~ s/^\s+|\s+$//g;
    $text =~ s/\s+/ /g;
    $text =~ /^($name)(?: (past|before) ($name))?$/
        or Carp::croak("Cannot understand '$phrase' as a time on this clock");
    my ( $first, $how, $second ) = ( $1, $2, $3 );

    # Alone, a name is that hour on the dot.
    return sprintf( '%d:00', $index{$first} + 1 ) unless $how;

    my $minutes = 5 * ( $index{$first} + 1 );
    my $hour    = $index{$second} + 1;
    if ( $how eq 'past' ) {
        Carp::croak("'$phrase' is not a time on this clock: use 'before' after the half hour")
            if $minutes > 30;
    }
    else {
        Carp::croak("'$phrase' is not a time on this clock: use 'past' up to the half hour")
            if $minutes <= 30;
        $hour = $hour == 1 ? 12 : $hour - 1;
    }
    return sprintf( '%d:%02d', $hour, $minutes );
}    # }}}

"Look. It's a cebu!";
