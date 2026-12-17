package Monitoring::Sneck::Checks::freebsd_netisr_drops;

use 5.014;
use strict;
use warnings;
use parent 'Monitoring::Sneck::Checks::base';

=head1 NAME

Monitoring::Sneck::Checks::freebsd_netisr_drops - checks for packets FreeBSD's netisr queues dropped

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# netstat. Set by tests.
our $NETSTAT = '/usr/bin/netstat';

=head1 SYNOPSIS

    netisr_drops|perl:freebsd_netisr_drops
    netisr_drops_router|perl:freebsd_netisr_drops -w 100 -c 1000
    netisr_drops_no_rtsock|perl:freebsd_netisr_drops -x '^rtsock\z'

=head1 DESCRIPTION

Counts the packets dropped since the last run because a netisr queue
was full, going by netstat -Q --libxo json. Packets that are not
dispatched directly, such as IP with the deferred dispatch policy or
anything coming through a tunnel or netgraph, wait in these queues,
and a full one drops them with nothing logged.

The drops are added up by protocol over every workstream, one for
each netisr thread. A queue that is often full can be made longer
with net.isr.defaultqlimit or the protocol's own sysctl, such as
net.inet.ip.intr_queue_maxlen.

The counts are kept in a state file, see
L<Monitoring::Sneck::Checks::base/read_state>, so the first run has
nothing to compare to and is OK. A protocol with fewer drops than last
time, as after a reboot, or one that was not there last time, is only
remembered.

- CRITICAL :: Drops over --critical.

- WARNING :: Drops over --warning.

- UNKNOWN :: Not being FreeBSD, netstat failing or giving JSON without
workstreams, or the state not being readable or writable.

- OK :: Everything else.

The status line names each protocol that dropped, with how many. A
line for each follows it, with its queue limit and the longest its
queue has been since boot.

=head1 OPTIONS

- -x, --exclude :: A regex for protocols to leave out, such as ip or
rtsock. May be given more than once.

- -w, --warning :: Range for the drops of all checked protocols since
the last run.
Default :: 0

- -c, --critical :: Range for the drops of all checked protocols since
the last run.

=cut

sub option_spec { return ( 'exclude|x=s@', 'warning|w=s', 'critical|c=s' ) }

sub defaults { return { warning => '0' } }

sub ranges { return ( 'warning', 'critical' ) }

# Returns a problem for each --exclude that is not a valid regex, as base's validate.
sub validate {
	my ( $self, $options ) = @_;

	my @problems;
	foreach my $regex ( @{ $options->{exclude} // [] } ) {
		push( @problems, '--exclude "' . $regex . '" is not a valid regex' ) if !eval { qr/$regex/; 1 };
	}

	return @problems;
} ## end sub validate

=head1 METHODS

=head2 check

Does the check.

=cut

sub check {
	my ($self) = @_;

	die( 'not supported on ' . $self->os . "\n" ) if $self->os ne 'freebsd';

	my ( $exit, $output ) = $self->run_command( $NETSTAT, '-Q', '--libxo', 'json' );
	return $self->finish( $self->UNKNOWN, $NETSTAT . ' -Q exited ' . $exit ) if $exit;
	require JSON;
	my $netisr      = eval { JSON->new->decode($output)->{netisr} };
	my $workstreams = ref($netisr) eq 'HASH' ? $netisr->{workstream} : undef;
	return $self->finish( $self->UNKNOWN, $NETSTAT . ' -Q gave no workstreams' )
		if ref($workstreams) ne 'ARRAY' || !@{$workstreams};

	# by protocol, { drops => 12, watermark => 256 }, drops added up over the workstreams
	my %by_protocol;
	foreach my $workstream ( @{$workstreams} ) {
		foreach my $work ( @{ $workstream->{work} // [] } ) {
			my $totals = $by_protocol{ $work->{name} } //= { drops => 0, watermark => 0 };
			$totals->{drops}     = $totals->{drops} + ( $work->{'queue-drops'} // 0 );
			$totals->{watermark} = $work->{watermark} if ( $work->{watermark} // 0 ) > $totals->{watermark};
		}
	}
	foreach my $protocol ( @{ $netisr->{protocol} // [] } ) {
		$by_protocol{ $protocol->{name} }{limit} = $protocol->{'queue-limit'} if $by_protocol{ $protocol->{name} };
	}

	my $file  = $Monitoring::Sneck::Checks::base::STATE_DIR . '/freebsd_netisr_drops.json';
	my $state = $self->read_state($file);
	return $self->finish( $self->UNKNOWN, 'can not read the state in ' . $file ) if !defined($state);
	my $problem = $self->write_state( $file, { map { $_ => $by_protocol{$_}{drops} } keys(%by_protocol) } );
	return $self->finish( $self->UNKNOWN, $problem ) if defined($problem);

	my @excludes = @{ $self->opt('exclude') // [] };
	my @checked;
	foreach my $name ( sort( keys(%by_protocol) ) ) {
		push( @checked, $name ) if !grep { $name =~ /$_/ } @excludes;
	}
	my $protocols_checked = scalar(@checked) . ' protocol' . ( @checked == 1 ? '' : 's' );
	return $self->finish( $self->OK, 'first check, ' . $protocols_checked ) if !%{$state};

	my $drops = 0;
	my @parts;
	my @protocol_lines;
	foreach my $name (@checked) {
		my $was = $state->{$name};
		next if !defined($was) || $by_protocol{$name}{drops} <= $was;
		my $new = $by_protocol{$name}{drops} - $was;
		$drops = $drops + $new;
		push( @parts, $name . ' ' . $new );
		push( @protocol_lines,
				  $name . ', '
				. $new
				. ' dropped, queue limit '
				. ( $by_protocol{$name}{limit} // 'unknown' )
				. ', high water mark '
				. $by_protocol{$name}{watermark} );
	} ## end foreach my $name (@checked)

	$self->perfdata(
		label    => 'drops',
		value    => $drops,
		warning  => $self->opt('warning'),
		critical => $self->opt('critical'),
		min      => 0,
	);
	my $message = $drops . ' drops since the last check in ' . $protocols_checked;
	$message = $message . ', ' . join( ', ', @parts ) if defined( $parts[0] );

	return $self->finish( $self->threshold_status( $drops, $self->opt('warning'), $self->opt('critical') ),
		$message, @protocol_lines );
} ## end sub check

1;
