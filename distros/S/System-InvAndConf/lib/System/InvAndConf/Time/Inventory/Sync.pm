package System::InvAndConf::Time::Inventory::Sync;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English                      qw(-no_match_vars);
use System::InvAndConf::Util     qw();
use System::InvAndConf::Services qw();

=head1 NAME

System::InvAndConf::Time::Inventory::Sync - which NTP daemon is in use, its servers, and if it is in sync

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# Daemons in the order one is picked when more than one is running.
our @DAEMONS = qw(chrony ntpd openntpd timesyncd busybox_ntpd);

# Daemons to their service names on each OS. The first ntpd one on Linux
# is ntpsec's, which is how it is told apart.
our %SERVICES = (
	chrony => {
		linux   => [ 'chrony.service', 'chronyd.service' ],
		freebsd => ['chronyd'],
	},
	ntpd => {
		linux   => [ 'ntpsec.service', 'ntpd.service', 'ntp.service' ],
		freebsd => ['ntpd'],
	},
	openntpd => {
		linux   => ['openntpd.service'],
		freebsd => ['openntpd'],
	},
	timesyncd => {
		linux   => ['systemd-timesyncd.service'],
		freebsd => [],
	},
	busybox_ntpd => {
		linux   => ['sysntpd'],
		freebsd => [],
	},
);

# Daemons to the backend reading them.
our %BACKENDS = (
	chrony    => 'System::InvAndConf::Time::Inventory::Sync::Chrony',
	ntpd      => 'System::InvAndConf::Time::Inventory::Sync::NTPd',
	openntpd  => 'System::InvAndConf::Time::Inventory::Sync::OpenNTPD',
	timesyncd => 'System::InvAndConf::Time::Inventory::Sync::Timesyncd',
	busybox_ntpd => 'System::InvAndConf::Time::Inventory::Sync::BusyboxNTPd',
);

=head1 SYNOPSIS

    use System::InvAndConf::Time::Inventory::Sync;

    my $sync = System::InvAndConf::Time::Inventory::Sync->collect;

=head1 DESCRIPTION

Which daemons are enabled and running is found via
L<System::InvAndConf::Services>. The one running is used, or if none is, the one
enabled, so a stopped daemon still has its servers read from its config.
If more than one is running, the first of chrony, ntpd, openntpd,
timesyncd, and busybox_ntpd is used and the rest listed in C<others>.

- chrony :: L<System::InvAndConf::Time::Inventory::Sync::Chrony>

- ntpd and ntpsec :: L<System::InvAndConf::Time::Inventory::Sync::NTPd>

- OpenNTPD :: L<System::InvAndConf::Time::Inventory::Sync::OpenNTPD>

- systemd-timesyncd :: L<System::InvAndConf::Time::Inventory::Sync::Timesyncd>

- busybox ntpd, as OpenWrt runs it :: L<System::InvAndConf::Time::Inventory::Sync::BusyboxNTPd>

Each backend has C<configured>, returning the servers in its config as
from L</parse_servers>, and C<live>, asking the running daemon. A
backend without C<live>, as for busybox ntpd, can not be asked, so what
only the daemon knows is undef. See
L</collect> for what C<live> returns.

=head1 METHODS

=head2 collect

Returns a hash ref of...

- daemon :: C<chrony>, C<ntpd>, C<ntpsec>, C<openntpd>, C<timesyncd>,
C<busybox_ntpd>, or undef for none.

- running, enabled :: 1 or 0, or undef for no daemon.

- synced :: 1 if the daemon says it is in sync, 0 if not, or undef if
it is not running or could not be asked.

- stratum :: Its stratum, or undef.

- reference :: The server it is synced to, by name as configured where
the daemon says, else its address.

- others :: Array ref of the other time daemons running.

- servers :: Array ref of hash refs, sorted by name, of...

=over 4

- name :: The server.

- kind :: C<server>, C<pool>, C<peer>, C<fallback>, C<dhcp>, or
C<refclock>.

- configured :: 1 if in its config.

- in_use :: 1 if the daemon is using it, 0 if not, undef if it can not
be told.

- selected :: 1 if it is the one synced to.

- raw :: Hash ref of C<addresses>, those in use for it.

=back

- raw :: Hash ref of C<reference_address>, C<version>, C<sources>, the
addresses in use that could not be matched to a name, as for ntpd with
pools, and C<error>, why the daemon could not be asked, any undef if
not known.

Takes C<os>, as C<$OSNAME>, defaulting to this system's, and the options of
L<System::InvAndConf::Services/backend>. Dies if the services can not be checked.

    my $sync = System::InvAndConf::Time::Inventory::Sync->collect;
    # { daemon => 'chrony', running => 1, synced => 1, stratum => 2, reference => '2.debian.pool.ntp.org', ... }

=cut

sub collect {
	my ( $class, %opts ) = @_;

	my $states  = daemon_states(%opts);
	my @running = grep { $states->{$_}{running} } grep { defined( $states->{$_} ) } @DAEMONS;
	my @enabled = grep { $states->{$_}{enabled} } grep { defined( $states->{$_} ) } @DAEMONS;
	my $daemon  = $running[0] // $enabled[0];

	my %sync = (
		daemon    => undef,
		running   => undef,
		enabled   => undef,
		synced    => undef,
		stratum   => undef,
		reference => undef,
		others    => [],
		servers   => [],
		raw       => { reference_address => undef, version => undef, sources => [], error => undef },
	);
	foreach my $other (@running) {
		next if defined($daemon) && $other eq $daemon;
		push( @{ $sync{others} }, $states->{$other}{name} );
	}
	return \%sync if !defined($daemon);

	$sync{daemon}  = $states->{$daemon}{name};
	$sync{running} = $states->{$daemon}{running} ? 1 : 0;
	$sync{enabled} = $states->{$daemon}{enabled} ? 1 : 0;

	my $backend = $BACKENDS{$daemon};
	my $file    = $backend . '.pm';
	$file =~ s{::}{/}g;
	require $file;

	my $configured = $backend->configured(%opts);
	my $live;
	if ( $sync{running} && $backend->can('live') ) {
		$live = eval { $backend->live(%opts) };
		if ( !defined($live) ) {
			my $error = $EVAL_ERROR || 'no answer';
			$error =~ s/\n+\z//;
			$sync{raw}{error} = $error;
		}
	}
	if ( defined($live) ) {
		foreach my $key (qw(synced stratum reference)) {
			$sync{$key} = $live->{$key};
		}
		foreach my $key (qw(reference_address version)) {
			$sync{raw}{$key} = $live->{$key};
		}
		$sync{daemon} = 'ntpsec' if $daemon eq 'ntpd' && ( $live->{version} // '' ) =~ /ntpsec/i;
	}
	my $merged = merge_servers( $configured, $live );
	$sync{servers} = $merged->{servers};
	$sync{raw}{sources} = $merged->{sources};

	return \%sync;
} ## end sub collect

=head1 FUNCTIONS

=head2 daemon_states

Returns a hash ref of the daemons that exist, as keys of C<%SERVICES>,
to hash refs of C<name>, as reported, C<ntpsec> for ntpd if its service
is ntpsec's, C<service>, the first of its services there, the one to
enable, start, or stop, and C<running> and C<enabled>, 1 or 0, true if
any of its services is.

Takes C<os>, as C<$OSNAME>, defaulting to this system's, and the options of
L<System::InvAndConf::Services/backend>. Dies if the services can not be checked.

    daemon_states();    # { chrony => { name => 'chrony', service => 'chrony.service', running => 1, enabled => 1 } }

=cut

sub daemon_states {
	my (%opts) = @_;

	my $os = $opts{os} // $OSNAME;
	my @names;
	foreach my $daemon (@DAEMONS) {
		push( @names, @{ $SERVICES{$daemon}{$os} // [] } );
	}
	my %services_opts = ( os => $os );
	$services_opts{init} = $opts{init} if exists( $opts{init} );
	my $status = System::InvAndConf::Services->status( %services_opts, services => \@names );

	my %states;
	foreach my $daemon (@DAEMONS) {
		foreach my $service ( @{ $SERVICES{$daemon}{$os} // [] } ) {
			my $service_status = $status->{$service};
			next if !defined($service_status) || !$service_status->{exists};
			my $state = $states{$daemon} //= { name => $daemon, service => $service, running => 0, enabled => 0 };
			$state->{name}    = 'ntpsec' if $service eq 'ntpsec.service';
			$state->{running} = 1        if $service_status->{running};
			$state->{enabled} = 1        if $service_status->{enabled};
		}
	} ## end foreach my $daemon (@DAEMONS)

	return \%states;
} ## end sub daemon_states

=head2 merge_servers

Merges the servers from the config with the sources the daemon is
using, into the C<servers> of L</collect>. Returns a hash ref of
C<servers> and C<sources>, the addresses of sources that could not be
matched to a name, sorted.

Takes the array ref from a backend's C<configured>, and the hash ref
from its C<live>, or undef if it is not running. C<live> has
C<sources>, an array ref of hash refs of C<name>, C<address>,
C<selected>, C<kind>, and C<in_use>, 0 for those it knows of but is
not using, else taken as 1, and C<named>, false if the daemon only gives
addresses, in which case sources not matching a configured name only
go in C<sources>.

    my $merged = merge_servers( [ { name => 'pool.ntp.org', kind => 'pool' } ],
        { named => 1, sources => [ { name => 'pool.ntp.org', address => '192.0.2.1', selected => 1 } ] } );
    # { servers => [ { name => 'pool.ntp.org', kind => 'pool', configured => 1, in_use => 1, selected => 1,
    #                  raw => { addresses => ['192.0.2.1'] } } ],
    #   sources => [] }

=cut

sub merge_servers {
	my ( $configured, $live ) = @_;

	my $have_live = defined($live)               ? 1 : 0;
	my $named     = $have_live && $live->{named} ? 1 : 0;
	my %servers;
	foreach my $server ( @{ $configured // [] } ) {
		next if defined( $servers{ $server->{name} } );
		$servers{ $server->{name} } = {
			name       => $server->{name},
			kind       => $server->{kind},
			configured => 1,
			in_use     => undef,
			selected   => 0,
			raw        => { addresses => [] },
		};
		# Without names, only an address can be matched.
		if ( $have_live && ( $named || $server->{name} =~ /\A[0-9.]+\z|:/ ) ) {
			$servers{ $server->{name} }{in_use} = 0;
		}
	} ## end foreach my $server ( @{ $configured // [] } )

	my %unmatched;
	foreach my $source ( @{ $have_live ? $live->{sources} // [] : [] } ) {
		my $name = $source->{name} // $source->{address};
		next if !defined($name);
		my $server = $servers{$name};
		if ( !defined($server) ) {
			if ( !$named ) {
				$unmatched{ $source->{address} } = 1 if defined( $source->{address} );
				next;
			}
			$server = $servers{$name} = {
				name       => $name,
				kind       => $source->{kind} // 'server',
				configured => 0,
				in_use     => 0,
				selected   => 0,
				raw        => { addresses => [] },
			};
		} ## end if ( !defined($server) )
		$server->{in_use}   = 1 if $source->{in_use} // 1;
		$server->{selected} = 1 if $source->{selected};
		if ( defined( $source->{address} ) ) {
			push( @{ $server->{raw}{addresses} }, $source->{address} );
		}
	} ## end foreach my $source ( @{ $have_live ? $live->{sources...}})

	my @servers;
	foreach my $name ( sort( keys(%servers) ) ) {
		my $server = $servers{$name};
		my %seen;
		$server->{raw}{addresses} = [ sort( grep { !$seen{$_}++ } @{ $server->{raw}{addresses} } ) ];
		push( @servers, $server );
	}

	return { servers => \@servers, sources => [ sort( keys(%unmatched) ) ] };
} ## end sub merge_servers

=head2 parse_servers

Parses C<server>, C<pool>, C<peer>, and OpenNTPD's C<servers> lines of a
config, as used by chrony, ntpd, and OpenNTPD, into an array ref of hash
refs of C<name> and C<kind>, C<server>, C<pool>, or C<peer>. Comments
are skipped.

    parse_servers("pool 2.debian.pool.ntp.org iburst\nserver 192.0.2.1\n");
    # [ { name => '2.debian.pool.ntp.org', kind => 'pool' }, { name => '192.0.2.1', kind => 'server' } ]

=cut

sub parse_servers {
	my ($text) = @_;

	my @servers;
	foreach my $line ( split( /\n/, $text // '' ) ) {
		$line =~ s/#.*\z//;
		next if $line !~ /\A\s*(server|servers|pool|peer)\s+(\S+)/;
		my ( $kind, $name ) = ( $1, $2 );
		$kind = 'pool' if $kind eq 'servers';
		push( @servers, { name => $name, kind => $kind } );
	}

	return \@servers;
} ## end sub parse_servers

=head2 read_files

Reads the files given, each through L<System::InvAndConf::Util/root_path>,
skipping those that can not be read, and returns their text joined with
newlines, or undef if none could be read.

    my $text = read_files( '/etc/chrony/chrony.conf', '/etc/chrony.conf' );

=cut

sub read_files {
	my (@paths) = @_;

	my @texts;
	foreach my $path (@paths) {
		my $text = System::InvAndConf::Util::read_root($path);
		push( @texts, $text ) if defined($text);
	}
	return undef if !@texts;

	return join( "\n", @texts );
} ## end sub read_files

=head2 dir_files

Returns the files in a dir ending in a suffix, sorted, as paths without
C<$System::InvAndConf::Util::ROOT>, or an empty list if it can not be read.

    my @paths = dir_files( '/etc/chrony/sources.d', '.sources' );

=cut

sub dir_files {
	my ( $dir, $suffix ) = @_;

	my $real_dir = System::InvAndConf::Util::root_path($dir);
	opendir( my $dir_handle, $real_dir ) or return ();
	my @files = sort( grep { /\Q$suffix\E\z/ && -f $real_dir . '/' . $_ } readdir($dir_handle) );
	closedir($dir_handle);

	return map { $dir . '/' . $_ } @files;
} ## end sub dir_files

1;
