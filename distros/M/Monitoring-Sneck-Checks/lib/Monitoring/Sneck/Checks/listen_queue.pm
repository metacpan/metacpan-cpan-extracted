package Monitoring::Sneck::Checks::listen_queue;

use 5.014;
use strict;
use warnings;
use parent 'Monitoring::Sneck::Checks::base';

=head1 NAME

Monitoring::Sneck::Checks::listen_queue - checks how full listen queues are, and if they overflowed

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# netstat, for FreeBSD. Set by tests.
our $NETSTAT = '/usr/bin/netstat';

# ss, for Linux. Set by tests.
our $SS = '/usr/bin/ss';

=head1 SYNOPSIS

    listen_queue|perl:listen_queue
    listen_queue_fpm|perl:listen_queue -s 'php-fpm' -w 50 -c 75
    listen_queue_web|perl:listen_queue -s ':(?:80|443)\z' -C 0

=head1 DESCRIPTION

Checks how many connections are waiting to be accepted on each
listening TCP and unix socket, against its backlog. A full queue means
the daemon is not accepting fast enough, and new connections are
dropped or time out.

The kernel also counts each time a TCP listen queue overflowed. That
count is kept in a state file, see
L<Monitoring::Sneck::Checks::base/read_state>, and the rise since the
last run is checked against --overflow-warning and
--overflow-critical. It is for the whole box, unix sockets not
included, so --socket and --exclude do not change it.

- FreeBSD :: The queues come from netstat -Lan, as text, as its libxo
JSON crashes for inet sockets on 15.0. The overflows come from
listen-queue-overflows in netstat -sp tcp --libxo json.

- Linux :: The queues come from ss -Hlntx, Recv-Q being the queue and
Send-Q the backlog. The overflows come from ListenOverflows in
/proc/net/netstat.

Sockets are named by their protocol and address, with the port after
a colon, such as "tcp4 *:80", "tcp6 [::1]:6980", or
"unix /var/run/php-fpm.sock" on FreeBSD, and "tcp 0.0.0.0:22",
"tcp [::]:443", or "unix /run/php/php-fpm.sock" on Linux.

- CRITICAL :: A socket's queue over --critical percent of its backlog,
or overflows over --overflow-critical.

- WARNING :: A socket's queue over --warning percent of its backlog,
or overflows over --overflow-warning.

- UNKNOWN :: Not being FreeBSD or Linux, netstat or ss failing, no
sockets after --socket and --exclude, or the state not being readable
or writable.

- OK :: Everything else.

The status line has how many sockets were checked and the fullest one,
then any over --warning and the overflows. A line follows for each
socket with anything queued.

=head1 OPTIONS

- -s, --socket :: A regex socket names must match to be checked. May
be given more than once, matching any is enough.

- -x, --exclude :: A regex for sockets to leave out. May be given more
than once.

- -w, --warning :: Range of percent of a socket's backlog queued.
Default :: 80

- -c, --critical :: Range of percent of a socket's backlog queued.
Default :: 90

- -W, --overflow-warning :: Range for TCP listen queue overflows since
the last run.
Default :: 0

- -C, --overflow-critical :: Range for TCP listen queue overflows since
the last run.

=cut

sub option_spec {
	return (
		'socket|s=s@',  'exclude|x=s@',         'warning|w=s',
		'critical|c=s', 'overflow-warning|W=s', 'overflow-critical|C=s'
	);
}

sub defaults { return { warning => '80', critical => '90', 'overflow-warning' => '0' } }

sub ranges { return ( 'warning', 'critical', 'overflow-warning', 'overflow-critical' ) }

# Returns a problem for each --socket or --exclude that is not a valid regex, as base's validate.
sub validate {
	my ( $self, $options ) = @_;

	my @problems;
	foreach my $name ( 'socket', 'exclude' ) {
		foreach my $regex ( @{ $options->{$name} // [] } ) {
			push( @problems, '--' . $name . ' "' . $regex . '" is not a valid regex' ) if !eval { qr/$regex/; 1 };
		}
	}

	return @problems;
} ## end sub validate

=head1 METHODS

=head2 check

Does the check.

=cut

sub check {
	my ($self) = @_;

	my ( $all_sockets, $overflows );
	if ( $self->os eq 'freebsd' ) {
		( $all_sockets, $overflows ) = $self->freebsd_listen_queues;
	} elsif ( $self->os eq 'linux' ) {
		( $all_sockets, $overflows ) = $self->linux_listen_queues;
	} else {
		die( 'not supported on ' . $self->os . "\n" );
	}

	my @want     = @{ $self->opt('socket')  // [] };
	my @excludes = @{ $self->opt('exclude') // [] };
	my @sockets;
	foreach my $socket ( @{$all_sockets} ) {
		next if @want && !grep { $socket->{name} =~ /$_/ } @want;
		next if grep           { $socket->{name} =~ /$_/ } @excludes;
		push( @sockets, $socket );
	}
	return $self->finish( $self->UNKNOWN, 'no listening sockets found' ) if !defined( $sockets[0] );

	my $file  = $Monitoring::Sneck::Checks::base::STATE_DIR . '/listen_queue.json';
	my $state = $self->read_state($file);
	return $self->finish( $self->UNKNOWN, 'can not read the state in ' . $file ) if !defined($state);
	my $problem = $self->write_state( $file, { overflows => $overflows } );
	return $self->finish( $self->UNKNOWN, $problem ) if defined($problem);

	my @codes;
	my @too_full;
	my @socket_lines;
	my $fullest;
	foreach my $socket (@sockets) {
		$socket->{percent} = $socket->{backlog} ? sprintf( '%.1f', $socket->{queued} / $socket->{backlog} * 100 ) : 0;
		$socket->{text}    = $socket->{name} . ' ' . $socket->{queued} . ' of ' . $socket->{backlog};
		my $code = $self->threshold_status( $socket->{percent}, $self->opt('warning'), $self->opt('critical') );
		push( @codes,        $code );
		push( @too_full,     $socket->{text} )                                   if $code != $self->OK;
		push( @socket_lines, $socket->{text} . ', ' . $socket->{percent} . '%' ) if $socket->{queued};
		$fullest = $socket if !defined($fullest) || $socket->{percent} > $fullest->{percent};
	}
	$self->perfdata(
		label    => 'fullest',
		value    => $fullest->{percent},
		uom      => '%',
		warning  => $self->opt('warning'),
		critical => $self->opt('critical'),
		min      => 0,
		max      => 100,
	);

	my @parts = (
		scalar(@sockets) . ' socket' . ( @sockets == 1 ? '' : 's' ),
		'fullest ' . $fullest->{text} . ' (' . $fullest->{percent} . '%)'
	);
	push( @parts, 'over the limit ' . join( ', ', @too_full ) ) if defined( $too_full[0] );

	# a count lower than last time is a reboot, so it is only remembered
	if ( defined( $state->{overflows} ) && $overflows >= $state->{overflows} ) {
		my $new_overflows = $overflows - $state->{overflows};
		push(
			@codes,
			$self->threshold_status(
				$new_overflows,
				$self->opt('overflow-warning'),
				$self->opt('overflow-critical')
			)
		);
		push( @parts, $new_overflows . ' overflows since the last check' );
		$self->perfdata(
			label    => 'overflows',
			value    => $new_overflows,
			warning  => $self->opt('overflow-warning'),
			critical => $self->opt('overflow-critical'),
			min      => 0,
		);
	} ## end if ( defined( $state->{overflows} ) && $overflows...)

	return $self->finish( $self->worst(@codes), join( ', ', @parts ), @socket_lines );
} ## end sub check

=head2 freebsd_listen_queues

Returns the listening sockets and the TCP listen queue overflows since
boot on FreeBSD, as the check wants them...

    (
        [ { name => 'tcp4 *:80', queued => 2, backlog => 128 }, ... ],
        17,
    )

The sockets come from the text of netstat -Lan, a line such as
"tcp4  2/0/128  *.80", with the address and port rejoined with a
colon, IPv6 addresses in brackets. Unix sockets keep their path. The
overflows come from netstat -sp tcp --libxo json.

Dies if either netstat fails, or the overflows are not in its JSON.

=cut

sub freebsd_listen_queues {
	my ($self) = @_;

	my ( $exit, $output ) = $self->run_command( $NETSTAT, '-Lan' );
	die( $NETSTAT . ' -Lan exited ' . $exit . "\n" ) if $exit;
	my @sockets;
	foreach my $line ( split( /\n/, $output ) ) {
		# proto, qlen/incqlen/maxqlen, then the address, which for unix sockets may have spaces
		my ( $protocol, $queued, $backlog, $address ) = $line =~ m{\A(\S+)\s+([0-9]+)/[0-9]+/([0-9]+)\s+(.*?)\s*\z}
			or next;
		if ( $protocol ne 'unix' && $address =~ /\A(.*)\.([0-9]+|\*)\z/ ) {
			my ( $host, $port ) = ( $1, $2 );
			$address = ( $host =~ /:/ ? '[' . $host . ']' : $host ) . ':' . $port;
		}
		push( @sockets, { name => $protocol . ' ' . $address, queued => $queued, backlog => $backlog } );
	} ## end foreach my $line ( split( /\n/, $output ) )

	my ( $stats_exit, $stats_output ) = $self->run_command( $NETSTAT, '-sp', 'tcp', '--libxo', 'json' );
	die( $NETSTAT . ' -sp tcp exited ' . $stats_exit . "\n" ) if $stats_exit;
	require JSON;
	my $overflows = eval { JSON->new->decode($stats_output)->{statistics}{tcp}{'listen-queue-overflows'} };
	die( $NETSTAT . ' -sp tcp gave no listen-queue-overflows' . "\n" ) if !defined($overflows);

	return ( \@sockets, $overflows );
} ## end sub freebsd_listen_queues

=head2 linux_listen_queues

Returns the listening sockets and the TCP listen queue overflows since
boot on Linux, the same as L</freebsd_listen_queues>.

The sockets come from ss -Hlntx, a line such as
"tcp LISTEN 2 4096 0.0.0.0:22 0.0.0.0:*", Recv-Q being the queue and
Send-Q the backlog. u_str and u_seq are named unix. The overflows are
ListenOverflows from the TcpExt lines of /proc/net/netstat.

Dies if ss fails, or ListenOverflows is not there.

=cut

sub linux_listen_queues {
	my ($self) = @_;

	my ( $exit, $output ) = $self->run_command( $SS, '-Hlntx' );
	die( $SS . ' -Hlntx exited ' . $exit . "\n" ) if $exit;
	my @sockets;
	foreach my $line ( split( /\n/, $output ) ) {
		my ( $netid, $socket_state, $queued, $backlog, $address ) = split( ' ', $line );
		next if !defined($address) || $socket_state ne 'LISTEN';
		my $protocol = $netid =~ /\Au_/ ? 'unix' : $netid;
		push( @sockets, { name => $protocol . ' ' . $address, queued => $queued, backlog => $backlog } );
	}

	# a line of names, then one of values, both starting with TcpExt:
	my @tcp_ext = grep { /\ATcpExt:/ } split( /\n/, $self->proc_file('net/netstat') );
	my %stats;
	if ( defined( $tcp_ext[1] ) ) {
		@stats{ split( ' ', $tcp_ext[0] ) } = split( ' ', $tcp_ext[1] );
	}
	die( 'no ListenOverflows in /proc/net/netstat' . "\n" ) if !defined( $stats{ListenOverflows} );

	return ( \@sockets, $stats{ListenOverflows} );
} ## end sub linux_listen_queues

1;
