package System::InvAndConf::Power;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use parent qw(System::InvAndConf::Area);

=head1 NAME

System::InvAndConf::Power - the UPSes the host is protected by, for Linux and FreeBSD

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# The inventory sections this area gives, by name, see
# System::InvAndConf/Sections.
our %SECTIONS = (
	ups => {
		path   => 'power.ups',
		find   => ['server'],
		fields => {
			software    => 'text',
			name        => 'text',
			mode        => 'text',
			server      => 'text',
			driver      => 'text',
			port        => 'text',
			description => 'text',
			role        => 'text',
			shutdown    => 'boolean',
			running     => 'boolean',
		},
		key => [qw(software name server)],
		max => 64,
	},
);

# The parts of the area, each a key of its tree, with the module that
# collects it, in the order they are collected.
our @PARTS = ( { key => 'ups', module => 'System::InvAndConf::Power::Inventory::UPS' }, );

=head1 SYNOPSIS

    use System::InvAndConf::Power;

    my $power = System::InvAndConf::Power->collect;
    # { ups => [ { software => 'nut', name => 'rack1', mode => 'standalone', shutdown => 1, ... } ] }

=head1 DESCRIPTION

The entry point of the power area, C<power> in the report of
L<System::InvAndConf/collect>. Reads how the host is set up to ride out
a power cut. Battery charge, load, and the like are left to monitoring.

The parts are...

- ups :: L<System::InvAndConf::Power::Inventory::UPS>, the UPSes NUT or
apcupsd watch, and if they shut the host down.

=head1 METHODS

=head2 collect

Inherited from L<System::InvAndConf::Area/collect>, which collects the
parts and returns the area's tree. It takes such options as C<want>
and C<os>.

    my $power = System::InvAndConf::Power->collect( want => ['power.ups'] );
    # { ups => [] }

=cut

1;
