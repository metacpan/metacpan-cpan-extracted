package Monitoring::Sneck::Checks::haproxy;

use 5.014;
use strict;
use warnings;
use File::Slurp qw(read_file);
use parent 'Monitoring::Sneck::Checks::base';

=head1 NAME

Monitoring::Sneck::Checks::haproxy - checks HAProxy's backends, and how many of their servers are down

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    haproxy|perl:haproxy
    haproxy|perl:haproxy -s /var/run/haproxy/admin.sock -b web -b api
    haproxy_lb|perl:haproxy -w 25 -c 50 -x '^stats$'
    haproxy_lb|perl:haproxy -u http://127.0.0.1:8404/stats;csv -U monitor -P /usr/local/etc/sneck/haproxy.pass

=head1 DESCRIPTION

Checks the servers in each of HAProxy's backends, through the stats
CSV, read from its stats socket with show stat, or from its stats page
with --url.

- CRITICAL :: The stats socket or page not answering. A backend with no
servers up. A backend given with --backend not being there. The
percent of a backend's servers down over --critical.

- WARNING :: The percent of a backend's servers down over --warning,
by default any.

- UNKNOWN :: Not being allowed to read the socket, or the page wanting
a login, or what it said not being stats CSV.

Servers in MAINT, DRAIN, or NOLB were put there on purpose, so are not
counted unless --maint is given, but are listed. MAINT (resolution) is
HAProxy failing to resolve the server's name, so is down. UP and no
check are up, and anything else, such as DOWN, is down.

A backend with no servers, such as one that only redirects, is judged
by its own status.

Reading the socket needs a stats socket line in the global section,
and show stat works at any level, such as user.

    stats socket /var/run/haproxy.sock mode 660 level user

The perfdata has, for each backend, its sessions now, and the servers
up and percent down.

=head1 OPTIONS

- -s, --socket :: The stats socket.
Default :: /var/run/haproxy.sock

- -u, --url :: The stats page's CSV, such as
http://127.0.0.1:8404/stats;csv, read in place of --socket.

- -U, --user :: The user to log in to the stats page as.

- --password :: The password for --user. --password-file is better, as
it keeps it out of the process list and the config.

- -P, --password-file :: A file with the password for --user, its first
line.

- --insecure :: Do not check the stats page's certificate.

- --ca-file :: The CA file to check the stats page's certificate
against.

- -b, --backend :: A backend that must be there. May be given more than
once.

- -x, --exclude :: A regex of backends, or backend/server, to skip,
such as '^stats$' or '^web/canary'.

- -m, --maint :: Count servers in MAINT, DRAIN, or NOLB as down.

- -w, --warning :: Range for the percent of a backend's servers down.
Default :: 0

- -c, --critical :: Range for the percent of a backend's servers down.

=cut

sub option_spec {
	return (
		'socket|s=s',        'url|u=s',  'user|U=s',    'password=s',
		'password-file|P=s', 'insecure', 'ca-file=s',   'backend|b=s@',
		'exclude|x=s',       'maint|m',  'warning|w=s', 'critical|c=s'
	);
}

sub defaults { return { socket => '/var/run/haproxy.sock', warning => '0' } }

sub ranges { return ( 'warning', 'critical' ) }

sub validate {
	my ( $self, $options ) = @_;

	my @problems;
	if ( defined( $options->{url} ) && $options->{url} !~ m{\Ahttps?://}i ) {
		push( @problems, '--url must be a http or https URL' );
	}
	push( @problems, '--password and --password-file can not both be given' )
		if defined( $options->{password} ) && defined( $options->{'password-file'} );
	push( @problems, '--password or --password-file needs --user' )
		if ( defined( $options->{password} ) || defined( $options->{'password-file'} ) )
		&& !defined( $options->{user} );
	push( @problems, '--user needs --url' ) if defined( $options->{user} ) && !defined( $options->{url} );
	if ( defined( $options->{exclude} ) && !eval { qr/$options->{exclude}/; 1 } ) {
		push( @problems, '--exclude is not a valid regex' );
	}

	return @problems;
} ## end sub validate

=head1 METHODS

=head2 check

Does the check.

=cut

sub check {
	my ($self) = @_;

	my $fetched = defined( $self->opt('url') ) ? $self->fetch_url : $self->fetch_socket;
	return $fetched->{code} if defined( $fetched->{code} );
	my $rows = $self->parse_stats( $fetched->{csv} );
	if ( !defined($rows) ) {
		my $hint = defined( $self->opt('url') ) ? ', does --url end with ;csv' : '';
		return $self->finish( $self->UNKNOWN, $fetched->{from} . ' did not give stats CSV' . $hint );
	}

	# backends in the order HAProxy lists them, each with its BACKEND row and its server rows,
	# frontends and listeners left out
	my @backend_names;
	my %backends;
	foreach my $row ( @{$rows} ) {
		my $type = $row->{type} // '';
		next if $type ne '1' && $type ne '2';
		my $name = $row->{pxname};
		if ( !defined( $backends{$name} ) ) {
			push( @backend_names, $name );
			$backends{$name} = { row => {}, servers => [] };
		}
		if ( $type eq '1' ) {
			$backends{$name}{row} = $row;
		} else {
			push( @{ $backends{$name}{servers} }, $row );
		}
	} ## end foreach my $row ( @{$rows} )

	my @codes = ( $self->OK );
	my @parts;
	foreach my $wanted ( @{ $self->opt('backend') // [] } ) {
		next if defined( $backends{$wanted} );
		push( @codes, $self->CRITICAL );
		push( @parts, $wanted . ' not there' );
	}

	my $exclude = $self->opt('exclude');
	my ( $backend_count, $servers_up, $servers_counted ) = ( 0, 0, 0 );
	my @maint;
	foreach my $name (@backend_names) {
		next if defined($exclude) && $name =~ /$exclude/;
		$backend_count++;
		my $backend = $backends{$name};
		$self->perfdata( label => $name . '_sessions', value => $backend->{row}{scur} || 0, min => 0 );

		if ( !defined( $backend->{servers}[0] ) ) {
			my $status = $backend->{row}{status} // '';
			if ( $status ne 'UP' ) {
				push( @codes, $self->CRITICAL );
				push( @parts, $name . ' ' . $status );
			}
			next;
		}

		# each down server as "app3 DOWN (L4CON)", with why its check failed if it says
		my ( @up, @down );
		foreach my $server ( @{ $backend->{servers} } ) {
			my $full_name = $name . '/' . $server->{svname};
			next if defined($exclude) && $full_name =~ /$exclude/;
			my $status      = $server->{status} // '';
			my $on_purpose  = $status =~ /\A(?:MAINT|DRAIN|NOLB)/ && $status !~ /resolution/;
			my $why_checked = $server->{check_status} // '';
			if ( $status =~ /\A(?:UP|no check)/ ) {
				push( @up, $server->{svname} );
			} elsif ( $on_purpose && !$self->opt('maint') ) {
				push( @maint, $full_name . ' ' . $status );
			} elsif ( $on_purpose || $why_checked eq '' ) {
				push( @down, $server->{svname} . ' ' . $status );
			} else {
				push( @down, $server->{svname} . ' ' . $status . ' (' . $why_checked . ')' );
			}
		} ## end foreach my $server ( @{ $backend->{servers} } )

		# every server excluded or in maint, so nothing to judge
		my $counted = @up + @down;
		next if !$counted;

		$servers_up      = $servers_up + @up;
		$servers_counted = $servers_counted + $counted;
		my $down_percent = 0 + sprintf( '%.1f', @down / $counted * 100 );
		push( @codes,
			  @up
			? $self->threshold_status( $down_percent, $self->opt('warning'), $self->opt('critical') )
			: $self->CRITICAL );
		push( @parts, $name . ' ' . @down . ' of ' . $counted . ' down: ' . join( ', ', @down ) ) if @down;
		$self->perfdata( label => $name . '_up', value => scalar(@up), min => 0, max => $counted );
		$self->perfdata(
			label    => $name . '_down',
			value    => $down_percent,
			uom      => '%',
			warning  => $self->opt('warning'),
			critical => $self->opt('critical'),
			min      => 0,
			max      => 100,
		);
	} ## end foreach my $name (@backend_names)

	unshift( @parts,
			  $backend_count
			. ' backend'
			. ( $backend_count == 1 ? '' : 's' ) . ', '
			. $servers_up . '/'
			. $servers_counted
			. ' servers up' );
	push( @parts, 'maint: ' . join( ', ', @maint ) ) if defined( $maint[0] );

	return $self->finish( $self->worst(@codes), join( ', ', @parts ) );
} ## end sub check

=head2 fetch_socket

Reads the stats from the socket given with --socket, through show stat,
finishing the check if it can not.

Returns a hash ref of csv, what it said, and from, the socket, if it
worked, or of code, what finish returned, if it did not. Not being
allowed to connect is UNKNOWN, as it is a problem with how the check is
run, and anything else is CRITICAL, as HAProxy is not answering.

    my $fetched = $check->fetch_socket;
    return $fetched->{code} if defined( $fetched->{code} );
    # $fetched is { csv => "# pxname,svname,...\nweb,app1,...\n\n", from => '/var/run/haproxy.sock' }

=cut

sub fetch_socket {
	my ($self) = @_;

	require IO::Socket::UNIX;
	my $path   = $self->opt('socket');
	my $socket = IO::Socket::UNIX->new( Peer => $path );
	if ( !$socket ) {
		my $code = $!{EACCES} ? $self->UNKNOWN : $self->CRITICAL;
		return { code => $self->finish( $code, 'can not connect to ' . $path . ', ' . $! ) };
	}

	syswrite( $socket, "show stat\n" );
	# HAProxy ends it with a empty line, then closes
	my $csv = $self->read_socket( $socket, sub { $_[0] =~ /\n\n\z/ } );
	close($socket);
	return { code => $self->finish( $self->CRITICAL, $path . ' said nothing' ) } if $csv eq '';

	return { csv => $csv, from => $path };
} ## end sub fetch_socket

=head2 fetch_url

Reads the stats from the page given with --url, logging in if --user is
given, finishing the check if it can not.

Returns a hash ref of csv, the page, and from, the URL, if it worked,
or of code, what finish returned, if it did not. A 401 or 403, or a
--password-file that can not be read, is UNKNOWN, as it is a problem
with how the check is run, and anything else is CRITICAL.

    my $fetched = $check->fetch_url;
    return $fetched->{code} if defined( $fetched->{code} );
    # $fetched is { csv => "# pxname,svname,...\n", from => 'http://127.0.0.1:8404/stats;csv' }

=cut

sub fetch_url {
	my ($self) = @_;

	require HTTP::Request;
	my $url     = $self->opt('url');
	my $request = HTTP::Request->new( GET => $url );
	if ( defined( $self->opt('user') ) ) {
		my $password = $self->opt('password');
		if ( defined( $self->opt('password-file') ) ) {
			my $content = read_file( $self->opt('password-file'), err_mode => 'quiet' );
			return {
				code => $self->finish( $self->UNKNOWN, 'can not read ' . $self->opt('password-file') . ', ' . $! ) }
				if !defined($content);
			($password) = split( /\r?\n/, $content );
		}
		$request->authorization_basic( $self->opt('user'), $password // '' );
	} ## end if ( defined( $self->opt('user') ) )

	my $response
		= $self->user_agent( insecure => $self->opt('insecure'), ca_file => $self->opt('ca-file') )->request($request);

	# LWP makes up a 500 when it never got a answer
	if ( ( $response->header('Client-Warning') // '' ) eq 'Internal response' ) {
		my $why = $response->message // 'failed';
		$why =~ s/\s+\z//;
		return { code => $self->finish( $self->CRITICAL, $url . ', ' . $why ) };
	}
	if ( !$response->is_success ) {
		my $code = ( $response->code == 401 || $response->code == 403 ) ? $self->UNKNOWN : $self->CRITICAL;
		return { code => $self->finish( $code, $url . ', ' . $response->status_line ) };
	}

	return { csv => $response->decoded_content // $response->content // '', from => $url };
} ## end sub fetch_url

=head2 parse_stats

Parses HAProxy's stats CSV, as show stat and the stats page's ;csv
give it.

- csv :: The CSV, starting with the "# pxname,svname,..." header.

Returns a array ref of a hash ref for each row, keyed by the header's
column names, with quoted fields unquoted. Returns undef if there is
no header, or it lacks pxname, svname, status, or type, as when given
a error or a HTML page.

    my $rows = $check->parse_stats("# pxname,svname,status,type,\nweb,app1,UP,2,\n\n");
    # [ { pxname => 'web', svname => 'app1', status => 'UP', type => '2' } ]

=cut

sub parse_stats {
	my ( $self, $csv ) = @_;

	my @lines  = split( /\r?\n/, $csv // '' );
	my $header = shift(@lines) // '';
	return undef if $header !~ s/\A# //;
	my @columns = split( /,/, $header );
	my %have    = map { $_ => 1 } @columns;
	foreach my $needed ( 'pxname', 'svname', 'status', 'type' ) {
		return undef if !$have{$needed};
	}

	my @rows;
	foreach my $line (@lines) {
		next if $line eq '';
		# each field is either in quotes, with "" for a quote in it, or runs to the next comma
		my @fields = $line =~ /\G("(?:[^"]|"")*"|[^,]*)(?:,|\z)/g;
		foreach my $field (@fields) {
			$field =~ s/""/"/g if $field =~ s/\A"(.*)"\z/$1/s;
		}
		my %row;
		@row{@columns} = @fields;
		push( @rows, \%row );
	} ## end foreach my $line (@lines)

	return \@rows;
} ## end sub parse_stats

1;
