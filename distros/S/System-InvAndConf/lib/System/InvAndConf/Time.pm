package System::InvAndConf::Time;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use parent qw(System::InvAndConf::Area);

=head1 NAME

System::InvAndConf::Time - the timezone, and the NTP daemon in use, its servers, and if it is in sync, for Linux and FreeBSD

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# Its config units, see System::InvAndConf/Extending.
our %AREA = ( configs => [ { key => 'time', module => 'System::InvAndConf::Time::Config' } ] );

# The inventory sections this area gives, by name, see
# System::InvAndConf/Sections.
our %SECTIONS = (
	time => {
		transient => 1,
		path      => 'time.summary',
		fields    => {
			timezone  => 'text',
			rtc_local => 'boolean',
			daemon    => 'text',
			running   => 'boolean',
			enabled   => 'boolean',
			synced    => 'boolean',
			stratum   => 'bigint',
			reference => 'text',
			others    => 'list',
		},
		# There is only ever the one.
		key => [],
		max => 1,
	},
	time_servers => {
		transient => 1,
		path      => 'time.sync.servers',
		fields    => {
			name       => 'text',
			kind       => 'text',
			configured => 'boolean',
			in_use     => 'boolean',
			selected   => 'boolean',
		},
		key => ['name'],
		max => 256,
	},
);

# The parts of the area, each a key of its tree, with the module and
# method that collects it, in the order they are collected.
our @PARTS = (
	{ key => 'zone',    module => 'System::InvAndConf::Time::Inventory::Zone' },
	{ key => 'sync',    module => 'System::InvAndConf::Time::Inventory::Sync' },
	{ key => 'summary', module => 'System::InvAndConf::Time', method => 'summary' },
);

=head1 SYNOPSIS

    use System::InvAndConf::Time;

    my $time = System::InvAndConf::Time->collect;
    # { zone => { timezone => 'America/Chicago', rtc_local => 0 },
    #   sync => { daemon => 'chrony', running => 1, enabled => 1, synced => 1, stratum => 2, ... } }

=head1 DESCRIPTION

The entry point of the time area, C<time> in the report of
L<System::InvAndConf/collect>. Reads how the host keeps time, for an
inventory. What changes from one moment to the next, such as offsets,
jitter, and reach, is left out, as that is for monitoring. Setting it up
is L<System::InvAndConf::Time::Config>.

The parts are...

- zone :: L<System::InvAndConf::Time::Inventory::Zone>, the timezone,
and if the hardware clock keeps local time.

- sync :: L<System::InvAndConf::Time::Inventory::Sync>, which of chrony,
ntpd, ntpsec, OpenNTPD, and systemd-timesyncd is in use, its servers,
and if it is in sync. Skipped if the services can not be checked.

- summary :: L</summary>, how the host keeps time as one row, from the
two before it. Skipped if the zone was.

=head1 METHODS

=head2 collect

Inherited from L<System::InvAndConf::Area/collect>.
Collects the parts and returns the area's tree, a hash ref with a key
for each part collected, holding what its module gives. Takes the
options of L<System::InvAndConf::Area/collect_parts>, such as C<want>
and C<os>, and C<init>, the init system, for C<sync> to check the time
daemons with, see L<System::InvAndConf::Services/backend>. Default ::
found. A part that could not be collected is left out and its path put
in C<skipped> of C<collected>, if given.

    my $time = System::InvAndConf::Time->collect( want => ['time.zone'] );
    # { zone => { timezone => 'America/Chicago', rtc_local => 0 } }

=cut

=head2 summary

Returns how the host keeps time as the one row of an inventory, as
C<time.summary> of the report, from the parts collected before it, a
hash ref of what C<time.zone> gives and what C<time.sync> does, less its
C<servers>.

Takes C<collected>, the report so far. Without C<time.zone> in it, dies
with the error that was skipped for, or returns undef if there was none,
see L<System::InvAndConf::Area/needed>. Without C<time.sync>, as when
the services can not be checked, the row still has the timezone, with
C<daemon>, C<running>, C<enabled>, C<synced>, C<stratum>, and
C<reference> undef, and C<error> of its C<raw> saying why.

    my $summary = System::InvAndConf::Time->summary( collected => $report );
    # { timezone => 'America/Chicago', rtc_local => 0, daemon => 'chrony', running => 1, enabled => 1,
    #   synced => 1, stratum => 2, reference => 'ntp1.example.com', others => [], raw => { ... } }

=cut

sub summary {
	my ( $class, %opts ) = @_;

	my $zone = System::InvAndConf::Area::needed( $opts{collected}, 'time.zone' ) // return undef;
	my $sync = System::InvAndConf::Area::found( $opts{collected}, 'time.sync' );
	if ( !defined($sync) ) {
		$sync = {
			daemon    => undef,
			running   => undef,
			enabled   => undef,
			synced    => undef,
			stratum   => undef,
			reference => undef,
			raw       => {
				reference_address => undef,
				version           => undef,
				sources           => [],
				error             => $opts{collected}{errors}{'time.sync'},
			},
		};
	} ## end if ( !defined($sync) )

	my %summary = ( %{$zone}, %{$sync} );
	# a section of their own
	delete( $summary{servers} );

	return \%summary;
} ## end sub summary

1;
