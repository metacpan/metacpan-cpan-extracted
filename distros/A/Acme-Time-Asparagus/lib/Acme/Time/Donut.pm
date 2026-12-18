package Acme::Time::Donut;
use strict;
use warnings;

our $VERSION = '1.23';

BEGIN {
    use Exporter();
    our (@ISA, @EXPORT, $times);
    use Acme::Time::FooClock;

    @ISA     = qw( Exporter );
    @EXPORT = qw ( donuttime );
    our @EXPORT_OK = qw ( realtime );

    $times = [
        'Glazed Donut', 'Chocolate Bar', 'Cinnamon Roll', 'Cheese & Strawberry Danish',
        'Glazed Twist', 'Powdered Sugar Donut', 'Bear Claw', 'Blueberry Muffin',
        'Maple Donut', 'Chocolate Donut w/Peanuts', 'Plain Old Fashioned', 'Apple Turnover'
    ];
}

=head1 NAME

Acme::Time::Donut - Donut time!!

=head1 SYNOPSIS

    use Acme::Time::Donut qw(donuttime realtime);
    print donuttime("5:38"), "\n";           # Blueberry Muffin before Powdered Sugar Donut
    print realtime("Blueberry Muffin before Powdered Sugar Donut"), "\n";   # 5:40 (rounded to five minutes)

See Acme::Time::Asparagus and Acme::Time::FooClock for more details.

Buy your donut clock at http://www.sushiclock.com/donut.html

=head1 DESCRIPTION

A clock with donuts and other pastry where the numbers would be. Glazed Donut
is one o'clock and Apple Turnover is twelve.

The rules are the same as for L<Acme::Time::Asparagus>: the time is
rounded to the nearest five minutes, midnight and noon are both the
twelfth thing, and bad input croaks.

=head1 FUNCTIONS

=head2 donuttime

    print donuttime('5:17');
    print donuttime;            # defaults to current time

Takes a time in the form hh:mm (hour 0 to 24) and returns the phrase for
it. With no argument it uses the current local time. Exported by default.

=head2 realtime

    print realtime('Blueberry Muffin before Powdered Sugar Donut');

Takes a phrase from this clock and returns the time, as h:mm on a
twelve-hour face. Exported on request.

=head1 ERRORS

See L<Acme::Time::Asparagus/ERRORS>.

=head1 SEE ALSO

L<Acme::Time::Asparagus>, L<Acme::Time::FooClock>

=head1 AUTHOR

Rich 'DrBacchus' Bowen, CPAN ID RBOW, rbowen@rcbowen.com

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

# sub donuttime {{{

sub donuttime {
    return Acme::Time::FooClock::time(shift);
}    # }}}

# sub realtime {{{

sub realtime {
    return Acme::Time::FooClock::untime(shift);
}    # }}}

'mmmm, donuts';
