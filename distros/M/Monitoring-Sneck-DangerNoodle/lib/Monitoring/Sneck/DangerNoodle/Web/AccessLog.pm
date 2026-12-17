package Monitoring::Sneck::DangerNoodle::Web::AccessLog;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Mojo::Base 'Mojolicious::Plugin';
use File::Spec;
use Fcntl qw(O_WRONLY O_APPEND O_CREAT);
use POSIX qw(strftime);

=head1 NAME

Monitoring::Sneck::DangerNoodle::Web::AccessLog - combined HTTP access log for the endpoint

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    $app->plugin( 'Monitoring::Sneck::DangerNoodle::Web::AccessLog' => { dir => '/var/log/dangernoodle' } );

=head1 DESCRIPTION

Writes a line per request in the Apache combined log format to
C<$dir/access.log-$date>, C<$date> being the local date as
C<YYYY-MM-DD>, so a new file is started each day.

    192.0.2.10 - www:web:web-01 [22/Oct/2026:18:23:07 -0500] "POST /api/v1/poll HTTP/1.1" 200 13 "-" "Mojolicious (Perl)"

- host :: The client address. Behind a reverse proxy, this is the proxy
unless C<MOJO_TRUSTED_PROXIES> or C<MOJO_REVERSE_PROXY> is set. See
L<Monitoring::Sneck::DangerNoodle::Web/REVERSE PROXY>.

- user :: The full name of the agent once it has authenticated,
otherwise C<->.

- time :: When the request came in.

- request, status, bytes, referer, user agent :: As in Apache's
combined format. Bytes is the response body, or C<-> if empty. A
WebSocket is logged when it is upgraded, with the status 101.

Quotes, backslashes, and control characters in the request, referer,
and user agent are escaped, so a line cannot be split or faked.

Each prefork worker opens the file itself in append mode and writes each
line in one write, so lines from different workers do not mix. If the
file cannot be opened, a warning is logged via the app log and the
request is not logged, but is otherwise unaffected.

Files older than C<keep> days are removed each time a worker opens a new
file, which is on its first request and when the date changes.

=head1 OPTIONS

- dir :: The dir to write to. Must exist and be writable. Required.

- keep :: Days of files to keep, counting today. 0 keeps them forever.
Default :: 0

=cut

my @MONTHS = qw(Jan Feb Mar Apr May Jun Jul Aug Sep Oct Nov Dec);

sub register {
	my ( $self, $app, $conf ) = @_;

	if ( !defined( $conf->{dir} ) || $conf->{dir} eq '' ) {
		die('"dir" not specified');
	}
	if ( defined( $conf->{keep} ) && $conf->{keep} !~ /\A[0-9]+\z/ ) {
		die('"keep" must be a number of days');
	}

	my %state = ( dir => $conf->{dir}, keep => $conf->{keep} // 0, log => $app->log );

	$app->hook(
		after_build_tx => sub {
			my ($tx) = @_;
			my $start = time;
			$tx->on(
				finish => sub {
					my ($finished) = @_;
					_write( \%state, format_line( $finished, $start ), $start );
				}
			);
		}
	);

	# The transaction outlives the controller, so keep who authenticated
	# on it for the finish event. For a WebSocket, that is the handshake.
	$app->hook(
		after_dispatch => sub {
			my ($c) = @_;
			my $tx = $c->tx;
			$tx = $tx->handshake if $tx->is_websocket;
			$tx->{'dangernoodle.access_user'} = $c->stash('full_name');
		}
	);

	return;
} ## end sub register

=head1 FUNCTIONS

=head2 format_line

Returns the combined log line, newline included, for a finished
transaction. The second arg is the epoch time the request came in.

    my $line = format_line( $tx, $start );

=cut

sub format_line {
	my ( $tx, $start ) = @_;

	# For a WebSocket, the request, response, and user are on the handshake.
	$tx = $tx->handshake if $tx->is_websocket;
	my $req  = $tx->req;
	my $res  = $tx->res;
	my $user = $tx->{'dangernoodle.access_user'};

	my $request = join( ' ', $req->method // '-', $req->url->path_query, 'HTTP/' . ( $req->version // '1.1' ) );

	return sprintf(
		qq{%s - %s [%s] "%s" %s %s "%s" "%s"\n},
		$tx->remote_address // '-',
		_escape( $user // '-' ),
		_time($start),
		_escape($request),
		$res->code // '-',
		$res->body_size || '-',
		_escape( $req->headers->referrer   // '-' ),
		_escape( $req->headers->user_agent // '-' ),
	);
} ## end sub format_line

=head2 file_name

Returns the name of the log file for an epoch time, in local time.

    file_name(1792700587);    # 'access.log-2026-10-22'

=cut

sub file_name {
	my ($time) = @_;

	return 'access.log-' . strftime( '%Y-%m-%d', localtime($time) );
}

=head2 prune

Removes access log files in a dir, keeping C<keep> days of files, the
day of C<time> counting as the first. Only files named like
C<access.log-YYYY-MM-DD> are looked at. Returns the number removed.

- dir :: The log dir.

- keep :: Days to keep. 0 removes nothing.

- time :: Epoch time to count back from. Default :: now

    prune( '/var/log/dangernoodle', 365 );

=cut

sub prune {
	my ( $dir, $keep, $time ) = @_;

	return 0 if !$keep;
	$time //= time;

	# Noon of the oldest day kept, so DST changes do not shift the date.
	my @local_time  = localtime($time);
	my $day         = $local_time[3];
	my $month       = $local_time[4];
	my $year        = $local_time[5];
	my $noon        = POSIX::mktime( 0, 0, 12, $day - $keep + 1, $month, $year );
	my $oldest_kept = file_name($noon);

	my $dh;
	if ( !opendir( $dh, $dir ) ) {
		return 0;
	}
	my @old;
	foreach my $entry ( readdir($dh) ) {
		next if $entry !~ /\Aaccess\.log-[0-9]{4}-[0-9]{2}-[0-9]{2}\z/;
		next if $entry ge $oldest_kept;
		push( @old, $entry );
	}
	closedir($dh);

	# Another worker may have removed it already, so only count the ones
	# actually removed here.
	my $removed = 0;
	foreach my $old_file (@old) {
		if ( unlink( File::Spec->catfile( $dir, $old_file ) ) ) {
			$removed++;
		}
	}

	return $removed;
} ## end sub prune

# _write
#
# Appends a line to the log file for the given time, opening it first if
# the date changed since the last line or nothing is open yet.
#
# Args...
#   - state :: Hash ref with dir, the log dir, keep, days of files to
#     keep, and log, the Mojo::Log of the app for warnings. The open file
#     is kept in it as name and fh. Old files are pruned when a new one is
#     opened.
#   - line :: The line to write, newline included.
#   - time :: Epoch time picking which day's file to use.
#
# Returns nothing. On failure warns via the app log, once per file name,
# and drops the line.
#
# Example...
#   _write( \%state, qq{192.0.2.10 - - [...] "GET / HTTP/1.1" 404 - "-" "-"\n}, time );
sub _write {
	my ( $state, $line, $time ) = @_;

	my $name = file_name($time);
	if ( !defined( $state->{name} ) || $state->{name} ne $name ) {
		close( $state->{fh} ) if defined( $state->{fh} );
		$state->{fh}   = undef;
		$state->{name} = $name;
		prune( $state->{dir}, $state->{keep}, $time );
		my $path = File::Spec->catfile( $state->{dir}, $name );
		if ( sysopen( my $fh, $path, O_WRONLY | O_APPEND | O_CREAT, 0640 ) ) {
			$state->{fh} = $fh;
		} else {
			$state->{log}->warn( 'can not open the access log "' . $path . '": ' . $OS_ERROR );
		}
	} ## end if ( !defined( $state->{name} ) || $state->...)

	return if !defined( $state->{fh} );

	if ( !defined( syswrite( $state->{fh}, $line ) ) ) {
		$state->{log}->warn( 'can not write to the access log "' . $state->{name} . '": ' . $OS_ERROR );
	}

	return;
} ## end sub _write

# _time
#
# Formats a epoch time as a combined log timestamp in local time. Month
# names are not taken from the locale, so they are always English.
#
# Args...
#   - time :: Epoch time.
#
# Returns the string, without the brackets.
#
# Example...
#   _time(1792700587);    # '22/Oct/2026:18:23:07 -0500'
sub _time {
	my ($time) = @_;

	my @local_time = localtime($time);
	my $second     = $local_time[0];
	my $minute     = $local_time[1];
	my $hour       = $local_time[2];
	my $day        = $local_time[3];
	my $month      = $local_time[4];
	my $year       = $local_time[5] + 1900;
	my $zone       = strftime( '%z', @local_time );

	return sprintf( '%02d/%s/%d:%02d:%02d:%02d %s', $day, $MONTHS[$month], $year, $hour, $minute, $second, $zone );
} ## end sub _time

# _escape
#
# Escapes a value for a quoted field, as Apache does, so it can not end
# the field early or split the line.
#
# Args...
#   - value :: The string.
#
# Returns it with " and \ backslashed, and control characters and bytes
# over 0x7e as \xHH.
#
# Example...
#   _escape(qq{curl "x"\n});    # 'curl \"x\"\x0a'
sub _escape {
	my ($value) = @_;

	$value =~ s/(["\\])/\\$1/g;
	$value =~ s/([^\x20-\x7e])/sprintf( '\\x%02x', ord($1) )/ge;

	return $value;
}

1;
