package Acme::Time::Aubergine;
use strict;
use warnings;

our $VERSION = '1.23';

BEGIN {
    use Exporter();
    our (@ISA, @EXPORT, $times);
    use Acme::Time::FooClock;
    @ISA       = qw (Exporter);
    @EXPORT = qw ( veggietime );
    our @EXPORT_OK = qw ( realtime );

    $times = [
        'Tomato',       'Aubergine',      'Carrot',     'Garlic',
        'Spring Onion', 'Pumpkin',        'Asparagus',  'Onion',
        'Sweetcorn',    'Brussel Sprout', 'Red Pepper', 'Cabbage',
    ];
}

=head1 NAME

Acme::Time::Aubergine - Vegetable clock, in the King's English. Or is it
the Queen?

=head1 SYNOPSIS

    use Acme::Time::Aubergine qw(veggietime realtime);
    print veggietime("5:38"), "\n";           # Onion before Pumpkin
    print realtime("Onion before Pumpkin"), "\n";   # 5:40 (rounded to five minutes)

See Acme::Time::Asparagus and Acme::Time::FooClock for more details.

=head1 DESCRIPTION

The vegetable clock with British names: Aubergine for Eggplant, Spring Onion
for Green Onion, Sweetcorn for Corn and Brussel Sprout for Brussels Sprout.

The rules are the same as for L<Acme::Time::Asparagus>: the time is
rounded to the nearest five minutes, midnight and noon are both the
twelfth thing, and bad input croaks.

=head1 FUNCTIONS

=head2 veggietime

    print veggietime('5:17');
    print veggietime;            # defaults to current time

Takes a time in the form hh:mm (hour 0 to 24) and returns the phrase for
it. With no argument it uses the current local time. Exported by default.

=head2 realtime

    print realtime('Onion before Pumpkin');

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

# sub veggietime {{{

sub veggietime {
    return Acme::Time::FooClock::time(shift);
}    # }}}

# sub realtime {{{

sub realtime {
    return Acme::Time::FooClock::untime(shift);
}    # }}}

1;
