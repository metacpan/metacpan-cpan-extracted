package System::InvAndConf::Network::Config::link;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English                             qw(-no_match_vars);
use System::InvAndConf::Network::Config qw();
use System::InvAndConf::Steps           qw();
use System::InvAndConf::Util            qw();

=head1 NAME

System::InvAndConf::Network::Config::link - a Linux interface's description, ARP, and link settings

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# Where the link files go.
our $LINK_DIR = '/etc/systemd/network';

# Where the one dispatcher script this module owns under NetworkManager
# goes, 50-NAME with NAME from System::InvAndConf::Util::tool_name.
our $DISPATCHER_DIR = '/etc/NetworkManager/dispatcher.d';

# ethtool feature names to the link file keys that set them. Features
# not here are set with ethtool, which does not last a reboot.
our %FEATURE_KEYS = (
	'rx-checksumming'              => 'ReceiveChecksumOffload',
	'tx-checksumming'              => 'TransmitChecksumOffload',
	'tcp-segmentation-offload'     => 'TCPSegmentationOffload',
	'tx-tcp6-segmentation'         => 'TCP6SegmentationOffload',
	'generic-segmentation-offload' => 'GenericSegmentationOffload',
	'generic-receive-offload'      => 'GenericReceiveOffload',
	'large-receive-offload'        => 'LargeReceiveOffload',
	'rx-vlan-offload'              => 'ReceiveVLANCTAGHardwareAcceleration',
	'tx-vlan-offload'              => 'TransmitVLANCTAGHardwareAcceleration',
	'rx-vlan-filter'               => 'ReceiveVLANCTAGFilter',
);

# ethtool -c names to link file keys, and whether the value is a time in
# microseconds.
our %COALESCE_KEYS = (
	'adaptive-rx'       => [ 'UseAdaptiveRxCoalesce',               0 ],
	'adaptive-tx'       => [ 'UseAdaptiveTxCoalesce',               0 ],
	'rx-usecs'          => [ 'RxCoalesceSec',                       1 ],
	'rx-frames'         => [ 'RxMaxCoalescedFrames',                0 ],
	'rx-usecs-irq'      => [ 'RxCoalesceIrqSec',                    1 ],
	'rx-frames-irq'     => [ 'RxMaxCoalescedIrqFrames',             0 ],
	'tx-usecs'          => [ 'TxCoalesceSec',                       1 ],
	'tx-frames'         => [ 'TxMaxCoalescedFrames',                0 ],
	'tx-usecs-irq'      => [ 'TxCoalesceIrqSec',                    1 ],
	'tx-frames-irq'     => [ 'TxMaxCoalescedIrqFrames',             0 ],
	'stats-block-usecs' => [ 'StatisticsBlockCoalesceSec',          1 ],
	'sample-interval'   => [ 'CoalescePacketRateSampleIntervalSec', 0 ],
	'pkt-rate-low'      => [ 'CoalescePacketRateLow',               0 ],
	'pkt-rate-high'     => [ 'CoalescePacketRateHigh',              0 ],
	'rx-usecs-low'      => [ 'RxCoalesceLowSec',                    1 ],
	'rx-frames-low'     => [ 'RxMaxCoalescedLowFrames',             0 ],
	'tx-usecs-low'      => [ 'TxCoalesceLowSec',                    1 ],
	'tx-frames-low'     => [ 'TxMaxCoalescedLowFrames',             0 ],
	'rx-usecs-high'     => [ 'RxCoalesceHighSec',                   1 ],
	'rx-frames-high'    => [ 'RxMaxCoalescedHighFrames',            0 ],
	'tx-usecs-high'     => [ 'TxCoalesceHighSec',                   1 ],
	'tx-frames-high'    => [ 'TxMaxCoalescedHighFrames',            0 ],
);

# Wake-on letters, as ethtool has them, to the link file's words.
our %WOL_WORDS = (
	p => 'phy',
	u => 'unicast',
	m => 'multicast',
	b => 'broadcast',
	a => 'arp',
	g => 'magic',
	s => 'secureon',
	d => 'off'
);

=head1 DESCRIPTION

Sets what L<System::InvAndConf::Network::Config/Config> calls C<description>,
C<arp>, and C<link> on Linux, whichever backend sets the addresses up.

- With systemd :: One link file per physical interface,
C</etc/systemd/network/50-TOOL-NAME.link>, TOOL being
L<System::InvAndConf::Util/tool_name>, which udev applies
at boot, carrying the name it has, the description as its alias, wake-on, speed, duplex,
autonegotiation, the offloads it has keys for, ring sizes, channel
counts, flow control, and coalescing. It is put into effect at once
with C<udevadm trigger --action=add> on the interface, which is also
what a rollback runs after putting the file back. An offload the link
file has no key for is set with C<ethtool -K>, now only. A bond, vlan,
or bridge gets no link file, as it has the MAC of a physical interface
and the file would rename that one at boot. Its description is set with
C<ip link set alias>, now only, which the plan notes.

- Without systemd :: C<ethtool -s>, C<-K>, C<-G>, C<-L>, C<-C>, and
C<-A>, which the plan notes, and C<ip link set alias> for the
description, all now only, as there is nothing to keep them across a
reboot.

- ARP :: C<ip link set dev NAME arp off> or C<on> now, and to keep it:
under ifupdown an C<up> line in the owned interfaces file, see
L<System::InvAndConf::Network::Config::ifupdown>, under netplan rendering to
networkd a drop-in beside its C<.network> file with C<ARP=no>, and
under NetworkManager a dispatcher script,
C</etc/NetworkManager/dispatcher.d/50-TOOL>, that sets it when
the interface comes up.

Link settings are only for physical interfaces. A bond, vlan, or
bridge with them is noted as skipped. Only what is in the config is
set, so a host keeps its driver defaults for everything else. The
private flags are set by L<System::InvAndConf::Network::Config::priv_flags>.

=head1 METHODS

=head2 plan

Adds the steps for the config's descriptions, ARP, and link settings to
the planning state, see L<System::InvAndConf::Network::Config/plan>.

=cut

sub plan {
	my ( $class, $state ) = @_;

	my $config  = $state->{config};
	my $facts   = $state->{facts};
	my $plan    = $state->{plan};
	my $systemd = -d System::InvAndConf::Util::root_path('/run/systemd/system') ? 1 : 0;
	my %live    = map { $_->{name} => $_ } @{ $facts->{network}{interfaces} // [] };
	my %current;
	foreach my $setting ( @{ $facts->{network}{link_settings} // [] } ) {
		$current{ $setting->{interface} }{ $setting->{group} }{ $setting->{name} } = $setting->{value};
	}

	my %arp_wanted;
	foreach my $name ( System::InvAndConf::Network::Config::ordered_interfaces($config) ) {
		my $entry = $config->{interfaces}{$name};
		next if $entry->{state} ne 'present';
		# the private flags are left to priv_flags, as a link file has no
		# key for them
		my %link_settings = %{ $entry->{link} // {} };
		delete( $link_settings{priv_flags} );
		my $link = \%link_settings;
		if ( %{$link} && $entry->{kind} ne 'physical' ) {
			System::InvAndConf::Steps::skip( $plan, 'link', $name, 'link settings are only for physical interfaces',
				0 );
			$link = {};
		}

		if ( defined( $entry->{arp} ) ) {
			$arp_wanted{$name} = $entry->{arp};
			my $have = defined( $live{$name} ) ? $live{$name}{arp} : undef;
			if ( !defined($have) || $have != $entry->{arp} ) {
				_add(
					$state, $name,
					'turn ARP ' . ( $entry->{arp} ? 'on' : 'off' ) . ' for ' . $name,
					[ 'ip', 'link', 'set', 'dev', $name, 'arp', $entry->{arp} ? 'on' : 'off' ]
				);
				push( @{ $plan->{touches} }, $name );
			}
			push( @{ $plan->{reapply} }, [ 'ip', 'link', 'set', 'dev', $name, 'arp', ( $have // 1 ) ? 'on' : 'off' ] );
		} ## end if ( defined( $entry->{arp} ) )

		next if !defined( $entry->{description} ) && !%{$link};
		# A bond, vlan, or bridge has the MAC of a physical interface, so a
		# link file matching it would rename that one at boot.
		if ( $systemd && $entry->{kind} eq 'physical' ) {
			my ( $content, $leftover ) = link_file( $name, { %{$entry}, link => $link }, $live{$name} );
			if ( !defined($content) ) {
				System::InvAndConf::Steps::skip( $plan, 'link', $name,
					'no PCI path or MAC address known, so a link file could not match it at boot', 1 );
				next;
			}
			my $path     = $LINK_DIR . '/50-' . System::InvAndConf::Util::tool_name() . '-' . $name . '.link';
			my $original = System::InvAndConf::Util::read_raw($path);
			my ($step)
				= System::InvAndConf::Steps::file_step( path => $path, current => $original, content => $content );
			if ( defined($step) ) {
				push(
					@{ $state->{steps} },
					{
						%{$step},
						kind    => 'link',
						item    => $name,
						summary => 'write the link settings of ' . $name . ' to ' . $path
					}
				);
				_add(
					$state, $name,
					'apply the link file of ' . $name,
					[ 'udevadm', 'trigger', '--action=add', '/sys/class/net/' . $name ]
				);
				push( @{ $plan->{rollback_paths} }, $path );
				push( @{ $plan->{reapply} }, [ 'udevadm', 'trigger', '--action=add', '/sys/class/net/' . $name ] );
				push( @{ $plan->{touches} }, $name );
			} ## end if ( defined($step) )
			if ( %{$leftover} ) {
				System::InvAndConf::Steps::skip(
					$plan,
					'link',
					$name,
					'no link file key for '
						. join( ', ', sort( keys( %{$leftover} ) ) )
						. ', set with ethtool now only',
					0
				);
				_ethtool_steps( $state, $name, { offloads => $leftover }, $current{$name} // {} );
			} ## end if ( %{$leftover} )
		} else {
			if ( defined( $entry->{description} ) && ( $live{$name}{description} // '' ) ne $entry->{description} ) {
				_add(
					$state, $name,
					'set the description of ' . $name,
					[ 'ip', 'link', 'set', 'dev', $name, 'alias', $entry->{description} ]
				);
				push( @{ $plan->{touches} }, $name );
				if ($systemd) {
					System::InvAndConf::Steps::skip( $plan, 'link', $name,
						'description set now only, as a link file can not match a ' . $entry->{kind} . ' safely',
						0 );
				}
			} ## end if ( defined( $entry->{description} ) && (...))
			my $before = scalar( @{ $state->{steps} } );
			_ethtool_steps( $state, $name, $link, $current{$name} // {} );
			if ( scalar( @{ $state->{steps} } ) > $before ) {
				System::InvAndConf::Steps::skip( $plan, 'link', $name,
					'set with ethtool now only, as without systemd there is no link file to keep it', 0 );
				push( @{ $plan->{touches} }, $name );
			}
		} ## end else [ if ( $systemd && $entry->{kind} eq 'physical')]
	} ## end foreach my $name ( System::InvAndConf::Network::Config::ordered_interfaces...)

	_persist_arp( $state, \%arp_wanted, $systemd );

	return;
} ## end sub plan

=head2 link_file

Renders the systemd link file for an interface's description and link
settings, from its config entry and what is live of it. Returns a list
of the text and a hash ref of the offloads the link file has no key
for, to set with ethtool, or an empty list if there is nothing to match
it by.

It matches by C<Path=pci-ADDRESS> if the interface has a PCI address,
else by C<MACAddress=>, as udev reads link files before an interface
is renamed, so the name it has now would not match at boot. As only
the first link file that matches is used, C<99-default.link> is then
not, so C<Name=> keeps the name it has now. The description is
C<Alias=>.

    my ( $text, $leftover ) = link_file( 'eth0', $entry, { pci_address => '0000:03:00.0', mac => '00:00:5e:00:53:01' } );

=cut

sub link_file {
	my ( $name, $entry, $live ) = @_;

	my $match;
	if ( defined( $live->{pci_address} ) ) {
		$match = 'Path=pci-' . $live->{pci_address};
	} elsif ( defined( $live->{mac} ) && $live->{mac} =~ /\A[0-9a-f]{2}(?::[0-9a-f]{2}){5}\z/i ) {
		$match = 'MACAddress=' . lc( $live->{mac} );
	}
	return () if !defined($match);

	my $link = $entry->{link} // {};
	my @lines = ( 'Name=' . $name );
	push( @lines, 'Alias=' . $entry->{description} ) if defined( $entry->{description} );
	if ( defined( $link->{wol} ) ) {
		push( @lines,
			'WakeOnLan='
				. join( ' ', map { $WOL_WORDS{$_} } grep { defined( $WOL_WORDS{$_} ) } split( //, $link->{wol} ) ) );
	}
	push( @lines, 'Speed=' . $link->{speed} . 'M' )                                  if defined( $link->{speed} );
	push( @lines, 'Duplex=' . $link->{duplex} )                                      if defined( $link->{duplex} );
	push( @lines, 'AutoNegotiation=' . ( $link->{autoneg} eq 'on' ? 'yes' : 'no' ) ) if defined( $link->{autoneg} );
	my %leftover;
	foreach my $feature ( sort( keys( %{ $link->{offloads} // {} } ) ) ) {
		my $key = $FEATURE_KEYS{$feature};
		if ( !defined($key) ) {
			$leftover{$feature} = $link->{offloads}{$feature};
			next;
		}
		push( @lines, $key . '=' . ( $link->{offloads}{$feature} eq 'on' ? 'yes' : 'no' ) );
	}
	my %ring_keys = (
		rx       => 'RxBufferSize',
		tx       => 'TxBufferSize',
		rx_mini  => 'RxMiniBufferSize',
		rx_jumbo => 'RxJumboBufferSize'
	);
	foreach my $setting ( sort( keys( %{ $link->{rings} // {} } ) ) ) {
		push( @lines, $ring_keys{$setting} . '=' . $link->{rings}{$setting} );
	}
	my %channel_keys
		= ( rx => 'RxChannels', tx => 'TxChannels', other => 'OtherChannels', combined => 'CombinedChannels' );
	foreach my $setting ( sort( keys( %{ $link->{channels} // {} } ) ) ) {
		push( @lines, $channel_keys{$setting} . '=' . $link->{channels}{$setting} );
	}
	my %pause_keys = ( rx => 'RxFlowControl', tx => 'TxFlowControl', autoneg => 'AutoNegotiationFlowControl' );
	foreach my $setting ( sort( keys( %{ $link->{pause} // {} } ) ) ) {
		push( @lines, $pause_keys{$setting} . '=' . ( $link->{pause}{$setting} eq 'on' ? 'yes' : 'no' ) );
	}
	foreach my $setting ( sort( keys( %{ $link->{coalesce} // {} } ) ) ) {
		my ( $key, $is_time ) = @{ $COALESCE_KEYS{$setting} };
		my $value = $link->{coalesce}{$setting};
		if ( $value =~ /\A(?:on|off)\z/ ) {
			$value = $value eq 'on' ? 'yes' : 'no';
		} elsif ($is_time) {
			$value .= 'us';
		}
		push( @lines, $key . '=' . $value );
	} ## end foreach my $setting ( sort( keys( %{ $link->{coalesce...}})))

	my $text
		= System::InvAndConf::Util::managed_header('#')
		. "\n[Match]\n"
		. $match
		. "\n\n[Link]\n"
		. join( '', map { $_ . "\n" } @lines );

	return ( $text, \%leftover );
} ## end sub link_file

=head2 dispatcher_script

Renders the NetworkManager dispatcher script that turns ARP off or on
for the interfaces given, a hash ref of names to 1 or 0, when each
comes up.

    my $text = dispatcher_script( { eth1 => 0 } );

=cut

sub dispatcher_script {
	my ($arp) = @_;

	my $text
		= "#!/bin/sh\n"
		. System::InvAndConf::Util::managed_header('#')
		. "\n[ \"\$2\" = up ] || exit 0\ncase \"\$1\" in\n";
	foreach my $name ( sort( keys( %{$arp} ) ) ) {
		$text .= "\t" . $name . ") ip link set dev " . $name . " arp " . ( $arp->{$name} ? 'on' : 'off' ) . " ;;\n";
	}
	$text .= "esac\nexit 0\n";

	return $text;
} ## end sub dispatcher_script

# _persist_arp
#
# Adds the steps that keep ARP off or on across a reboot, by backend:
# a networkd drop-in under netplan, and the dispatcher script under
# NetworkManager. ifupdown has it as an up line in its own file.
#
# Args...
#   - state :: The planning state.
#   - arp :: Hash ref of interface names to 1 or 0, from the config.
#   - systemd :: 1 if systemd runs.
#
# Returns nothing.
#
# Example...
#   _persist_arp( $state, { eth1 => 0 }, 1 );
sub _persist_arp {
	my ( $state, $arp, $systemd ) = @_;

	my $backend = $state->{facts}{backend} // '';
	if ( $backend eq 'netplan' && $systemd && !-d System::InvAndConf::Util::root_path('/run/NetworkManager') ) {
		foreach my $name ( sort( keys( %{$arp} ) ) ) {
			my $path
				= $LINK_DIR . '/10-netplan-' . $name . '.network.d/' . System::InvAndConf::Util::tool_name() . '.conf';
			my $content
				= System::InvAndConf::Util::managed_header('#')
				. "\n[Link]\nARP="
				. ( $arp->{$name} ? 'yes' : 'no' ) . "\n";
			_file_step( $state, $name, $path, $content,
				'keep ARP ' . ( $arp->{$name} ? 'on' : 'off' ) . ' for ' . $name . ' in ' . $path );
		}
		return;
	}
	if ( $backend eq 'NetworkManager' ) {
		my $dispatcher = $DISPATCHER_DIR . '/50-' . System::InvAndConf::Util::tool_name();
		my $original   = System::InvAndConf::Util::read_raw($dispatcher);
		if ( !%{$arp} ) {
			if ( defined($original) ) {
				push(
					@{ $state->{steps} },
					{
						name    => 'delete',
						kind    => 'arp',
						item    => $dispatcher,
						path    => $dispatcher,
						summary => 'remove the ARP dispatcher script'
					}
				);
				push( @{ $state->{plan}{rollback_paths} }, $dispatcher );
			} ## end if ( defined($original) )
			return;
		} ## end if ( !%{$arp} )
		my $content = dispatcher_script($arp);
		_file_step( $state, 'NetworkManager', $dispatcher, $content, 'keep ARP as wanted with ' . $dispatcher,
			oct('0755') );
	} ## end if ( $backend eq 'NetworkManager' )

	return;
} ## end sub _persist_arp

# _file_step
#
# Adds a write or edit step for a file if its content differs.
#
# Args...
#   - state :: The planning state.
#   - item :: What it is for.
#   - path :: The file.
#   - content :: What it should hold.
#   - summary :: What the step does.
#   - mode :: Optional mode for a new file.
#
# Returns nothing.
#
# Example...
#   _file_step( $state, 'eth1', $path, $content, 'keep ARP off for eth1' );
sub _file_step {
	my ( $state, $item, $path, $content, $summary, $mode ) = @_;

	my @steps = System::InvAndConf::Steps::file_step(
		path    => $path,
		current => System::InvAndConf::Util::read_raw($path),
		content => $content
	);
	return if !@steps;
	my %extra = ( kind => 'arp', item => $item, summary => $summary );
	$extra{mode} = $mode if defined($mode);
	push( @{ $state->{steps} },                map { +{ %{$_}, %extra } } @steps );
	push( @{ $state->{plan}{rollback_paths} }, $path );

	return;
} ## end sub _file_step

# _ethtool_steps
#
# Adds ethtool commands for the link settings that differ from what the
# inventory says the interface has.
#
# Args...
#   - state :: The planning state.
#   - name :: The interface.
#   - link :: Its normalized link settings.
#   - current :: Hash ref of group to name to value, from the inventory.
#
# Returns nothing.
#
# Example...
#   _ethtool_steps( $state, 'eth0', { speed => 1000, offloads => { 'generic-receive-offload' => 'off' } }, $current );
sub _ethtool_steps {
	my ( $state, $name, $link, $current ) = @_;

	my @settings;
	foreach my $pair ( [ speed => 'speed' ], [ duplex => 'duplex' ], [ autoneg => 'autoneg' ], [ wol => 'wol' ] ) {
		my ( $key, $setting ) = @{$pair};
		next if !defined( $link->{$key} );
		next if ( $current->{link}{$setting} // '' ) eq $link->{$key};
		push( @settings, $setting, $link->{$key} );
	}
	_add( $state, $name, 'set the link of ' . $name, [ 'ethtool', '-s', $name, @settings ] ) if @settings;
	my @features = map { ( $_, $link->{offloads}{$_} ) }
		grep { ( $current->{feature}{$_} // '' ) ne $link->{offloads}{$_} }
		sort( keys( %{ $link->{offloads} // {} } ) );
	_add( $state, $name, 'set the offloads of ' . $name, [ 'ethtool', '-K', $name, @features ] ) if @features;
	my %options = (
		rings    => [ '-G', 'ring' ],
		channels => [ '-L', 'channel' ],
		coalesce => [ '-C', 'coalesce' ],
		pause    => [ '-A', 'pause' ]
	);
	foreach my $group ( sort( keys(%options) ) ) {
		my ( $option, $inventory_group ) = @{ $options{$group} };
		# ethtool names them with -, such as rx-mini, the config and the
		# inventory with _
		my @values = map { ( my $setting = $_ ) =~ tr/_/-/; ( $setting, $link->{$group}{$_} ) }
			grep { ( $current->{$inventory_group}{$_} // '' ) ne $link->{$group}{$_} }
			sort( keys( %{ $link->{$group} // {} } ) );
		_add( $state, $name, 'set the ' . $group . ' of ' . $name, [ 'ethtool', $option, $name, @values ] ) if @values;
	}

	return;
} ## end sub _ethtool_steps

# _add
#
# Adds a command step to the planning state.
#
# Args...
#   - state :: The planning state.
#   - item :: What it is for.
#   - summary :: What it does.
#   - command :: Array ref of the command.
#
# Returns nothing.
#
# Example...
#   _add( $state, 'eth0', 'apply the link file of eth0', [ 'udevadm', 'trigger', '--action=add', '/sys/class/net/eth0' ] );
sub _add {
	my ( $state, $item, $summary, $command ) = @_;

	push(
		@{ $state->{steps} },
		{ name => $command->[0], kind => 'link', item => $item, summary => $summary, command => $command }
	);
	return;
}

1;
