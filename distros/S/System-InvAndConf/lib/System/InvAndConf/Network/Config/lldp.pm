package System::InvAndConf::Network::Config::lldp;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English                            qw(-no_match_vars);
use System::InvAndConf::Steps          qw();
use System::InvAndConf::Util           qw();
use System::InvAndConf::Services::Vars qw();

=head1 NAME

System::InvAndConf::Network::Config::lldp - setting LLDP up, through lldpd, or systemd-networkd or NetworkManager without it

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# Where the file of lldpd commands the tool owns is, read by lldpd at
# start, NAME.conf with NAME from System::InvAndConf::Util::tool_name.
our $CONF_DIR = '/etc/lldpd.d';

# Where lldpd's daemon flags are set on Linux, the first there used, with
# the var holding them.
our @FLAGS_FILES = ( [ '/etc/default/lldpd', 'DAEMON_ARGS' ], [ '/etc/sysconfig/lldpd', 'LLDPD_OPTIONS' ] );

# FreeBSD's rc.conf, read for what lldpd is set to.
our $RC_CONF = '/etc/rc.conf';

# Where networkd drop-ins are written, beside each link's .network file
# by its name.
our $NETWORKD_DIR = '/etc/systemd/network';

# The systemd version networkctl reconfigure came in.
our $RECONFIGURE_VERSION = 244;

=head1 SYNOPSIS

Used by L<System::InvAndConf::Network::Config/plan> for the C<lldp> key
of a config.

=head1 DESCRIPTION

Sets LLDP up as the C<lldp> key of a config says, see
L<System::InvAndConf::Network::Config/Config>, through the first of
these that can do it:

=over 4

- lldpd :: If installed, on Linux or FreeBSD.

- systemd-networkd :: If it runs and NetworkManager is not the backend,
as with netplan's default renderer.

- NetworkManager :: If it is the backend.

=back

Installing lldpd is left to L<System::InvAndConf::Packages::Config>.

- lldpd :: The commands for the system name, interfaces, and VLANs
advertised go in C</etc/lldpd.d/NAME.conf>, NAME being
L<System::InvAndConf::Util/tool_name>, which lldpd reads at start. CDP is lldpd's C<-c> flag, in
C<DAEMON_ARGS> of C</etc/default/lldpd> or C<LLDPD_OPTIONS> of
C</etc/sysconfig/lldpd> on Linux, set through
L<System::InvAndConf::Services::Vars>, and C<lldpd_flags> on FreeBSD,
set with C<sysrc>, as is C<lldpd_enable>, as the rc.conf backend may be
editing rc.conf in the same plan. It is enabled at boot, with
C<systemctl> on Linux, and started, or restarted if anything changed.
Turned off, it is stopped and disabled, and C</etc/lldpd.d/NAME.conf> removed.

- systemd-networkd :: Each link networkd manages that the C<interfaces>
patterns match gets a drop-in, C<NAME-lldp.conf>, in
C<$NETWORKD_DIR/NAME.network.d>, after the C<.network> file
C<networkctl status> names, so netplan's generated files and ones
written by hand both work. The drop-in sets C<LLDP=yes>, so it hears
switches and not only routers, as it does by default, and
C<EmitLLDP=yes>, or both to C<no> if turned off. Then C<networkctl reload>, and C<networkctl reconfigure> for each
changed, which reapplies its whole config, so these links count as
touched. Before systemd 244, which has no C<reconfigure>, the settings
take hold when networkd next sets the link up, which is noted. An
interface named outright that networkd does not manage is noted.
networkd sends the hostname, no VLANs, and has no CDP, so
C<system_name>, C<cdp>, and C<vlans> are refused.

- NetworkManager :: Each connection DangerNoodle owns for an interface
the C<interfaces> patterns match gets C<connection.lldp> C<enable>, or
C<disable> if turned off, see
L<System::InvAndConf::Network::Config::NetworkManager/settings>.
NetworkManager only listens, so C<system_name>, C<cdp>, and C<vlans>
are refused, as is a config naming no interfaces, as there are then no
connections of its own to set.

With neither, or with NetworkManager on a host whose backend is
another, turning LLDP on is refused, needing lldpd, and turning it off
has nothing to do.

=head1 METHODS

=head2 facts

Finds what L</plan> needs. Returns a hash ref of...

- installed :: 1 if lldpd is installed.

- enabled, running :: 1 or 0, or undef if not known.

- flags :: Its daemon flags as set.

- flags_file, flags_var :: Where they are set on Linux, or undef.

- conf :: The contents of C</etc/lldpd.d/NAME.conf>, or undef.

- networkd :: Undef if systemd-networkd does not run, else a hash ref
of C<version>, systemd's, and C<links>, a hash ref of the links it
manages to their C<.network> files, see L</networkd_facts>.

Takes C<os>, as C<$OSNAME>, defaulting to this system's.

    my $facts = System::InvAndConf::Network::Config::lldp->facts;

=cut

sub facts {
	my ( $class, %opts ) = @_;

	my $os        = $opts{os} // $OSNAME;
	my $conf_file = $CONF_DIR . '/' . System::InvAndConf::Util::tool_name() . '.conf';
	my %facts     = (
		installed  => ( defined( System::InvAndConf::Util::find_in_path('lldpd') ) ? 1 : 0 ),
		enabled    => undef,
		running    => undef,
		flags      => undef,
		flags_file => undef,
		flags_var  => undef,
		conf       => System::InvAndConf::Util::read_raw($conf_file),
		networkd   => ( $os eq 'linux' ? networkd_facts() : undef ),
	);
	return \%facts if !$facts{installed};

	if ( $os eq 'freebsd' ) {
		my $rc = System::InvAndConf::Services::Vars::parse_shell_vars( System::InvAndConf::Util::read_raw($RC_CONF)
				// '' );
		$facts{enabled} = ( $rc->{lldpd_enable} // '' ) =~ /\A(?:yes|true|on|1)\z/i ? 1 : 0;
		$facts{flags}   = $rc->{lldpd_flags} // '';
		my ( undef, $exit ) = System::InvAndConf::Util::run_command_status( 'service', 'lldpd', 'status' );
		$facts{running} = $exit == 0 ? 1 : 0;
		return \%facts;
	}

	foreach my $file (@FLAGS_FILES) {
		next if !-e System::InvAndConf::Util::root_path( $file->[0] );
		@facts{qw(flags_file flags_var)} = @{$file};
		my $vars
			= System::InvAndConf::Services::Vars::parse_shell_vars( System::InvAndConf::Util::read_raw( $file->[0] )
				// '' );
		$facts{flags} = $vars->{ $file->[1] } // '';
		last;
	}
	my ( $enabled_output, $enabled_exit )
		= System::InvAndConf::Util::run_command_status( 'systemctl', 'is-enabled', 'lldpd' );
	$facts{enabled} = $enabled_exit == 0 ? 1 : 0 if $enabled_exit >= 0;
	my ( undef, $active_exit ) = System::InvAndConf::Util::run_command_status( 'systemctl', 'is-active', 'lldpd' );
	$facts{running} = $active_exit == 0 ? 1 : 0 if $active_exit >= 0;

	return \%facts;
} ## end sub facts

=head2 via

Returns how LLDP is set up, C<lldpd> if it is installed, else
C<networkd> if systemd-networkd runs and NetworkManager is not the
backend, else C<NetworkManager> if that is the backend, else undef.

- lldp_facts :: As from L</facts>.

- backend :: The backend, as from
L<System::InvAndConf::Network::Config/facts>.

    System::InvAndConf::Network::Config::lldp->via( { installed => 0 }, 'NetworkManager' );    # 'NetworkManager'

=cut

sub via {
	my ( $class, $lldp_facts, $backend ) = @_;

	return 'lldpd'          if $lldp_facts->{installed};
	return 'NetworkManager' if ( $backend // '' ) eq 'NetworkManager';
	return 'networkd'       if defined( $lldp_facts->{networkd} );

	return undef;
}

=head2 plan

Adds the steps for the C<lldp> key of the config to a plan, see
L</DESCRIPTION>. Takes the plan state of
L<System::InvAndConf::Network::Config/plan>, with C<lldp_facts>.

=cut

sub plan {
	my ( $class, $state ) = @_;

	my $lldp = $state->{config}{lldp};
	return if !defined($lldp);
	my $plan  = $state->{plan};
	my $facts = $state->{lldp_facts};
	my $via   = $lldp->{via};
	if ( !defined($via) ) {
		return if !$lldp->{enabled};
		System::InvAndConf::Steps::skip( $state->{plan}, 'lldp', 'lldp', 'needs lldpd, which is not installed', 1 );
		return;
	}
	if ( $via eq 'NetworkManager' ) {
		foreach my $key (qw(system_name cdp vlans)) {
			System::InvAndConf::Steps::skip( $state->{plan}, 'lldp', 'lldp',
				$key . ' needs lldpd, as NetworkManager only listens', 1 )
				if defined( $lldp->{$key} );
		}
		if ( !%{ $state->{config}{interfaces} } ) {
			System::InvAndConf::Steps::skip(
				$state->{plan},
				'lldp',
				'lldp',
				'NetworkManager only has LLDP set on the connections of the interfaces the config names, and it names none',
				1
			);
		}
		return;
	} ## end if ( $via eq 'NetworkManager' )
	if ( $via eq 'networkd' ) {
		_networkd_plan( $state, $lldp, $facts->{networkd} );
		return;
	}

	my $os        = $state->{facts}{os};
	my $changed   = 0;
	my $conf_file = $CONF_DIR . '/' . System::InvAndConf::Util::tool_name() . '.conf';
	if ( !$lldp->{enabled} ) {
		if ( defined( $facts->{conf} ) ) {
			_file( $state, { name => 'delete', path => $conf_file, summary => 'remove ' . $conf_file } );
		}
		if ( $os eq 'freebsd' ) {
			_command( $state, 'stop lldpd', [ 'service', 'lldpd', 'stop' ] ) if $facts->{running};
			_command( $state, 'disable lldpd at boot', [ 'sysrc', 'lldpd_enable=NO' ] ) if $facts->{enabled};
		} elsif ( $facts->{enabled} || $facts->{running} ) {
			_command( $state, 'stop and disable lldpd', [ 'systemctl', 'disable', '--now', 'lldpd' ] );
		}
		return;
	} ## end if ( !$lldp->{enabled} )

	my ($conf_step) = System::InvAndConf::Steps::file_step(
		path    => $conf_file,
		current => $facts->{conf},
		content => conf_content($lldp)
	);
	if ( defined($conf_step) ) {
		_file( $state, { %{$conf_step}, summary => 'write the LLDP settings to ' . $conf_file } );
		$changed = 1;
	}

	if ( defined( $lldp->{cdp} ) ) {
		my $flags = set_flag( $facts->{flags} // '', '-c', $lldp->{cdp} );
		if ( $flags ne ( $facts->{flags} // '' ) ) {
			if ( $os eq 'freebsd' ) {
				_command( $state, 'set lldpd_flags to "' . $flags . '"', [ 'sysrc', 'lldpd_flags=' . $flags ] );
				push( @{ $plan->{rollback_paths} }, $RC_CONF );
			} elsif ( defined( $facts->{flags_file} ) ) {
				my $original = System::InvAndConf::Util::read_raw( $facts->{flags_file} ) // '';
				_file(
					$state,
					{
						name    => 'edit',
						path    => $facts->{flags_file},
						content => System::InvAndConf::Services::Vars::set_shell_vars(
							$original, { $facts->{flags_var} => $flags }
						),
						original => $original,
						summary  => 'set ' . $facts->{flags_var} . ' to "' . $flags . '" in ' . $facts->{flags_file},
					}
				);
			} else {
				System::InvAndConf::Steps::skip( $state->{plan}, 'lldp', 'lldp',
					'cdp needs /etc/default/lldpd or /etc/sysconfig/lldpd, and neither is there', 1 );
			}
			$changed = 1;
		} ## end if ( $flags ne ( $facts->{flags} // '' ) )
	} ## end if ( defined( $lldp->{cdp} ) )

	if ( $os eq 'freebsd' ) {
		if ( !$facts->{enabled} ) {
			_command( $state, 'enable lldpd at boot', [ 'sysrc', 'lldpd_enable=YES' ] );
			push( @{ $plan->{rollback_paths} }, $RC_CONF );
		}
	} elsif ( !$facts->{enabled} ) {
		_command( $state, 'enable lldpd at boot', [ 'systemctl', 'enable', 'lldpd' ] );
	}
	my @start = $os eq 'freebsd' ? ( 'service', 'lldpd' ) : ('systemctl');
	if ( !$facts->{running} ) {
		_command( $state, 'start lldpd', $os eq 'freebsd' ? [ @start, 'start' ] : [ @start, 'start', 'lldpd' ] );
	} elsif ($changed) {
		_command( $state, 'restart lldpd', $os eq 'freebsd' ? [ @start, 'restart' ] : [ @start, 'restart', 'lldpd' ] );
	}
	push( @{ $plan->{reapply} }, $os eq 'freebsd' ? [ @start, 'restart' ] : [ @start, 'restart', 'lldpd' ] )
		if $changed;

	return;
} ## end sub plan

=head1 FUNCTIONS

=head2 conf_content

Returns what C</etc/lldpd.d/NAME.conf> holds for a normalized C<lldp> key, lldpd
commands for its C<system_name> and C<interfaces>.

    conf_content( { system_name => 'web-01', interfaces => [ 'eth*', '!docker*' ] } );
    # "# Managed by DangerNoodle, changes here are overwritten.\nconfigure system hostname web-01\n..."

=cut

sub conf_content {
	my ($lldp) = @_;

	my @lines = ( System::InvAndConf::Util::managed_header('#') );
	push( @lines, 'configure system hostname ' . $lldp->{system_name} ) if defined( $lldp->{system_name} );
	push( @lines, 'configure system interface pattern ' . join( ',', @{ $lldp->{interfaces} } ) )
		if @{ $lldp->{interfaces} // [] };
	push( @lines, 'configure lldp vlan-advertisements pattern ' . join( ',', @{ $lldp->{vlans} } ) )
		if @{ $lldp->{vlans} // [] };

	return join( "\n", @lines ) . "\n";
} ## end sub conf_content

=head2 set_flag

Returns daemon flags with a flag added or taken out, others kept in
their order.

    set_flag( '-x -c', '-c', 0 );    # '-x'

=cut

sub set_flag {
	my ( $flags, $flag, $on ) = @_;

	my @words = grep { $_ ne $flag } split( ' ', $flags // '' );
	push( @words, $flag ) if $on;

	return join( ' ', @words );
}

=head2 matches

Returns 1 if an interface name matches the C<interfaces> patterns of a
normalized C<lldp> key, as lldpd matches them, globs, the last that
matches winning, a leading C<!> leaving out, else 0. With no patterns
every interface matches.

    matches( 'docker0', [ '*', '!docker*' ] );    # 0

=cut

sub matches {
	my ( $name, $patterns ) = @_;

	return 1 if !@{ $patterns // [] };
	my $match = 0;
	foreach my $pattern ( @{$patterns} ) {
		# a copy, as the patterns are the config's own
		my $glob   = $pattern;
		my $negate = $glob =~ s/\A!// ? 1 : 0;
		( my $regex = quotemeta($glob) ) =~ s/\\\*/.*/g;
		$regex =~ s/\\\?/./g;
		$match = $negate ? 0 : 1 if $name =~ /\A$regex\z/;
	}

	return $match;
} ## end sub matches

=head2 networkd_facts

Finds the links systemd-networkd manages and their C<.network> files,
from C<networkctl list --no-legend> and C<networkctl status NAME>, the
text forms, as the JSON ones need a newer systemd. Returns undef if
networkd does not run, as C</run/systemd/netif> says, else a hash ref of
C<version>, systemd's, from C<networkctl --version>, or undef, and
C<links>, see L</parse_networkctl_list> and
L</parse_networkctl_status>.

    my $networkd = networkd_facts();
    # { version => 252, links => { eth0 => '/run/systemd/network/10-netplan-eth0.network' } }

=cut

sub networkd_facts {
	return undef if !-d System::InvAndConf::Util::root_path('/run/systemd/netif');
	return undef if !defined( System::InvAndConf::Util::find_in_path('networkctl') );

	my ($version)
		= ( System::InvAndConf::Util::run_command( 'networkctl', '--version' ) // '' ) =~ /\bsystemd\s+([0-9]+)/;
	my %links;
	my $managed = parse_networkctl_list(
		System::InvAndConf::Util::run_command( 'networkctl', 'list', '--no-legend', '--no-pager' ) );
	foreach my $name ( sort( keys( %{$managed} ) ) ) {
		my $file = parse_networkctl_status(
			System::InvAndConf::Util::run_command( 'networkctl', 'status', '--no-pager', $name ) );
		$links{$name} = $file if defined($file);
	}

	return { version => ( defined($version) ? $version + 0 : undef ), links => \%links };
} ## end sub networkd_facts

=head2 parse_networkctl_list

Parses C<networkctl list --no-legend>, lines of index, link, type,
operational state, and setup state. Returns a hash ref of the links
networkd manages, those whose setup state is not C<unmanaged>, to their
setup state, C<lo> left out.

    parse_networkctl_list("  1 lo   loopback carrier  unmanaged\n  2 eth0 ether    routable configured\n");
    # { eth0 => 'configured' }

=cut

sub parse_networkctl_list {
	my ($text) = @_;

	my %links;
	foreach my $line ( split( /\n/, $text // '' ) ) {
		next if $line !~ /\A\s*[0-9]+\s+(\S+)\s+\S+\s+\S+\s+(\S+)/;
		my ( $name, $setup ) = ( $1, $2 );
		next if $name eq 'lo' || $setup eq 'unmanaged';
		$links{$name} = $setup;
	}

	return \%links;
} ## end sub parse_networkctl_list

=head2 parse_networkctl_status

Parses C<networkctl status NAME>, returning its C<Network File>, or
undef if it has none.

    parse_networkctl_status("    Network File: /run/systemd/network/10-netplan-eth0.network\n");
    # '/run/systemd/network/10-netplan-eth0.network'

=cut

sub parse_networkctl_status {
	my ($text) = @_;

	foreach my $line ( split( /\n/, $text // '' ) ) {
		return $1 if $line =~ /\A\s*Network File:\s*(\/\S+)\s*\z/;
	}

	return undef;
}

=head2 networkd_dropin

Returns the C<[Network]> drop-in for a link's LLDP, listening for every
kind of neighbor and sending, or neither if turned off.

    networkd_dropin(1);    # "# Managed by DangerNoodle...\n[Network]\nLLDP=yes\nEmitLLDP=yes\n"

=cut

sub networkd_dropin {
	my ($enabled) = @_;

	my $value = $enabled ? 'yes' : 'no';

	return System::InvAndConf::Util::managed_header('#') . "\n[Network]\nLLDP=$value\nEmitLLDP=$value\n";
}

# _networkd_plan
#
# Adds the steps setting LLDP up through systemd-networkd, see
# DESCRIPTION.
#
# Args...
#   - state :: The plan state.
#   - lldp :: The normalized lldp key, with via.
#   - networkd :: The networkd facts, see networkd_facts.
#
# Returns nothing.
#
# Example...
#   _networkd_plan( $state, $config->{lldp}, $facts->{networkd} );
sub _networkd_plan {
	my ( $state, $lldp, $networkd ) = @_;

	foreach my $key (qw(system_name cdp vlans)) {
		System::InvAndConf::Steps::skip( $state->{plan}, 'lldp', 'lldp',
			$key . ' needs lldpd, as systemd-networkd sends the hostname, no VLANs, and has no CDP', 1 )
			if defined( $lldp->{$key} );
	}
	my $plan  = $state->{plan};
	my $links = $networkd->{links} // {};
	foreach my $pattern ( @{ $lldp->{interfaces} } ) {
		next if $pattern =~ /[*?!]/ || defined( $links->{$pattern} );
		System::InvAndConf::Steps::skip( $state->{plan}, 'lldp', 'lldp',
			$pattern . ' is not managed by systemd-networkd, so is left alone', 0 );
	}

	# The drop-in is of a .network file, which a wildcard one may share
	# between links, so it is planned once for all of them, and not at all
	# if it would also change a link not selected.
	my $dropin_name = System::InvAndConf::Util::tool_name() . '-lldp.conf';
	my %links_of;
	foreach my $name ( sort( keys( %{$links} ) ) ) {
		( my $file = $links->{$name} ) =~ s{\A.*/}{};
		push( @{ $links_of{ $NETWORKD_DIR . '/' . $file . '.d/' . $dropin_name } }, $name );
	}
	my $content = networkd_dropin( $lldp->{enabled} );
	my @changed;
	foreach my $path ( sort( keys(%links_of) ) ) {
		my @selected = grep { matches( $_, $lldp->{interfaces} ) } @{ $links_of{$path} };
		next if !@selected;
		my @not_selected = grep { !matches( $_, $lldp->{interfaces} ) } @{ $links_of{$path} };
		if (@not_selected) {
			System::InvAndConf::Steps::skip(
				$state->{plan},
				'lldp',
				join( ', ', @selected ),
				'shares a .network file with '
					. join( ', ', @not_selected )
					. ', which interfaces does not select, so '
					. $path
					. ' would change them too',
				1
			);
			next;
		} ## end if (@not_selected)
		my $original = System::InvAndConf::Util::read_raw($path);
		my ($step) = System::InvAndConf::Steps::file_step( path => $path, current => $original, content => $content );
		next if !defined($step);
		_file(
			$state,
			{
				%{$step},
				summary => 'turn LLDP '
					. ( $lldp->{enabled} ? 'on' : 'off' ) . ' for '
					. join( ', ', @selected ) . ' in '
					. $path,
			}
		);
		push( @{ $plan->{rollback_paths} }, $path ) if !defined($original);
		push( @changed,                     @selected );
	} ## end foreach my $path ( sort( keys(%links_of) ) )
	@changed = sort(@changed);
	return if !@changed;

	_command( $state, 'reload systemd-networkd', [ 'networkctl', 'reload' ] );
	push( @{ $plan->{reapply} }, [ 'networkctl', 'reload' ] );
	if ( ( $networkd->{version} // 0 ) >= $RECONFIGURE_VERSION ) {
		foreach my $name (@changed) {
			_command( $state, 'reconfigure ' . $name, [ 'networkctl', 'reconfigure', $name ] );
			push( @{ $plan->{reapply} }, [ 'networkctl', 'reconfigure', $name ] );
			push( @{ $plan->{touches} }, $name );
		}
	} else {
		System::InvAndConf::Steps::skip(
			$state->{plan},
			'lldp',
			'lldp',
			'systemd '
				. ( $networkd->{version} // 'of unknown version' )
				. ' has no networkctl reconfigure, so it takes hold when networkd next sets '
				. join( ', ', @changed ) . ' up',
			0
		);
	} ## end else [ if ( ( $networkd->{version} // 0 ) >= $RECONFIGURE_VERSION)]

	return;
} ## end sub _networkd_plan

# _file
#
# Adds a file step of kind lldp to the plan state. An edited or removed
# file is also put in the rollback paths.
#
# Args...
#   - state :: The plan state, a hash ref with steps and plan.
#   - step :: The file step without kind and item, a hash ref with at
#     least name and path.
#
# Returns nothing.
#
# Example...
#   _file( $state, { name => 'write', path => $conf_file, content => $text, summary => 'write ' . $conf_file } );
sub _file {
	my ( $state, $step ) = @_;

	push( @{ $state->{steps} },                { %{$step}, kind => 'lldp', item => 'lldpd' } );
	push( @{ $state->{plan}{rollback_paths} }, $step->{path} ) if $step->{name} ne 'write';

	return;
}

# _command
#
# Adds a command step of kind lldp to the plan state, named after the
# command's program.
#
# Args...
#   - state :: The plan state, a hash ref with steps.
#   - summary :: What the command does.
#   - command :: Array ref of the command and its args.
#
# Returns nothing.
#
# Example...
#   _command( $state, 'restart lldpd', [ 'systemctl', 'restart', 'lldpd' ] );
sub _command {

	my ( $state, $summary, $command ) = @_;

	push(
		@{ $state->{steps} },
		{ name => $command->[0], kind => 'lldp', item => 'lldpd', summary => $summary, command => $command }
	);

	return;
} ## end sub _command

1;
