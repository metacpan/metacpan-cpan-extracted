package Monitoring::Sneck::DangerNoodle::Agent::Inventory;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English       qw(-no_match_vars);
use POSIX         ();
use JSON          ();
use Digest::SHA   qw(sha256_hex);
use Sys::Hostname qw(hostname);
use System::InvAndConf;
use System::InvAndConf::Area                     qw();
use System::Tasks::UnitConfig                    qw();
use Monitoring::Sneck::DangerNoodle::Agent::Text ();

=head1 NAME

Monitoring::Sneck::DangerNoodle::Agent::Inventory - the inventory report sent to DangerNoodle

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# The paths of the System::InvAndConf report collected inside OSLVMs too
# unless oslvms of collect says otherwise, see System::InvAndConf/OSLVMs:
# their packages, with what runs them, their fstabs, and their locales.
# The rest, such as their users and services, is a command run in each
# for every part, so is left to be asked for.
our @OSLVMS = qw(packages storage.mounts locale);

=head1 SYNOPSIS

    use Monitoring::Sneck::DangerNoodle::Agent::Inventory;

    my $report = Monitoring::Sneck::DangerNoodle::Agent::Inventory::collect();

=head1 DESCRIPTION

Collects the host's inventory with one L<System::InvAndConf/collect>,
of every area installed, less the paths it is told to leave out, and
lays that tree out as the report described in
L<Monitoring::Sneck::DangerNoodle::Inventory>, format version 1. A
section goes across as is, from the C<path> it gives, see
L</as_is_sections>, as do its rows inside OSLVMs, see L</add_oslvms>,
so a part added to System::InvAndConf needs no change here. Only the
agent's own state is added by the
C<Monitoring::Sneck::DangerNoodle::Agent::Inventory::*> modules, such as
L<Monitoring::Sneck::DangerNoodle::Agent::Inventory::Trust>.

C<config_units> lists the config units it can set up, see
L<System::Tasks::UnitConfig/units>, so the
server knows the job types of those from other distros.

A section whose source is missing or fails is listed in C<skipped>, with
the error, if any, in C<errors> in the system raw hash, so existing rows
for it are left alone instead of being marked removed.

Should be run as root, as DMI serials and USB descriptors are usually
only readable by root.

=head1 FUNCTIONS

=head2 collect

Returns the report hash ref for the current OS. Dies on a unsupported
OS.

- skip :: Array ref of the paths of System::InvAndConf not to collect,
on the host or inside OSLVMs, such as C<host.fru>, C<network.arp>, or
C<packages>, see L<System::InvAndConf/collect>. Each section there is
then listed in C<skipped>, so what the server has for it is left alone.
Default :: none

- oslvms :: Array ref of the paths to also collect inside jails and
containers, see L<System::InvAndConf/OSLVMs>, such as C<users> or
C<network.listening>, or empty for none. Default :: C<@OSLVMS>,
C<packages>, C<storage.mounts>, and C<locale>

- options :: Hash ref of areas to hash refs of their options, those of a
part under its key, given to L<System::InvAndConf/collect> for the host
and inside OSLVMs alike, such as
C<< { storage => { zfs => { ignore => ['zroot/iocage/**'] } } } >>. Each
area's docs say what it takes. They go over what the agent asks itself:
the inherited properties of ZFS datasets, the Wi-Fi networks around
being scanned for, and for the host, C<base_dir> and the Trivy settings
below for packages, and the CMDB's services var for the vars of
services. Default :: none

- areas :: If false, the areas of other distros are not looked for, see
L<System::InvAndConf/register_installed>, and those already registered
are left out. Default :: 1

- unit_drift :: If false, the drift of the config units of areas from
other distros is not worked out, see L</add_unit_drift>. Default :: 1

- ssh_host_keys :: If false, the SSH host key fingerprints are left out
of C<system>, see
L<Monitoring::Sneck::DangerNoodle::Agent::Inventory::SSHHostKeys>. Default :: 1

- file_paths :: The agent's C<file_paths>, the files under which are
reported as C<managed_files>, see
L<Monitoring::Sneck::DangerNoodle::Agent::Inventory::ManagedFiles>.
With none, C<managed_files> is skipped. Default :: none

- trust :: If false, the keys the agent trusts and its settings are
skipped, see L<Monitoring::Sneck::DangerNoodle::Agent::Inventory::Trust>.
Default :: 1

- allowed_signers, keyring, trust_settings :: For trust, see
L<Monitoring::Sneck::DangerNoodle::Agent::Inventory::Trust/add>, as its
C<allowed_signers>, C<keyring>, and C<settings>.

- cmdb_dir :: Where cmdb_push tasks keep the CMDB config, see
L<Monitoring::Sneck::DangerNoodle::Agent::CMDB>. Its C<services> var
says which vars outside a service's own it sets, through C<any_var>, so
those are reported too, see L<System::InvAndConf::Services/rows>.
Default :: none, so those are not

- base_dir :: The agent's base dir, given to the packages area as
C<state_dir>, where Trivy keeps its last results, the host's and its
OSLVMs'. It must exist and be writable. Only Trivy uses it, and without
it Trivy is not used, see
L<System::InvAndConf::Packages::Inventory::Security::scanners::Trivy>.

- vuln_unfixed :: If true, Debian and Arch count vulnerabilities without
a fix out too.

- trivy_os :: If true, Trivy checks the host's OS packages too, merged
with the native tool by CVE.

- trivy, trivy_interval, trivy_timeout, trivy_skip_dirs, trivy_server,
trivy_db_repository :: For Trivy, for the host and its OSLVMs, given as
its C<enabled>, and the rest without C<trivy_>, see
L<System::InvAndConf::Packages::Inventory::Security::scanners::Trivy/Options>.

    my $report = collect( skip => [ 'host.fru', 'network.arp' ], oslvms => [ @OSLVMS, 'users' ] );

=cut

sub collect {
	my (%opts) = @_;

	# System::InvAndConf works in bytes, so what it is given is turned to
	# them, and the report it makes back to text at the end.
	%opts = %{ Monitoring::Sneck::DangerNoodle::Agent::Text::to_bytes( \%opts ) };

	my @skip = @{ $opts{skip} // [] };
	if ( $opts{areas} // 1 ) {
		System::InvAndConf->register_installed;
	} else {
		# those already registered are left out too
		push( @skip, map { $_->{key} } grep { $_->{registered} } @{ System::InvAndConf->areas } );
	}
	my $skip   = \@skip;
	my $oslvms = $opts{oslvms} // \@OSLVMS;
	my $given  = ref( $opts{options} ) eq 'HASH' ? $opts{options} : {};

	# What the agent asks of the areas itself, what is given going over it.
	my %trivy = ( enabled => $opts{trivy} );
	$trivy{$_} = $opts{ 'trivy_' . $_ } foreach qw(interval timeout skip_dirs server db_repository);
	my $cmdb = {};
	if ( defined( $opts{cmdb_dir} ) ) {
		require Monitoring::Sneck::DangerNoodle::Agent::CMDB;
		$cmdb = Monitoring::Sneck::DangerNoodle::Agent::Text::to_bytes(
			Monitoring::Sneck::DangerNoodle::Agent::CMDB::vars( $opts{cmdb_dir} ) // {} );
	}
	my %asked = (
		storage  => { zfs      => { inherited => 1 } },
		network  => { wireless => { seen      => 1 } },
		packages => {
			state_dir  => $opts{base_dir},
			unfixed    => $opts{vuln_unfixed},
			scanner_os => $opts{trivy_os},
			trivy      => \%trivy,
		},
		# only the host's, as the CMDB's services var is
		services => { vars_config => ref( $cmdb->{services} ) eq 'HASH' ? $cmdb->{services} : undef },
	);

	my $inventory = System::InvAndConf->collect(
		%{ merge_options( \%asked, $given ) },
		skip   => $skip,
		oslvms => $oslvms,
		oslvm  => $given,
	);
	my $report = report( $inventory, $skip );
	add_oslvms( $report, $inventory, $oslvms, $skip );
	# the areas of other distros that say what of them is reported
	add_areas( $report, $inventory, $skip );
	# the units this agent can set up, so the server knows the job types
	# of those from other distros
	$report->{config_units} = [ map { { unit => $_->{unit}, job_type => $_->{job_type}, module => $_->{module} } }
			@{ System::Tasks::UnitConfig::units() } ];
	if ( $opts{unit_drift} // 1 ) {
		add_unit_drift( $report, cmdb_dir => $opts{cmdb_dir} );
	} else {
		push( @{ $report->{skipped} }, 'unit_drift' );
	}

	if ( $opts{ssh_host_keys} // 1 ) {
		require Monitoring::Sneck::DangerNoodle::Agent::Inventory::SSHHostKeys;
		Monitoring::Sneck::DangerNoodle::Agent::Inventory::SSHHostKeys::add($report);
	}

	require Monitoring::Sneck::DangerNoodle::Agent::Inventory::ManagedFiles;
	Monitoring::Sneck::DangerNoodle::Agent::Inventory::ManagedFiles::add( $report, file_paths => $opts{file_paths} );

	if ( $opts{trust} // 1 ) {
		require Monitoring::Sneck::DangerNoodle::Agent::Inventory::Trust;
		Monitoring::Sneck::DangerNoodle::Agent::Inventory::Trust::add(
			$report,
			allowed_signers => $opts{allowed_signers},
			keyring         => $opts{keyring},
			settings        => $opts{trust_settings},
			versions        => System::InvAndConf->versions,
		);
	} else {
		push( @{ $report->{skipped} }, 'trust_keys', 'agent_settings' );
	}

	return Monitoring::Sneck::DangerNoodle::Agent::Text::to_text($report);
} ## end sub collect

=head2 merge_options

Returns one hash ref of options laid over another, for L</collect>,
without changing either. A hash ref under a key of both is merged the
same way, so the options of a part are added to, not replaced. Anything
else under a key of both is that of the one laid over.

- under :: Hash ref of the options to start from.

- over :: Hash ref of the options laid over them.

    merge_options( { storage => { zfs => { inherited => 1 } } }, { storage => { zfs => { ignore => ['zroot/tmp'] } } } );
    # { storage => { zfs => { inherited => 1, ignore => ['zroot/tmp'] } } }

=cut

sub merge_options {
	my ( $under, $over ) = @_;

	my %merged = %{$under};
	foreach my $key ( keys( %{$over} ) ) {
		my $both_hashes = ref( $merged{$key} ) eq 'HASH' && ref( $over->{$key} ) eq 'HASH';
		$merged{$key} = $both_hashes ? merge_options( $merged{$key}, $over->{$key} ) : $over->{$key};
	}

	return \%merged;
} ## end sub merge_options

=head2 report

Lays out the tree from L<System::InvAndConf/collect> as a report,
without what the C<Monitoring::Sneck::DangerNoodle::Agent::Inventory::*>
modules add. The rows of the sections with a C<path>, see
L<System::InvAndConf/Sections>, go to their sections as is, see
L</as_is_sections>, a hash there being the one row. C<system>, a
section of one row a host, is that hash itself, over the basics of
L</new_report>, with what the areas add to it, such as C<cpu_cores> from
C<cpu.totals>, see L<System::InvAndConf/System row>, a path that is not
there leaving its fields undef. A section that is not there, as it was
not collected or could not be, is listed in C<skipped>, with the error,
if any, in C<system.raw.errors> under the first section it was skipped
for, as is what a part that was collected says is wrong with what it
read, C<warnings> of the tree.

A section with C<partial>, see L<System::InvAndConf/Sections>, read from
several places, such as RAID controllers, also has the list of those
not read this time, at C<path> of C<partial>, put in C<partial> of the
report under its name, such as C<< partial => { raid_disks =>
['0000:03:00.0'] } >>, so the server leaves their rows alone. Why each
was not read goes in C<system.raw.errors>, as C<SECTION:VALUE> under the
first section naming the list.

A PCI device passed through to a VM gets C<held_by>, the VM as
C<kind/name>, and a disk in a enclosure slot gets C<enclosure> and
C<slot>, so one row answers which VM has a card or which bay a disk is
in.

- inventory :: The tree.

- skip :: Array ref of the paths left out of it, see L</collect>. A
section whose path is one, or in one, is listed in C<skipped>, even if
the tree has it, as a area without parts is collected whole.
Default :: none

    my $report = report( System::InvAndConf->collect( skip => \@skip ), \@skip );

=cut

sub report {
	my ( $inventory, $skip ) = @_;

	my $report   = new_report();
	my $sections = System::InvAndConf->sections;

	# A part skipped as a whole, such as storage.san, is skipped for each
	# of its sections, but its error is only given once.
	my %error_given;
	# the partial paths whose errors were given, see below
	my %why_given;
	foreach my $section_entry ( @{ as_is_sections() } ) {
		my ( $path, $section ) = @{$section_entry};
		my $rows = System::InvAndConf::Area::found( $inventory, $path );
		$rows = undef if System::InvAndConf::Area::skipped( $skip, $path );
		my $single = $sections->{$section}{single};
		if ( $single && ref($rows) eq 'HASH' ) {
			# the one row, over the basics new_report gave it
			$report->{$section} = { %{ $report->{$section} // {} }, %{$rows} };
			next;
		}
		if ( !$single && ( ref($rows) eq 'ARRAY' || ref($rows) eq 'HASH' ) ) {
			$report->{$section} = ref($rows) eq 'HASH' ? [$rows] : $rows;
			# Where its rows are read from that could not be read this time,
			# such as a RAID controller whose tool is missing, so the server
			# leaves what it has from there alone. Why is given once a path.
			my $partial = $sections->{$section}{partial};
			next if !defined($partial);
			my $unread = System::InvAndConf::Area::found( $inventory, $partial->{path} );
			$unread = [] if ref($unread) ne 'ARRAY';
			$report->{partial}{$section} = [ grep { defined($_) && !ref($_) } @{$unread} ];
			my $why_of = System::InvAndConf::Area::found( $inventory, $partial->{path} . '_errors' );
			next if ref($why_of) ne 'HASH' || $why_given{ $partial->{path} }++;

			foreach my $value ( grep { defined( $why_of->{$_} ) } @{ $report->{partial}{$section} } ) {
				$report->{system}{raw}{errors}{ $section . ':' . $value } = $why_of->{$value};
			}
			next;
		} ## end if ( !$single && ( ref($rows) eq 'ARRAY' ||...))
		# not there, as it was not collected or could not be, so what the
		# server has is left alone either way
		push( @{ $report->{skipped} }, $section );
		my ( $error, $error_path ) = path_error( $inventory, $path );
		next if !defined($error) || $error_given{$error_path}++;
		$report->{system}{raw}{errors}{$section} = $error;
	} ## end foreach my $section_entry ( @{ as_is_sections()...})

	# What a part that was collected says is wrong with what it read, under
	# the first section it gives.
	foreach my $warned_path ( sort( keys( %{ $inventory->{warnings} // {} } ) ) ) {
		my ($warned)
			= grep { $_->[0] eq $warned_path || index( $_->[0], $warned_path . '.' ) == 0 } @{ as_is_sections() };
		next if !defined($warned);
		$report->{system}{raw}{errors}{ $warned->[1] } //= $inventory->{warnings}{$warned_path};
	}

	# What other paths add to a section of one row, such as the CPU totals
	# to system, a path that is not there leaving its fields undef.
	foreach my $section ( grep { $sections->{$_}{from} } sort( keys( %{$sections} ) ) ) {
		foreach my $from ( @{ $sections->{$section}{from} } ) {
			my ( $path, $field_of ) = @{$from};
			my $found = System::InvAndConf::Area::found( $inventory, $path ) // {};
			$found = {} if System::InvAndConf::Area::skipped( $skip, $path );
			foreach my $key ( keys( %{$field_of} ) ) {
				$report->{$section}{ $field_of->{$key} } = $found->{$key};
			}
		}
	} ## end foreach my $section ( grep { $sections->{$_}{from...}})

	# The VM each passed through PCI device is in, and the enclosure slot
	# each disk is in.
	my %held_by;
	foreach my $vm ( @{ $report->{virtual_machines} } ) {
		foreach my $address ( split( /,/, $vm->{pci_devices} // '' ) ) {
			$held_by{$address} = ( $vm->{kind} // 'unknown' ) . '/' . ( $vm->{name} // '' );
		}
	}
	foreach my $device ( @{ $report->{pci_devices} } ) {
		my $vm = $held_by{ $device->{address} // '' };
		$device->{held_by} = $vm if defined($vm);
	}
	my %slot_of;
	foreach my $slot ( @{ $report->{enclosure_slots} } ) {
		$slot_of{ $slot->{device} } = $slot if defined( $slot->{device} );
	}
	foreach my $disk ( @{ $report->{block_devices} } ) {
		my $slot = $slot_of{ $disk->{name} // '' };
		next if !defined($slot);
		$disk->{enclosure} = $slot->{enclosure};
		$disk->{slot}      = $slot->{slot};
	}

	return $report;
} ## end sub report

=head2 as_is_sections

Returns a array ref of the sections of the areas installed that go into
the report as is, each a array ref of the path of its rows in the tree
from L<System::InvAndConf/collect> and the section's name, in the order
the areas and their parts are collected, then by path, so the first of
a area or part skipped as a whole is the first it gives. These are the
sections with a C<path>, see L<System::InvAndConf/Sections>, but those
of areas from other distros, which go under C<areas>, see
L</add_areas>.

    as_is_sections();
    # [ [ 'host.fru', 'fru' ], [ 'host.slots', 'system_slots' ], [ 'cpu.packages', 'cpus' ], ... ]

=cut

sub as_is_sections {
	my $sections = System::InvAndConf->sections;

	# Each part's place in the order they are collected, such as 1 for
	# host.fru, the second.
	my %place;
	my $places = 0;
	foreach my $area ( @{ System::InvAndConf->areas } ) {
		no strict 'refs';
		foreach my $part ( @{ $area->{module} . '::PARTS' } ) {
			# keys is the one key of a part, or each of a part that gives several.
			foreach my $part_key ( @{ System::InvAndConf::Area::part_entry($part)->{keys} } ) {
				$place{ $area->{key} . '.' . $part_key } = $places++;
			}
		}
	}

	# Each as place, path, and name.
	my @as_is;
	foreach my $name ( grep { !$sections->{$_}{under_areas} && defined( $sections->{$_}{path} ) } keys( %{$sections} ) )
	{
		my $path = $sections->{$name}{path};
		# the area and part, or only the area for one without parts
		my $part = join( '.', grep { defined($_) } ( split( /\./, $path ) )[ 0, 1 ] );
		push( @as_is, [ $place{$part} // $places, $path, $name ] );
	}

	return [ map { [ $_->[1], $_->[2] ] } sort { $a->[0] <=> $b->[0] || $a->[1] cmp $b->[1] } @as_is ];
} ## end sub as_is_sections

=head2 add_oslvms

Adds the rows inside OSLVMs to the report, for each section with a
C<path> that also holds them, see L<System::InvAndConf/Sections>, as
C<oslvm_SECTION>, such as C<oslvm_listening>. They are the rows at that
path of each OSLVM's tree, see L<System::InvAndConf/OSLVMs>, each with
C<oslvm>, the OSLVM as C<KIND/NAME>.

A OSLVM whose rows could not be read is put in the list the section
names, such as C<skipped_oslvm_listening>, so what the server has for it
is left alone. A section that was not collected inside OSLVMs, or with
no OSLVMs known, is listed in C<skipped>. Why a OSLVM was skipped, if
its tree says, goes in C<system.raw.errors>, as C<oslvm_SECTION:OSLVM>.

- report :: The report.

- inventory :: The tree from L<System::InvAndConf/collect>.

- want :: Array ref of the paths collected inside OSLVMs, as given to it
as C<oslvms>.

- skip :: Array ref of the paths left out, as for L</report>.
Default :: none

    add_oslvms( $report, $inventory, ['network.listening'] );
    # $report->{oslvm_listening} = [ { protocol => 'tcp', port => 80, oslvm => 'jail/www', ... } ]
    # $report->{skipped_oslvm_listening} = ['jail/db']

=cut

sub add_oslvms {
	my ( $report, $inventory, $want, $skip ) = @_;

	my $sections = System::InvAndConf->sections;
	foreach my $section ( sort( keys( %{$sections} ) ) ) {
		my $definition = $sections->{$section};
		my $path       = $definition->{path};
		next if $definition->{under_areas} || !defined($path) || !defined( $definition->{oslvm} );

		my $skipped_list = $definition->{oslvm}{skipped_list};
		$report->{ 'oslvm_' . $section } = [];
		$report->{$skipped_list} //= [];
		if (   ref( $inventory->{oslvm} ) ne 'HASH'
			|| !System::InvAndConf::Area::wanted( $want, $path )
			|| System::InvAndConf::Area::skipped( $skip, $path ) )
		{
			push( @{ $report->{skipped} }, 'oslvm_' . $section );
			next;
		}

		foreach my $oslvm ( sort( keys( %{ $inventory->{oslvm} } ) ) ) {
			my $tree = $inventory->{oslvm}{$oslvm};
			my $rows = System::InvAndConf::Area::found( $tree, $path );
			if ( ref($rows) eq 'ARRAY' || ref($rows) eq 'HASH' ) {
				push(
					@{ $report->{ 'oslvm_' . $section } },
					map {
						{ %{$_}, oslvm => $oslvm }
					} ( ref($rows) eq 'HASH' ? $rows : @{$rows} )
				);
				next;
			}
			# Only one that was tried and could not be read is skipped: its
			# part is there without the rows, or was skipped. One that is
			# not read at all, such as a container for users, has nothing
			# there to leave alone.
			my $part    = join( '.', grep { defined($_) } ( split( /\./, $path ) )[ 0, 1 ] );
			my $reached = defined( System::InvAndConf::Area::found( $tree, $part ) )
				|| grep { $_ eq $path || index( $path, $_ . '.' ) == 0 } @{ $tree->{skipped} // [] };
			next                                          if !$reached;
			push( @{ $report->{$skipped_list} }, $oslvm ) if !grep { $_ eq $oslvm } @{ $report->{$skipped_list} };
			my ($error) = path_error( $tree, $path );
			$report->{system}{raw}{errors}{ 'oslvm_' . $section . ':' . $oslvm } = $error if defined($error);
		} ## end foreach my $oslvm ( sort( keys( %{ $inventory->...})))
	} ## end foreach my $section ( sort( keys( %{$sections} ...)))

	return;
} ## end sub add_oslvms

=head2 add_areas

Adds the sections of areas from other distros, those
L<System::InvAndConf/sections> has as C<under_areas>, to C<areas> of
the report. Each is a hash ref, by the section's name, such as
C<poudriere_jails>, of C<area>, the area's key, C<key>, the fields
telling its rows apart, see L<System::InvAndConf/key_fields>, C<find>,
the fields its rows may be searched for by, and C<rows>, the part's
list, or for a part holding a hash, it as the one row. A section whose
part is not there is listed in C<skipped>, with the error, if any, in
C<system.raw.errors>, so what the server has for it is left alone.
Nothing is added if there are none.

- report :: The report.

- inventory :: The tree from L<System::InvAndConf/collect>.

- skip :: Array ref of the paths not collected, the sections of a area
skipped whole being left out.

    add_areas( $report, $inventory, ['network.arp'] );
    # $report->{areas}{poudriere_jails} = { area => 'poudriere', key => ['name'], find => [], rows => [ { name => 'builder', ... } ] }

=cut

sub add_areas {
	my ( $report, $inventory, $skip ) = @_;

	my $sections = System::InvAndConf->sections;
	foreach my $name ( sort( keys( %{$sections} ) ) ) {
		my $section = $sections->{$name};
		next if !$section->{under_areas};
		next if System::InvAndConf::Area::skipped( $skip, $section->{area} );
		my $found = System::InvAndConf::Area::found( $inventory, $section->{path} );
		if ( ref($found) eq 'ARRAY' || ref($found) eq 'HASH' ) {
			$report->{areas}{$name} = {
				area => $section->{area},
				key  => System::InvAndConf->key_fields($section),
				find => [ @{ $section->{find} // [] } ],
				rows => ref($found) eq 'ARRAY' ? $found : [$found],
			};
			next;
		}
		push( @{ $report->{skipped} }, $name );
		my ($error) = path_error( $inventory, $section->{path} );
		$report->{system}{raw}{errors}{$name} = $error if defined($error);
	} ## end foreach my $name ( sort( keys( %{$sections} ) ))

	return;
} ## end sub add_areas

=head2 add_unit_drift

Adds C<unit_drift> to the report, what each config unit of a area from
another distro would change to match its CMDB var, so the server can
tell if it drifted, as it can not work that out itself. It is the var as
the agent has it from the last C<cmdb_push>, see
L<Monitoring::Sneck::DangerNoodle::Agent::CMDB/vars>, planned as a dry
run by L<System::Tasks::UnitConfig/plan>, so
nothing is changed. Each would be step is a row of C<unit> and C<item>,
its summary, and each refusal a row of C<unit>, C<item>, the kind and
name refused, and C<why>.

The unit's entry in C<config_units> gets C<drift_sha256>, the SHA256 of
the var as canonical UTF-8 JSON, so the server can tell if it was the
var it has now, or C<drift_error>, why it could not be planned. A unit
whose var the agent does not have gets neither.

- report :: The report, with C<config_units>.

- cmdb_dir :: Where cmdb_push tasks keep the CMDB config. Without it,
there is no drift.

    add_unit_drift( $report, cmdb_dir => '/var/db/dangernoodle_agent/cmdb' );
    # $report->{unit_drift} = [ { unit => 'poudriere', item => 'create jail www' } ]

=cut

sub add_unit_drift {
	my ( $report, %opts ) = @_;

	$report->{unit_drift} = [];
	return if !defined( $opts{cmdb_dir} );
	require Monitoring::Sneck::DangerNoodle::Agent::CMDB;
	my $vars       = Monitoring::Sneck::DangerNoodle::Agent::CMDB::vars( $opts{cmdb_dir} ) // {};
	my %registered = map { $_->{unit} => 1 }
		grep { $_->{registered} } @{ System::Tasks::UnitConfig::units() };
	my $json = JSON->new->utf8->canonical(1);

	foreach my $entry ( @{ $report->{config_units} } ) {
		my $unit = $entry->{unit};
		next if !$registered{$unit} || !exists( $vars->{$unit} );
		my $config_json = $json->encode( $vars->{$unit} );
		$entry->{drift_sha256} = sha256_hex($config_json);
		my $plan = eval {
			System::Tasks::UnitConfig::plan(
				unit    => $unit,
				details => {
					dry_run => 1,
					# the hash above is of the text, System::InvAndConf takes bytes
					config => Monitoring::Sneck::DangerNoodle::Agent::Text::to_bytes( $vars->{$unit} )
				},
			);
		};
		my $error = defined($plan) ? $plan->{error} : ( $EVAL_ERROR || 'unknown error' );
		if ( defined($error) ) {
			( $entry->{drift_error} = $error ) =~ s/\s+\z//;
			next;
		}
		foreach my $step ( @{ $plan->{plan}{not_run} } ) {
			push( @{ $report->{unit_drift} }, { unit => $unit, item => $step->{summary} } );
		}
		foreach my $skipped ( grep { $_->{fail} } @{ $plan->{plan}{skipped} } ) {
			push(
				@{ $report->{unit_drift} },
				{
					unit => $unit,
					item => join( ' ', grep { defined($_) && $_ ne '' } $skipped->{kind}, $skipped->{name} ),
					why  => $skipped->{why},
				}
			);
		} ## end foreach my $skipped ( grep { $_->{fail} } @{ $plan...})
	} ## end foreach my $entry ( @{ $report->{config_units} ...})

	return;
} ## end sub add_unit_drift

=head2 found_or_skip

Returns what is at a path of the tree from L<System::InvAndConf/collect>,
such as C<time.zone>. If nothing is, the report sections given are
listed in C<skipped> of the report, so what the server has for them is
left alone, the error, if any, put in C<system.raw.errors> under the
first, and undef returned.

- report :: The report.

- inventory :: The tree.

- path :: The path.

- sections :: The report sections to skip if it is not there.

    my $zone = found_or_skip( $report, $inventory, 'time.zone', 'time', 'time_servers' );

=cut

sub found_or_skip {
	my ( $report, $inventory, $path, @sections ) = @_;

	my $found = System::InvAndConf::Area::found( $inventory, $path );
	return $found if defined($found);

	push( @{ $report->{skipped} }, @sections );
	my ($error) = path_error( $inventory, $path );
	$report->{system}{raw}{errors}{ $sections[0] } = $error if defined($error);

	return undef;
} ## end sub found_or_skip

=head2 path_error

Returns the error a path of the tree from L<System::InvAndConf/collect>
was skipped for, or that a area or part it is in was, and the path it
was found under, or a empty list if there is none.

- inventory :: The tree.

- path :: The path, such as C<storage.san.iscsi.sessions>.

    my ( $error, $error_path ) = path_error( $inventory, 'storage.san.iscsi.sessions' );
    # ( 'iscsiadm failed', 'storage.san' )

=cut

sub path_error {
	my ( $inventory, $path ) = @_;

	my @keys = split( /\./, $path );
	while (@keys) {
		my $error_path = join( '.', @keys );
		my $error      = $inventory->{errors}{$error_path};
		return ( $error, $error_path ) if defined($error);
		pop(@keys);
	}

	return;
} ## end sub path_error

=head2 identity

Returns a hash ref of C<os>, C<os_release>, and C<kernel>, found the same
way as for the inventory, without collecting the rest of it, for
checking the targets of a signed cron. C<os_release> is undef if it can
not be found. See L<System::InvAndConf/identity>.

    my $identity = identity();
    # { os => 'freebsd', os_release => 'FreeBSD 14.3-RELEASE-p4', kernel => '14.3-RELEASE-p4' }

=cut

sub identity {
	return System::InvAndConf->identity;
}

=head2 new_report

Returns a empty report, with the system section holding the OS, kernel,
arch, and hostname, which the host type normally replaces, and each
section empty, those of L</as_is_sections> and those the
C<Monitoring::Sneck::DangerNoodle::Agent::Inventory::*> modules fill.

    my $report = new_report();

=cut

sub new_report {
	my @uname = POSIX::uname();

	my %report = (
		format_version => 1,
		system         => {
			os       => $OSNAME,
			kernel   => $uname[2],
			arch     => $uname[4],
			hostname => hostname(),
		},
		managed_files => [],
		skipped       => [],
		partial       => {},
	);
	# system, the one of one row, is a hash, and set above
	$report{ $_->[1] } //= [] foreach @{ as_is_sections() };

	return \%report;
} ## end sub new_report

1;
