package Monitoring::Sneck::Checks::linux_nic_drops;

use 5.014;
use strict;
use warnings;
use parent 'Monitoring::Sneck::Checks::base';
use File::Slurp qw(read_file);

=head1 NAME

Monitoring::Sneck::Checks::linux_nic_drops - checks NICs for packets dropped on receive

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# Where things are. Set by tests.
our $NET     = '/sys/class/net';
our $ETHTOOL = '/usr/sbin/ethtool';

=head1 SYNOPSIS

    nic_drops|perl:linux_nic_drops -a -w 0
    uplink_drops|perl:linux_nic_drops -i enp65s0f0 -W 0.01 -C 0.1
    ring_drops|perl:linux_nic_drops -i eth0 -n rx_out_of_buffer -w 100 -c 1000

=head1 DESCRIPTION

Checks how much receive drop counters went up since the last run,
either as a count, a percent of packets received, or both, the worse
of them winning.

By default the counters are...

- rx_out_of_buffer :: Packets dropped as the receive ring had no
buffers for them, as the host did not keep up. Mellanox mlx5.

- rx_discards_phy :: Packets the NIC itself discarded, as its buffers
were full. Mellanox mlx5.

- rx_dropped :: Packets the kernel dropped, as in ip -s link.

A counter is read from /sys/class/net/$interface/statistics if it is
there, else from ethtool -S. One a NIC does not have is skipped, so
the same check works on NICs other than Mellanox, but a interface with
none of them is UNKNOWN.

The percent is of the packets that came in since the last run, the
increase in rx_packets plus that of the counter, as a dropped packet
is not in rx_packets. No packets in is 0%.

The counters are kept in a state file per interface, see
L<Monitoring::Sneck::Checks::base/read_state>, so the first run, or one
after any counter went down, as from a reboot or driver reload, has
nothing to compare to and is OK.

- CRITICAL :: A counter over --critical or --percent-critical, or a
interface not being there.

- WARNING :: A counter over --warning or --percent-warning.

- UNKNOWN :: Not being Linux, a interface having none of the counters,
or the state not being readable or writable.

- OK :: Everything else.

Needs ethtool for counters not in sysfs, which the defaults
rx_out_of_buffer and rx_discards_phy are.

=head1 OPTIONS

- -i, --interface :: A interface. May be given more than once.

- -a, --all :: Every interface backed by a device, so not lo, bridges,
VLANs, and the like.

- -x, --ignore :: A interface for --all to leave out. May be given more
than once.

- -n, --counter :: A counter to check, as named by ethtool -S or under
/sys/class/net/$interface/statistics. May be given more than once,
replacing the defaults.
Default :: rx_out_of_buffer, rx_discards_phy, rx_dropped

- -w, --warning :: Range for how much a counter went up.

- -c, --critical :: Range for how much a counter went up.

- -W, --percent-warning :: Range for the percent of packets a counter
went up by.

- -C, --percent-critical :: Range for the percent of packets a counter
went up by.

One of --interface or --all, and at least one of the ranges, must be
given.

=cut

sub option_spec {
	return (
		'interface|i=s@', 'all|a',        'ignore|x=s@',         'counter|n=s@',
		'warning|w=s',    'critical|c=s', 'percent-warning|W=s', 'percent-critical|C=s',
	);
}

sub defaults { return { counter => [ 'rx_out_of_buffer', 'rx_discards_phy', 'rx_dropped' ] } }

sub ranges { return ( 'warning', 'critical', 'percent-warning', 'percent-critical' ) }

sub validate {
	my ( $self, $options ) = @_;

	my @problems;
	foreach my $interface ( @{ $options->{interface} // [] } ) {
		push( @problems, '--interface "' . $interface . '" is not a interface name' )
			if $interface !~ /\A[A-Za-z0-9_.:-]+\z/;
	}
	foreach my $counter ( @{ $options->{counter} } ) {
		push( @problems, '--counter "' . $counter . '" is not a counter name' )
			if $counter !~ /\A[A-Za-z0-9_.\[\]-]+\z/ || $counter =~ /\A\./;
	}
	push( @problems, 'nothing to check, give --interface or --all' )
		if !defined( $options->{interface} ) && !$options->{all};
	push( @problems, 'no range given, give --warning, --critical, --percent-warning, or --percent-critical' )
		if !grep { defined( $options->{$_} ) } $self->ranges;

	return @problems;
} ## end sub validate

=head1 METHODS

=head2 check

Does the check.

=cut

sub check {
	my ($self) = @_;

	die( 'not supported on ' . $self->os . "\n" ) if $self->os ne 'linux';
	my %names = map { $_ => 1 } @{ $self->opt('interface') // [] };
	if ( $self->opt('all') ) {
		opendir( my $net, $NET ) or die( 'can not open ' . $NET . ', ' . $! . "\n" );
		foreach my $name ( grep { !/\A\./ && -e $NET . '/' . $_ . '/device' } readdir($net) ) {
			$names{$name} = 1;
		}
	}
	delete( @names{ @{ $self->opt('ignore') // [] } } );
	my @names = sort( keys(%names) );
	return $self->finish( $self->UNKNOWN, 'no interfaces found' ) if !defined( $names[0] );

	my @codes;
	my @parts;
	foreach my $name (@names) {
		my ( $code, $part ) = $self->interface_status($name);
		push( @codes, $code );
		push( @parts, $part );
	}

	return $self->finish( $self->worst(@codes), join( '; ', @parts ) );
} ## end sub check

=head2 interface_status

Works out the status of one interface, as said under L</DESCRIPTION>,
saving its counters for the next run and adding its perfdata.

- name :: The interface, such as eth0.

Returns the code and what to say about it.

    my ( $code, $part ) = $check->interface_status('eth0');
    # ( 1, 'eth0 52000 packets in, 12 rx_out_of_buffer (0.0231%)' )

=cut

sub interface_status {
	my ( $self, $name ) = @_;

	my $now = $self->read_counters($name);
	return ( $self->CRITICAL, $name . ' is not there' ) if !defined($now);
	return ( $self->UNKNOWN,  $name . ' has none of ' . join( ', ', @{ $self->opt('counter') } ) )
		if !%{ $now->{counters} };

	my $file  = $Monitoring::Sneck::Checks::base::STATE_DIR . '/linux_nic_drops-' . $name . '.json';
	my $saved = $self->read_state($file);
	return ( $self->UNKNOWN, $name . ' can not read the state in ' . $file ) if !defined($saved);
	my $problem = $self->write_state( $file, $now );
	return ( $self->UNKNOWN, $name . ' ' . $problem ) if defined($problem);

	# nothing saved, or anything gone down, as from a reboot or driver reload, starts over
	my $old_counters = $saved->{counters} // {};
	my $reset        = !defined( $saved->{packets} ) || $now->{packets} < $saved->{packets};
	foreach my $counter ( keys( %{ $now->{counters} } ) ) {
		$reset = 1 if !defined( $old_counters->{$counter} ) || $now->{counters}{$counter} < $old_counters->{$counter};
	}
	return ( $self->OK, $name . ' first check' ) if $reset;

	my $packets = $now->{packets} - $saved->{packets};
	my @codes   = ( $self->OK );
	my @dropped;
	foreach my $counter ( sort( keys( %{ $now->{counters} } ) ) ) {
		my $increase = $now->{counters}{$counter} - $old_counters->{$counter};
		my $percent  = sprintf( '%.4f', ( $packets + $increase ) ? $increase / ( $packets + $increase ) * 100 : 0 );
		push( @codes,
			$self->threshold_status( $increase, $self->opt('warning'),         $self->opt('critical') ),
			$self->threshold_status( $percent,  $self->opt('percent-warning'), $self->opt('percent-critical') ) );
		$self->perfdata(
			label    => $name . ' ' . $counter,
			value    => $increase,
			warning  => $self->opt('warning'),
			critical => $self->opt('critical'),
			min      => 0,
		);
		$self->perfdata(
			label    => $name . ' ' . $counter . ' percent',
			value    => $percent,
			uom      => '%',
			warning  => $self->opt('percent-warning'),
			critical => $self->opt('percent-critical'),
			min      => 0,
			max      => 100,
		);
		push( @dropped, $increase . ' ' . $counter . ' (' . $percent . '%)' ) if $increase;
	} ## end foreach my $counter ( sort( keys( %{ $now->{counters...}})))

	my $part
		= $name . ' ' . $packets . ' packets in, ' . ( defined( $dropped[0] ) ? join( ', ', @dropped ) : 'no drops' );

	return ( $self->worst(@codes), $part );
} ## end sub interface_status

=head2 read_counters

Reads rx_packets and the counters wanted for a interface, each from
/sys/class/net/$name/statistics if there, else ethtool -S, which is
only run if something is not in sysfs. ethtool exiting non-zero, as
for interfaces it has no stats for, is the same as it not listing any.
Dies if ethtool can not be run.

- name :: The interface, such as eth0.

Returns undef if the interface is not there, else a hash ref of...

- packets :: rx_packets, 0 if not known.

- counters :: Hash ref of counter names to values, only those found.

    my $now = $check->read_counters('eth0');
    # { packets => 52000, counters => { rx_dropped => 3, rx_out_of_buffer => 12 } }

=cut

sub read_counters {
	my ( $self, $name ) = @_;

	my $dir = $NET . '/' . $name;
	return undef if $name =~ m{/|\A\.} || !-d $dir;

	my %counters;
	my @not_in_sysfs;
	foreach my $counter ( 'rx_packets', @{ $self->opt('counter') } ) {
		my $value = read_file( $dir . '/statistics/' . $counter, err_mode => 'quiet' );
		if ( defined($value) && $value =~ /\A\s*([0-9]+)\s*\z/ ) {
			$counters{$counter} = $1;
		} else {
			push( @not_in_sysfs, $counter );
		}
	}

	if ( defined( $not_in_sysfs[0] ) ) {
		my ( $exit, $output ) = $self->run_command( $ETHTOOL, '-S', $name );
		if ( !$exit ) {
			my %ethtool = $output =~ /^\s*([^\s:]+):\s+([0-9]+)\s*$/mg;
			foreach my $counter (@not_in_sysfs) {
				$counters{$counter} = $ethtool{$counter} if defined( $ethtool{$counter} );
			}
		}
	}

	return { packets => delete( $counters{rx_packets} ) // 0, counters => \%counters };
} ## end sub read_counters

1;
