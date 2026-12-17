package Monitoring::Sneck::Checks::freebsd_mbufs;

use 5.014;
use strict;
use warnings;
use parent 'Monitoring::Sneck::Checks::base';

=head1 NAME

Monitoring::Sneck::Checks::freebsd_mbufs - checks how full FreeBSD's network buffers are, and if requests for them failed

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# netstat. Set by tests.
our $NETSTAT = '/usr/bin/netstat';

# The zones netstat -m reports. in_use, allocated, max, denied, and delayed are keys of its libxo
# mbuf-statistics. The mbuf limit is not in it, so is max_sysctl. Zones with no allocated have no
# limit of their own, as mbuf+cluster packets come out of the cluster zone.
our @ZONES = (
	{
		name       => 'mbufs',
		label      => 'mbufs',
		in_use     => 'mbuf-current',
		allocated  => 'mbuf-total',
		max_sysctl => 'kern.ipc.nmbufs',
		denied     => 'mbuf-failures',
		delayed    => 'mbuf-sleeps',
	},
	{
		name      => 'clusters',
		label     => 'clusters',
		in_use    => 'cluster-current',
		allocated => 'cluster-total',
		max       => 'cluster-max',
		denied    => 'cluster-failures',
		delayed   => 'cluster-sleeps',
	},
	{
		name    => 'mbuf+cluster packets',
		in_use  => 'packet-count',
		denied  => 'packet-failures',
		delayed => 'packet-sleeps',
	},
	{
		name      => '4k jumbo clusters',
		label     => 'jumbo_4k',
		in_use    => 'jumbo-count',
		allocated => 'jumbo-total',
		max       => 'jumbo-max',
		denied    => 'jumbop-failures',
		delayed   => 'jumbop-sleeps',
	},
	{
		name      => '9k jumbo clusters',
		label     => 'jumbo_9k',
		in_use    => 'jumbo9-count',
		allocated => 'jumbo9-total',
		max       => 'jumbo9-max',
		denied    => 'jumbo9-failures',
		delayed   => 'jumbo9-sleeps',
	},
	{
		name      => '16k jumbo clusters',
		label     => 'jumbo_16k',
		in_use    => 'jumbo16-count',
		allocated => 'jumbo16-total',
		max       => 'jumbo16-limit',
		denied    => 'jumbo16-failures',
		delayed   => 'jumbo16-sleeps',
	},
	{ name => 'sfbufs', denied => 'sfbufs-alloc-failed', delayed => 'sfbufs-alloc-wait' },
);

=head1 SYNOPSIS

    mbufs|perl:freebsd_mbufs
    mbufs_busy_router|perl:freebsd_mbufs -w 60 -c 75

=head1 DESCRIPTION

Checks the mbufs, clusters, and jumbo clusters FreeBSD's network stack
has allocated against their limits, kern.ipc.nmbufs, nmbclusters,
nmbjumbop, nmbjumbo9, and nmbjumbo16, going by netstat -m --libxo json.
When a limit is hit, packets are dropped and sockets stall, often with
nothing more said than the counters going up.

Allocated is what is in use plus what is cached, as both count against
the limit. The worst zone's percent is checked against --warning and
--critical.

Requests that were denied, and those that were delayed waiting for a
buffer, are counted for each zone, the mbuf+cluster packet zone, and
sfbufs. The counts are kept in a state file, see
L<Monitoring::Sneck::Checks::base/read_state>, so the first run, and
the first after a reboot, have nothing to compare to.

- CRITICAL :: A zone's percent over --critical, or requests denied since
the last run.

- WARNING :: A zone's percent over --warning, or requests delayed since
the last run.

- UNKNOWN :: Not being FreeBSD, netstat failing or giving JSON without
mbuf-statistics, or the state not being readable or writable.

- OK :: Everything else.

The status line has the percent for each zone with a limit, and any
denied or delayed since the last run. A line for each zone follows it.

=head1 OPTIONS

- -w, --warning :: Range of percent of a zone's limit allocated.
Default :: 80

- -c, --critical :: Range of percent of a zone's limit allocated.
Default :: 90

=cut

sub option_spec { return ( 'warning|w=s', 'critical|c=s' ) }

sub defaults { return { warning => '80', critical => '90' } }

sub ranges { return ( 'warning', 'critical' ) }

=head1 METHODS

=head2 check

Does the check.

=cut

sub check {
	my ($self) = @_;

	die( 'not supported on ' . $self->os . "\n" ) if $self->os ne 'freebsd';

	my ( $exit, $output ) = $self->run_command( $NETSTAT, '-m', '--libxo', 'json' );
	return $self->finish( $self->UNKNOWN, $NETSTAT . ' -m exited ' . $exit ) if $exit;
	require JSON;
	my $netstat = eval { JSON->new->decode($output) };
	my $stats   = ref($netstat) eq 'HASH' ? $netstat->{'mbuf-statistics'} : undef;
	return $self->finish( $self->UNKNOWN, $NETSTAT . ' -m gave no mbuf-statistics' ) if ref($stats) ne 'HASH';

	my $file  = $Monitoring::Sneck::Checks::base::STATE_DIR . '/freebsd_mbufs.json';
	my $state = $self->read_state($file);
	return $self->finish( $self->UNKNOWN, 'can not read the state in ' . $file ) if !defined($state);

	my @codes;
	my @parts;
	my @problems;
	my @zone_lines;
	my %new_state;
	foreach my $zone (@ZONES) {
		my $name = $zone->{name};
		my @line_parts;

		if ( defined( $zone->{allocated} ) ) {
			my $in_use    = $stats->{ $zone->{in_use} }    // 0;
			my $allocated = $stats->{ $zone->{allocated} } // 0;
			my $max = defined( $zone->{max_sysctl} ) ? $self->sysctl( $zone->{max_sysctl} ) : $stats->{ $zone->{max} };
			if ($max) {
				my $percent = sprintf( '%.1f', $allocated / $max * 100 );
				push( @codes, $self->threshold_status( $percent, $self->opt('warning'), $self->opt('critical') ) );
				push( @parts, $name . ' ' . $percent . '%' );
				$self->perfdata(
					label    => $zone->{label},
					value    => $percent,
					uom      => '%',
					warning  => $self->opt('warning'),
					critical => $self->opt('critical'),
					min      => 0,
					max      => 100,
				);
			} ## end if ($max)
			push( @line_parts, $in_use . ' in use', $allocated . ' allocated', ( $max ? $max . ' max' : () ) );
		} elsif ( defined( $zone->{in_use} ) ) {
			push( @line_parts, ( $stats->{ $zone->{in_use} } // 0 ) . ' in use' );
		}

		# a count lower than last time is a reboot, so it is only remembered
		foreach my $counter ( [ 'denied', $self->CRITICAL ], [ 'delayed', $self->WARNING ] ) {
			my ( $what, $code ) = @{$counter};
			my $key = $zone->{$what};
			my $now = $stats->{$key} // 0;
			my $was = $state->{$key};
			$new_state{$key} = $now;
			push( @line_parts, $now . ' ' . $what );
			next if !defined($was) || $now <= $was;
			push( @codes,    $code );
			push( @problems, $name . ' ' . ( $now - $was ) . ' ' . $what );
		} ## end foreach my $counter ( [ 'denied', $self->CRITICAL...])

		push( @zone_lines, $name . ', ' . join( ', ', @line_parts ) );
	} ## end foreach my $zone (@ZONES)

	my $problem = $self->write_state( $file, \%new_state );
	return $self->finish( $self->UNKNOWN, $problem ) if defined($problem);

	my $message = join( ', ', @parts );
	$message = $message . ', since the last check ' . join( ', ', @problems ) if defined( $problems[0] );

	return $self->finish( $self->worst(@codes), $message, @zone_lines );
} ## end sub check

1;
