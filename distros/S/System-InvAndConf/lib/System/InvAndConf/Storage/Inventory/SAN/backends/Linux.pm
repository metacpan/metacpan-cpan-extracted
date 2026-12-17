package System::InvAndConf::Storage::Inventory::SAN::backends::Linux;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English                                     qw(-no_match_vars);
use Cwd                                         qw(abs_path);
use File::Basename                              qw(basename dirname);
use File::Glob                                  qw(bsd_glob);
use JSON                                        qw();
use System::InvAndConf::Util                    qw();
use System::InvAndConf::Storage::Inventory::SAN qw();

=head1 NAME

System::InvAndConf::Storage::Inventory::SAN::backends::Linux - Linux iSCSI sessions and Fibre Channel ports

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# Where open-iscsi keeps the initiator name, for when the session does
# not say.
our $INITIATOR_FILE = '/etc/iscsi/initiatorname.iscsi';

# Where LIO is set up, in configfs.
our $LIO_DIR = '/sys/kernel/config/target';

# Where targetcli saves the LIO config restored at boot, newest first.
our @LIO_SAVED_FILES = qw(/etc/rtslib-fb-target/saveconfig.json /etc/target/saveconfig.json);

# LIO backstore kinds, by the start of their HBA dir, to backend names.
our %LIO_BACKENDS = (
	iblock => 'block',
	fileio => 'fileio',
	pscsi  => 'pscsi',
	rd_mcp => 'ramdisk',
	user   => 'user',
);

=head1 DESCRIPTION

All from sysfs, so no iscsiadm is needed.

- iscsi.sessions :: C</sys/class/iscsi_session/session*>, for the
target, initiator, and state, the matching
C</sys/class/iscsi_connection/connectionN:*> for the portal, and the
disks under the session's device. The initiator is from
C</etc/iscsi/initiatorname.iscsi> if the session lacks it.

- fc.ports :: C</sys/class/fc_host/*> for the local ports and
C</sys/class/fc_remote_ports/*> for the remote ones.

- iscsi.targets, iscsi.luns, iscsi.target_sessions :: LIO, from
configfs, see L</lio>. None if configfs has no C<target/iscsi>.

=head1 METHODS

=head2 collect

Returns a hash ref of C<iscsi>, with C<sessions>, C<targets>, C<luns>,
and C<target_sessions>, and C<fc>, with C<ports>, see
L<System::InvAndConf::Storage::Inventory::SAN>.

=cut

sub collect {
	my $iscsi = System::InvAndConf::Storage::Inventory::SAN::sort_target_items(
		{ sessions => iscsi_sessions(), %{ lio() } } );

	return { iscsi => $iscsi, fc => { ports => fc_ports() } };
}

=head2 lio

Returns a hash ref of C<targets>, C<luns>, and
C<target_sessions> for the targets LIO serves, from
C</sys/kernel/config/target>. Each target dir under C<iscsi> has a
C<tpgt_N> dir per target portal group with...

- enable :: 1 if it takes logins.

- np/ADDRESS:PORT :: A dir per portal.

- attrib/authentication :: 1 if CHAP is needed, mutual if a
C<userid_mutual> is set for the group or an ACL. Only the user IDs are
read, never the passwords.

- attrib/generate_node_acls :: 1 if any initiator may log in, else only
those with a dir under C<acls>.

- lun/lun_N :: A dir per LUN, holding a link to its backstore under
C<core/HBA/NAME>, which has C<udev_path>, the device or file, C<info>,
the size for a file, and C<wwn/vpd_unit_serial>. A block backstore's
size is its device's from C</sys/class/block>.

- acls/IQN/info :: Who is logged in for that ACL, and from where.

- dynamic_sessions :: Initiators logged in without an ACL, by IQN only.

C<persisted> is from the first of C<@LIO_SAVED_FILES> found, 0 if none
is.

    my $lio = lio();
    # { targets => [ { target => 'iqn.2003-01.org.linux-iscsi.nas:tank', kind => 'lio', ... } ],
    #   luns => [ ... ], target_sessions => [ ... ] }

=cut

sub lio {
	my %lio       = ( targets => [], luns => [], target_sessions => [] );
	my $iscsi_dir = System::InvAndConf::Util::root_path( $LIO_DIR . '/iscsi' );
	return \%lio if !-d $iscsi_dir;

	my $saved   = lio_saved_targets();
	my %storage = %{ lio_storage() };
	foreach my $target_dir ( sort( bsd_glob( $iscsi_dir . '/*' ) ) ) {
		my @tpg_dirs = sort( bsd_glob( $target_dir . '/tpgt_*' ) );
		next if !@tpg_dirs;
		my $target = basename($target_dir);
		my %portals;
		my %initiators;
		my %luns;
		my $enabled = 0;
		my $auth    = 'none';
		my @tpgs;

		foreach my $tpg_dir (@tpg_dirs) {
			my $read = sub { return System::InvAndConf::Util::read_text( $tpg_dir . '/' . $_[0] ) };
			push( @tpgs, basename($tpg_dir) =~ /([0-9]+)\z/ ? $1 + 0 : basename($tpg_dir) );
			$enabled = 1 if ( $read->('enable') // '0' ) eq '1';
			foreach my $portal_dir ( bsd_glob( $tpg_dir . '/np/*' ) ) {
				$portals{ basename($portal_dir) } = 1;
			}
			my @acl_dirs = grep { -d $_ } bsd_glob( $tpg_dir . '/acls/*' );
			if ( ( $read->('attrib/generate_node_acls') // '0' ) eq '1' ) {
				$initiators{'*'} = 1;
			}
			$initiators{ lc( basename($_) ) } = 1 foreach (@acl_dirs);
			if ( ( $read->('attrib/authentication') // '0' ) eq '1' ) {
				$auth = 'chap' if $auth eq 'none';
				foreach
					my $mutual_file ( $tpg_dir . '/auth/userid_mutual', map { $_ . '/auth/userid_mutual' } @acl_dirs )
				{
					my $mutual = System::InvAndConf::Util::read_text($mutual_file);
					$auth = 'mutual' if defined($mutual) && $mutual ne 'NULL';
				}
			}

			foreach my $lun_dir ( bsd_glob( $tpg_dir . '/lun/lun_*' ) ) {
				next if basename($lun_dir) !~ /\Alun_([0-9]+)\z/;
				my $lun = $1 + 0;
				next if $luns{$lun};
				my ($link) = grep { -l $_ } bsd_glob( $lun_dir . '/*' );
				my $store;
				if ( defined($link) ) {
					my $points_at = readlink($link);
					$store = $storage{ basename( dirname($points_at) ) . '/' . basename($points_at) };
				}
				$store //= {};
				$luns{$lun} = 1;
				push(
					@{ $lio{luns} },
					{
						target  => $target,
						lun     => $lun,
						backend => $store->{backend},
						path    => $store->{path},
						size    => $store->{size},
						serial  => $store->{serial},
						name    => $store->{name},
					}
				);
			} ## end foreach my $lun_dir ( bsd_glob( $tpg_dir . '/lun/lun_*'...))

			my %seen_sessions;
			foreach my $acl_dir (@acl_dirs) {
				foreach
					my $session ( @{ parse_lio_acl_info( System::InvAndConf::Util::read_text( $acl_dir . '/info' ) ) } )
				{
					next if $seen_sessions{ $session->{initiator} . "\0" . ( $session->{address} // '' ) }++;
					push( @{ $lio{target_sessions} }, { target => $target, %{$session} } );
				}
			}
			foreach my $initiator ( split( /\s+/, $read->('dynamic_sessions') // '' ) ) {
				next if $initiator eq '';
				next if $seen_sessions{ lc($initiator) . "\0" }++;
				push( @{ $lio{target_sessions} },
					{ target => $target, initiator => lc($initiator), address => undef } );
			}
		} ## end foreach my $tpg_dir (@tpg_dirs)

		push(
			@{ $lio{targets} },
			{
				target     => $target,
				kind       => 'lio',
				portals    => join( ',', sort( keys(%portals) ) ),
				auth       => $auth,
				initiators => join( ',', sort( keys(%initiators) ) ),
				enabled    => $enabled,
				persisted  => ( $saved->{$target} ? 1 : 0 ),
				raw        => { tpgs => \@tpgs },
			}
		);
	} ## end foreach my $target_dir ( sort( bsd_glob( $iscsi_dir...)))

	return \%lio;
} ## end sub lio

=head2 lio_storage

Returns a hash ref of the LIO backstores, by C<HBA/NAME>, such as
C<iblock_0/tank-vol0>, to hash refs of C<backend>, C<path>, C<size>,
C<serial>, and C<name>, as for LUN items.

    my $storage = lio_storage();
    # { 'iblock_0/tank-vol0' => { backend => 'block', path => '/dev/zvol/tank/vol0', size => 10737418240, ... } }

=cut

sub lio_storage {
	my %storage;
	foreach my $store_dir ( bsd_glob( System::InvAndConf::Util::root_path( $LIO_DIR . '/core/*/*' ) ) ) {
		next if !-d $store_dir || -l $store_dir;
		my $hba = basename( dirname($store_dir) );
		next if $hba !~ /\A([a-z_]+?)_[0-9]+\z/;
		my $backend = $LIO_BACKENDS{$1};
		next if !defined($backend);
		my $name = basename($store_dir);
		my $path = System::InvAndConf::Util::read_text( $store_dir . '/udev_path' );
		my $info = System::InvAndConf::Util::read_text( $store_dir . '/info' ) // '';
		my $size;

		if ( $info =~ /\bSize:\s*([0-9]+)/ ) {
			$size = $1 + 0;
		} elsif ( defined($path) && $backend eq 'block' ) {
			my $device = abs_path( System::InvAndConf::Util::root_path($path) );
			if ( defined($device) ) {
				my $sectors = System::InvAndConf::Util::read_root( '/sys/class/block/' . basename($device) . '/size' );
				$size = $sectors * 512 if defined($sectors) && $sectors =~ /\A[0-9]+\z/;
			}
		}
		my $serial = System::InvAndConf::Util::read_text( $store_dir . '/wwn/vpd_unit_serial' );
		$serial =~ s/\A.*?:\s*// if defined($serial);
		$storage{ $hba . '/' . $name } = {
			backend => $backend,
			path    => $path,
			size    => $size,
			serial  => ( defined($serial) && $serial ne '' ? $serial : undef ),
			name    => $name,
		};
	} ## end foreach my $store_dir ( bsd_glob( System::InvAndConf::Util::root_path...))

	return \%storage;
} ## end sub lio_storage

=head2 lio_saved_targets

Returns a hash ref of the iSCSI target IQNs in the first of
C<@LIO_SAVED_FILES> found to 1, empty if none is or it is not valid
JSON.

    my $saved = lio_saved_targets();
    # { 'iqn.2003-01.org.linux-iscsi.nas:tank' => 1 }

=cut

sub lio_saved_targets {
	foreach my $file (@LIO_SAVED_FILES) {
		my $text = System::InvAndConf::Util::read_root($file);
		next if !defined($text);
		my $config = eval { JSON->new->decode($text) };
		return {} if ref($config) ne 'HASH' || ref( $config->{targets} ) ne 'ARRAY';
		my %saved;
		foreach my $target ( @{ $config->{targets} } ) {
			next                         if ref($target) ne 'HASH';
			next                         if ( $target->{fabric} // '' ) ne 'iscsi';
			$saved{ $target->{wwn} } = 1 if defined( $target->{wwn} );
		}
		return \%saved;
	} ## end foreach my $file (@LIO_SAVED_FILES)

	return {};
} ## end sub lio_saved_targets

=head2 parse_lio_acl_info

Parses a LIO ACL's C<info>, which names the initiator on an
C<InitiatorName:> line and each connection's address on an C<Address>
line, or says there is C<No active iSCSI Session>. Returns an array ref
of hash refs of C<initiator>, lower cased, and C<address>, one per
address, or with the address undef if none is given.

    parse_lio_acl_info("InitiatorName: iqn.1993-08.org.debian:01:db1\n   Address 192.0.2.30 TCP  StatSN: 0x1\n");
    # [ { initiator => 'iqn.1993-08.org.debian:01:db1', address => '192.0.2.30' } ]

=cut

sub parse_lio_acl_info {
	my ($text) = @_;

	return [] if !defined($text) || $text =~ /No active iSCSI Session/i;
	return [] if $text                    !~ /^\s*InitiatorName:\s*(\S+)/m;
	my $initiator = lc($1);
	my %addresses;
	while ( $text =~ /^\s*Address\s+(\S+)\s+(?:TCP|SCTP|iSER)\b/mg ) {
		$addresses{$1} = 1;
	}
	return [ { initiator => $initiator, address => undef } ] if !%addresses;

	return [ map { { initiator => $initiator, address => $_ } } sort( keys(%addresses) ) ];
} ## end sub parse_lio_acl_info

=head2 iscsi_sessions

Returns an array ref of iSCSI session items, sorted by session number.

=cut

sub iscsi_sessions {
	my $default_initiator;
	my $initiator_text = System::InvAndConf::Util::read_root($INITIATOR_FILE);
	if ( defined($initiator_text) && $initiator_text =~ /^\s*InitiatorName\s*=\s*(\S+)/m ) {
		$default_initiator = $1;
	}

	my @sessions;
	my @session_dirs = glob( System::InvAndConf::Util::root_path('/sys/class/iscsi_session/session*') );
	foreach my $session_dir ( sort { _number($a) <=> _number($b) } @session_dirs ) {
		my $session_number = _number($session_dir);
		my $read           = sub { return _sysfs_value( $session_dir . '/' . $_[0] ) };

		# The connection is connectionSESSION:CONNECTION, the first one being
		# the one the portal is read from.
		my $portal;
		my @connection_dirs = sort( glob(
				System::InvAndConf::Util::root_path(
					'/sys/class/iscsi_connection/connection' . $session_number . ':*'
				)
		) );
		if ( defined( $connection_dirs[0] ) ) {
			my $address = _sysfs_value( $connection_dirs[0] . '/persistent_address' )
				// _sysfs_value( $connection_dirs[0] . '/address' );
			my $port = _sysfs_value( $connection_dirs[0] . '/persistent_port' )
				// _sysfs_value( $connection_dirs[0] . '/port' );
			if ( defined($address) ) {
				$address = '[' . $address . ']' if $address =~ /:/;
				$portal  = $address . ( defined($port) ? ':' . $port : '' );
			}
		} ## end if ( defined( $connection_dirs[0] ) )

		# Such as session1/device/target3:0:0/3:0:0:1/block/sdb.
		my %devices;
		foreach my $block ( glob( $session_dir . '/device/target*/*/block/*' ) ) {
			$devices{ basename($block) } = 1;
		}

		push(
			@sessions,
			{
				target    => $read->('targetname'),
				portal    => $portal,
				initiator => $read->('initiatorname') // $default_initiator,
				state     => System::InvAndConf::Storage::Inventory::SAN::state_word( $read->('state') ),
				devices   => join( ',', sort( keys(%devices) ) ),
				raw       => { session => $session_number },
			}
		);
	} ## end foreach my $session_dir ( sort { _number($a) <=>...})

	return \@sessions;
} ## end sub iscsi_sessions

=head2 fc_ports

Returns an array ref of FC port items, the local ones by host, then the
remote ones by host and WWPN.

=cut

sub fc_ports {
	my @ports;
	foreach my $host_dir ( sort { _number($a) <=> _number($b) }
		glob( System::InvAndConf::Util::root_path('/sys/class/fc_host/host*') ) )
	{
		my $read = sub { return _sysfs_value( $host_dir . '/' . $_[0] ) };
		push(
			@ports,
			{
				kind    => 'local',
				host    => basename($host_dir),
				wwpn    => System::InvAndConf::Storage::Inventory::SAN::wwn( $read->('port_name') ),
				wwnn    => System::InvAndConf::Storage::Inventory::SAN::wwn( $read->('node_name') ),
				port_id => $read->('port_id'),
				roles   => undef,
				state   => System::InvAndConf::Storage::Inventory::SAN::state_word( $read->('port_state') ),
				speed   => $read->('speed'),
				fabric  => System::InvAndConf::Storage::Inventory::SAN::wwn( $read->('fabric_name') ),
			}
		);
	} ## end foreach my $host_dir ( sort { _number($a) <=> _number...})

	my @remote_ports;
	# Such as rport-3:0-1, the host being 3.
	foreach my $rport_dir ( glob( System::InvAndConf::Util::root_path('/sys/class/fc_remote_ports/rport-*') ) ) {
		next if basename($rport_dir) !~ /\Arport-([0-9]+):/;
		my $host_number = $1;
		my $read        = sub { return _sysfs_value( $rport_dir . '/' . $_[0] ) };
		my $roles;
		if ( defined( $read->('roles') ) ) {
			$roles = join( ',', sort( map { lc($_) } grep { $_ ne '' } split( /\s*,\s*/, $read->('roles') ) ) );
		}
		push(
			@remote_ports,
			{
				kind    => 'remote',
				host    => 'host' . $host_number,
				wwpn    => System::InvAndConf::Storage::Inventory::SAN::wwn( $read->('port_name') ),
				wwnn    => System::InvAndConf::Storage::Inventory::SAN::wwn( $read->('node_name') ),
				port_id => $read->('port_id'),
				roles   => $roles,
				state   => System::InvAndConf::Storage::Inventory::SAN::state_word( $read->('port_state') ),
				speed   => undef,
				fabric  => undef,
			}
		);
	} ## end foreach my $rport_dir ( glob( System::InvAndConf::Util::root_path...))
	push( @ports,
		sort { _number( $a->{host} ) <=> _number( $b->{host} ) || ( $a->{wwpn} // '' ) cmp( $b->{wwpn} // '' ) }
			@remote_ports );

	return \@ports;
} ## end sub fc_ports

# _sysfs_value
#
# Reads a sysfs attribute, treating the placeholders the iSCSI and FC
# classes use for not set as undef.
#
# Args...
#   - path :: The full path of the attribute, $ROOT included.
#
# Returns the value trimmed, or undef if it can not be read, is empty,
# or is "(null)" or "unknown".
#
# Example...
#   _sysfs_value('/sys/class/fc_host/host3/speed');    # '16 Gbit'
sub _sysfs_value {
	my ($path) = @_;

	my $value = System::InvAndConf::Util::read_text($path);
	return undef if !defined($value);
	return undef if $value eq '(null)' || lc($value) eq 'unknown';

	return $value;
}

# _number
#
# Gets the last run of digits in a name or path, for sorting session1,
# session10, and host3 by number.
#
# Args...
#   - name :: Such as '/sys/class/iscsi_session/session10' or 'host3'.
#
# Returns the number, or 0 if there is none.
#
# Example...
#   _number('/sys/class/iscsi_session/session10');    # 10
sub _number {
	my ($name) = @_;

	return 0 if !defined($name);
	return 0 if $name !~ /([0-9]+)\D*\z/;

	return $1 + 0;
}

1;
