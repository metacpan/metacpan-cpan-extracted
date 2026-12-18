package Acme::Time::DimSum;
use strict;
use warnings;

our $VERSION = '1.23';

BEGIN {
    use Exporter();
    our (@ISA, @EXPORT, $times);
    use Acme::Time::FooClock;
    @ISA       = qw (Exporter);
    @EXPORT = qw ( sushitime );
    our @EXPORT_OK = qw ( realtime );

    $times = [
        'Potsticker',          'Perl Ball',
        'Custard Tart',        'Crab Craw',
        'Stuffed Bell Pepper', 'Spring Roll',
        'Shrimp Dumpling',     'Fried Won Ton',
        'Sui Mai',             'Fortune Cookie',
        'Fried Taro',          'Pork Bun'
    ];
}

=head1 NAME

Acme::Time::DimSum - DimSum Time!

=head1 SYNOPSIS

    use Acme::Time::DimSum qw(sushitime realtime);
    print sushitime("5:38"), "\n";           # Fried Won Ton before Spring Roll
    print realtime("Fried Won Ton before Spring Roll"), "\n";   # 5:40 (rounded to five minutes)

See Acme::Time::Asparagus and Acme::Time::FooClock for more details.

Buy your dimsum clock at http://www.sushiclock.com/dimsum.html

=head1 DESCRIPTION

A clock with dim sum where the numbers would be. Potsticker is one o'clock
and Pork Bun is twelve.

The rules are the same as for L<Acme::Time::Asparagus>: the time is
rounded to the nearest five minutes, midnight and noon are both the
twelfth thing, and bad input croaks.

=head1 FUNCTIONS

=head2 sushitime

    print sushitime('5:17');
    print sushitime;            # defaults to current time

Takes a time in the form hh:mm (hour 0 to 24) and returns the phrase for
it. With no argument it uses the current local time. Exported by default.

=head2 realtime

    print realtime('Fried Won Ton before Spring Roll');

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

# sub sushitime {{{

sub sushitime {
    return Acme::Time::FooClock::time(shift);
}    # }}}

# sub realtime {{{

sub realtime {
    return Acme::Time::FooClock::untime(shift);
}    # }}}

'domo arigato';
