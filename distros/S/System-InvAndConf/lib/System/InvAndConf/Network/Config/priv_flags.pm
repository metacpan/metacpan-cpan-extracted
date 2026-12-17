package System::InvAndConf::Network::Config::priv_flags;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use System::InvAndConf::Steps                                        qw();
use System::InvAndConf::Util                                         qw();
use System::InvAndConf::Network::Inventory::Links::backends::FreeBSD qw();
use System::InvAndConf::Network::Config::lldp                        qw();
use System::InvAndConf::Kernel::Inventory::Sysctl                    qw();

=head1 NAME

System::InvAndConf::Network::Config::priv_flags - a NIC's private flags, and the firmware LLDP agent of Intel ones

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# Where the udev rules keeping the flags across a reboot go.
our $RULES_DIR = '/etc/udev/rules.d';

# Where ethtool is looked for, for the rules, as udev wants a full path.
our @ETHTOOL_PATHS = qw(/usr/sbin/ethtool /sbin/ethtool);

# The private flags of firmware LLDP agents, to the value each has while
# the agent runs: i40e and ice on Linux, then ixl and ice on FreeBSD.
our %FIRMWARE_LLDP_FLAGS = (
	'disable-fw-lldp' => 'off',
	'fw-lldp-agent'   => 'on',
	fw_lldp           => 'on',
	fw_lldp_agent     => 'on',
);

=head1 SYNOPSIS

Used by L<System::InvAndConf::Network::Config/plan> for the
C<priv_flags> of each interface's C<link>, and C<firmware_agent> of the
C<lldp> key.

=head1 DESCRIPTION

Sets a NIC's private flags, those of C<ethtool --show-priv-flags>, as
the C<priv_flags> of an interface's C<link> says, see
L<System::InvAndConf::Network::Config/Config>. Only flags the inventory
says the interface has are set, as drivers each have their own, and one
it does not have fails the plan. On Linux, an interface the inventory has
no private flags for at all is not checked, and every flag given is set,
leaving ethtool to refuse any it does not have.

C<firmware_agent> of the C<lldp> key is a shortcut for the flag of
whichever firmware LLDP agent each interface it matches has, from
C<%FIRMWARE_LLDP_FLAGS>, as Intel i40e and ice NICs have such an agent,
which takes the LLDP frames before the host sees them, so lldpd and the
rest hear nothing. Interfaces without one are left alone, and noted if
named outright. An interface whose C<link> sets that flag itself keeps
what the link says.

That agent also does DCBX, so turning it off breaks DCB, as RoCE, FCoE,
or iSCSI over DCB may need. Setting a flag may reset the link on some
drivers, so those interfaces count as touched.

- Linux :: C<ethtool --set-priv-flags> now, and kept with a udev rule
per interface, C</etc/udev/rules.d/90-TOOL-link-NAME.rules> for
the link's flags and C<90-TOOL-lldp-NAME.rules> for
C<firmware_agent>, kept apart so a config of only C<lldp> does not
clobber the link's, TOOL being L<System::InvAndConf::Util/tool_name>.
The rules run ethtool once the interface has its
name. A rollback puts the old flags back with ethtool.

- FreeBSD :: The C<dev.DRIVER.UNIT.FLAG> sysctl now, and kept in
C</etc/sysctl.conf>, edited a name at a time, see
L<System::InvAndConf::Kernel::Inventory::Sysctl/edit_conf>. Only the
flags of C<%PRIV_FLAGS> in
L<System::InvAndConf::Network::Inventory::Links::backends::FreeBSD> can be set, as
FreeBSD has nothing to list them.

=head1 METHODS

=head2 plan

Adds the steps for the private flags to the planning state, see
L<System::InvAndConf::Network::Config/plan>.

- networking :: 1 if the config is about the interfaces, so their
C<link> flags are set. A config of only C<lldp> is not.

    System::InvAndConf::Network::Config::priv_flags->plan( $state, networking => 1 );

=cut

sub plan {
	my ( $class, $state, %opts ) = @_;

	my $config = $state->{config};
	my $facts  = $state->{facts};
	my %live   = map { $_->{name} => $_ } @{ $facts->{network}{interfaces} // [] };
	my %current;
	foreach my $setting ( @{ $facts->{network}{link_settings} // [] } ) {
		next if $setting->{group} ne 'priv_flag';
		$current{ $setting->{interface} }{ $setting->{name} } = $setting->{value};
	}

	my %wanted;
	if ( $opts{networking} ) {
		foreach my $name ( sort( keys( %{ $config->{interfaces} // {} } ) ) ) {
			my $entry = $config->{interfaces}{$name};
			next if $entry->{state} ne 'present';
			my $flags = ( $entry->{link} // {} )->{priv_flags} // {};
			next if !%{$flags};
			if ( $entry->{kind} ne 'physical' ) {
				System::InvAndConf::Steps::skip( $state->{plan}, 'priv_flag', $name,
					'private flags are only for physical interfaces', 0 );
				next;
			}
			$wanted{link}{$name} = { %{$flags} };
		} ## end foreach my $name ( sort( keys( %{ $config->{interfaces...}})))
	} ## end if ( $opts{networking} )

	my $lldp = $config->{lldp};
	if ( defined($lldp) && defined( $lldp->{firmware_agent} ) ) {
		my %named = map { $_ => 1 } grep { !/[*?!]/ } @{ $lldp->{interfaces} };
		foreach my $name ( sort( keys(%named) ) ) {
			System::InvAndConf::Steps::skip( $state->{plan}, 'priv_flag', $name,
				'is not there, so its firmware LLDP agent is left alone', 0 )
				if !defined( $live{$name} );
		}
		foreach my $name ( sort( keys(%live) ) ) {
			next if $live{$name}{kind} ne 'physical';
			next if !System::InvAndConf::Network::Config::lldp::matches( $name, $lldp->{interfaces} );
			my ($flag) = grep { defined( $current{$name}{$_} ) } sort( keys(%FIRMWARE_LLDP_FLAGS) );
			if ( !defined($flag) ) {
				System::InvAndConf::Steps::skip( $state->{plan}, 'priv_flag', $name,
					'has no firmware LLDP agent, so firmware_agent of lldp is left alone', 0 )
					if $named{$name};
				next;
			}
			if ( defined( $wanted{link}{$name}{$flag} ) ) {
				System::InvAndConf::Steps::skip( $state->{plan}, 'priv_flag', $name,
					'its link sets ' . $flag . ', so firmware_agent of lldp is left alone', 0 );
				next;
			}
			$wanted{lldp}{$name}{$flag} = firmware_value( $flag, $lldp->{firmware_agent} );
		} ## end foreach my $name ( sort( keys(%live) ) )
	} ## end if ( defined($lldp) && defined( $lldp->{firmware_agent...}))
	return if !%wanted;

	if ( $facts->{os} eq 'freebsd' ) {
		_freebsd_plan( $state, \%wanted, \%current, \%live );
	} elsif ( $facts->{os} eq 'linux' ) {
		_linux_plan( $state, \%wanted, \%current );
	} else {
		foreach my $source ( sort( keys(%wanted) ) ) {
			System::InvAndConf::Steps::skip( $state->{plan}, 'priv_flag', $_,
				'private flags are not supported on ' . $facts->{os}, 1 )
				foreach sort( keys( %{ $wanted{$source} } ) );
		}
	}

	return;
} ## end sub plan

=head2 firmware_value

Returns the value, C<on> or C<off>, a firmware LLDP agent flag from
C<%FIRMWARE_LLDP_FLAGS> must have for the agent to run, if wanted is
true, or not.

    firmware_value( 'disable-fw-lldp', 0 );    # 'on'
    firmware_value( 'fw-lldp-agent',   0 );    # 'off'

=cut

sub firmware_value {
	my ( $flag, $running ) = @_;

	my $when_running = $FIRMWARE_LLDP_FLAGS{$flag};
	return $when_running if $running;
	return $when_running eq 'on' ? 'off' : 'on';
}

=head2 rules_file

Renders the udev rule setting an interface's private flags when it is
added, once named, by the C<NAME> a rule before gave it, or by the
kernel's name if none did.

    my $text = rules_file( 'eth0', { 'disable-fw-lldp' => 'on' }, '/usr/sbin/ethtool' );

=cut

sub rules_file {
	my ( $name, $flags, $ethtool ) = @_;

	my $run
		= $ethtool
		. ' --set-priv-flags '
		. $name . ' '
		. join( ' ', map { $_ . ' ' . $flags->{$_} } sort( keys( %{$flags} ) ) );

	return
		  System::InvAndConf::Util::managed_header('#') . "\n"
		. 'ACTION=="add", SUBSYSTEM=="net", NAME=="'
		. $name
		. '", RUN+="'
		. $run . "\"\n"
		. 'ACTION=="add", SUBSYSTEM=="net", NAME=="", KERNEL=="'
		. $name
		. '", RUN+="'
		. $run . "\"\n";
} ## end sub rules_file

# _linux_plan
#
# Adds the ethtool commands and udev rules for the wanted flags, see
# DESCRIPTION.
#
# Args...
#   - state :: The planning state.
#   - wanted :: Hash ref of source, link or lldp, to interface to flag to
#     on or off.
#   - current :: Hash ref of interface to flag to on or off, from the
#     inventory.
#
# Returns nothing.
#
# Example...
#   _linux_plan( $state, { lldp => { eth0 => { 'disable-fw-lldp' => 'on' } } }, { eth0 => { 'disable-fw-lldp' => 'off' } } );
sub _linux_plan {
	my ( $state, $wanted, $current ) = @_;

	my $plan = $state->{plan};
	my ($ethtool) = grep { -x System::InvAndConf::Util::root_path($_) } @ETHTOOL_PATHS;
	$ethtool //= $ETHTOOL_PATHS[0];
	foreach my $source ( sort( keys( %{$wanted} ) ) ) {
		foreach my $name ( sort( keys( %{ $wanted->{$source} } ) ) ) {
			my %flags = %{ $wanted->{$source}{$name} };
			my $have  = $current->{$name};
			if ( defined($have) ) {
				foreach my $flag ( sort( keys(%flags) ) ) {
					next if defined( $have->{$flag} );
					System::InvAndConf::Steps::skip( $state->{plan}, 'priv_flag', $name,
						'has no private flag ' . $flag, 1 );
					delete( $flags{$flag} );
				}
			}
			next if !%flags;

			my @change = grep { ( $have->{$_} // '' ) ne $flags{$_} } sort( keys(%flags) );
			if (@change) {
				_command(
					$state,
					$name,
					'set the private flags of '
						. $name . ', '
						. join( ', ', map { $_ . ' ' . $flags{$_} } @change ),
					[ 'ethtool', '--set-priv-flags', $name, map { ( $_, $flags{$_} ) } @change ]
				);
				push( @{ $plan->{touches} }, $name );
				my @back = grep { defined( $have->{$_} ) } @change;
				push(
					@{ $plan->{reapply} },
					[ 'ethtool', '--set-priv-flags', $name, map { ( $_, $have->{$_} ) } @back ]
				) if @back;
			} ## end if (@change)

			my $path
				= $RULES_DIR . '/90-' . System::InvAndConf::Util::tool_name() . '-' . $source . '-' . $name . '.rules';
			_file_step(
				$state, $name, $path,
				rules_file( $name, \%flags, $ethtool ),
				'keep the private flags of ' . $name . ' in ' . $path
			);
		} ## end foreach my $name ( sort( keys( %{ $wanted->{$source...}})))
	} ## end foreach my $source ( sort( keys( %{$wanted} ) ))

	return;
} ## end sub _linux_plan

# _freebsd_plan
#
# Adds the sysctl commands for the wanted flags and the edit keeping them
# in /etc/sysctl.conf, see DESCRIPTION.
#
# Args...
#   - state :: The planning state.
#   - wanted :: Hash ref of source, link or lldp, to interface to flag to
#     on or off.
#   - current :: Hash ref of interface to flag to on or off, from the
#     inventory.
#   - live :: Hash ref of interface names to their inventory items, with
#     driver.
#
# Returns nothing.
#
# Example...
#   _freebsd_plan( $state, { lldp => { ice0 => { fw_lldp_agent => 'off' } } }, { ice0 => { fw_lldp_agent => 'on' } }, \%live );
sub _freebsd_plan {
	my ( $state, $wanted, $current, $live ) = @_;

	my $plan = $state->{plan};
	my %set;
	foreach my $source ( sort( keys( %{$wanted} ) ) ) {
		foreach my $name ( sort( keys( %{ $wanted->{$source} } ) ) ) {
			my $driver = ( $live->{$name} // {} )->{driver} // '';
			my ($unit) = $name =~ /([0-9]+)\z/;
			foreach my $flag ( sort( keys( %{ $wanted->{$source}{$name} } ) ) ) {
				if (
					!defined($unit)
					|| !grep { $_ eq $flag } @{
						$System::InvAndConf::Network::Inventory::Links::backends::FreeBSD::PRIV_FLAGS{$driver} // []
					}
					)
				{
					System::InvAndConf::Steps::skip( $state->{plan}, 'priv_flag', $name,
						'has no private flag ' . $flag . ' with a known sysctl', 1 );
					next;
				} ## end if ( !defined($unit) || !grep { $_ eq $flag...})
				my $have = $current->{$name}{$flag};
				if ( !defined($have) ) {
					System::InvAndConf::Steps::skip( $state->{plan}, 'priv_flag', $name, 'has no ' . $flag . ' sysctl',
						1 );
					next;
				}
				my $sysctl = 'dev.' . $driver . '.' . $unit . '.' . $flag;
				my $value  = $wanted->{$source}{$name}{$flag} eq 'on' ? 1 : 0;
				$set{$sysctl} = $value;
				next if $have eq $wanted->{$source}{$name}{$flag};
				_command( $state, $name, 'set ' . $sysctl . ' to ' . $value, [ 'sysctl', $sysctl . '=' . $value ] );
				push( @{ $plan->{touches} }, $name );
				push( @{ $plan->{reapply} }, [ 'sysctl', $sysctl . '=' . ( $have eq 'on' ? 1 : 0 ) ] );
			} ## end foreach my $flag ( sort( keys( %{ $wanted->{$source...}})))
		} ## end foreach my $name ( sort( keys( %{ $wanted->{$source...}})))
	} ## end foreach my $source ( sort( keys( %{$wanted} ) ))
	return if !%set;

	my $path         = $System::InvAndConf::Kernel::Inventory::Sysctl::FREEBSD_CONF;
	my $current_conf = System::InvAndConf::Util::read_raw($path);
	my $content      = System::InvAndConf::Kernel::Inventory::Sysctl::edit_conf( $current_conf, set => \%set );
	_file_step( $state, 'sysctl', $path, $content, 'keep the private flags in ' . $path );

	return;
} ## end sub _freebsd_plan

# _file_step
#
# Adds a write or edit step for a file if its content differs, and puts
# it in the rollback paths.
#
# Args...
#   - state :: The planning state.
#   - item :: What it is for, such as the interface.
#   - path :: The file.
#   - content :: What it should hold.
#   - summary :: What the step does.
#
# Returns nothing.
#
# Example...
#   _file_step( $state, 'eth0', '/etc/udev/rules.d/90-dangernoodle-lldp-eth0.rules', $content, 'keep the private flags of eth0' );
sub _file_step {
	my ( $state, $item, $path, $content, $summary ) = @_;

	my @steps = System::InvAndConf::Steps::file_step(
		path    => $path,
		current => System::InvAndConf::Util::read_raw($path),
		content => $content
	);
	return if !@steps;
	push( @{ $state->{steps} }, map { +{ %{$_}, kind => 'priv_flag', item => $item, summary => $summary } } @steps );
	push( @{ $state->{plan}{rollback_paths} }, $path );

	return;
} ## end sub _file_step

# _command
#
# Adds a command step of kind priv_flag to the planning state.
#
# Args...
#   - state :: The planning state.
#   - name :: The interface.
#   - summary, command :: For _command, what it does and the command, a
#     array ref.
#
# Returns nothing.
#
# Example...
#   _command( $state, 'eth0', 'set the private flags of eth0, disable-fw-lldp on', [ 'ethtool', '--set-priv-flags', 'eth0', 'disable-fw-lldp', 'on' ] );
sub _command {
	my ( $state, $name, $summary, $command ) = @_;

	push(
		@{ $state->{steps} },
		{ name => $command->[0], kind => 'priv_flag', item => $name, summary => $summary, command => $command }
	);

	return;
} ## end sub _command

1;
