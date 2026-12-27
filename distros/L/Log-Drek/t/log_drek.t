#!perl
# what is logged, as syslog gets it... by way of a socket of our own standing in
# for that of syslogd, so nothing is put in the logs of the system
use 5.010;
use strict;
use warnings;
use Test::More;
use File::Temp  qw( tempdir );
use Socket      qw( SOCK_DGRAM );
use Sys::Syslog qw( setlogsock );
use IO::Socket::UNIX;

my $dir    = tempdir( 'ldXXXXXX', TMPDIR => 1, CLEANUP => 1 );
my $syslog = IO::Socket::UNIX->new( Type => SOCK_DGRAM, Local => $dir . '/log' );
if ( !$syslog || !setlogsock( { type => 'unix', path => $dir . '/log' } ) ) {
	plan skip_all => 'can not stand in for syslogd here';
}
$syslog->blocking(0);

# everything logged since last asked, each as "FACILITY LEVEL IDENT PID MESSAGE"
# with ours for the PID when it is. to be asked after anything that has syslog
# opened again, as some systems drop what has not been read from a connection
# once it is closed
sub logged {
	my ( @got, $raw );
	while ( defined( $syslog->recv( $raw, 65536 ) ) && length($raw) ) {
		$raw =~ s/[\n\0]*\z//;
		if ( $raw =~ /\A<(\d+)>\w+ [ \d]\d \d\d:\d\d:\d\d ([^\[:]+)(?:\[(\d+)\])?: (.*)\z/s ) {
			my ( $priority, $ident, $pid, $message ) = ( $1, $2, $3 // 'none', $4 );
			my %facilities = ( 1 => 'user', 2 => 'mail', 3 => 'daemon', 16 => 'local0', 19 => 'local3' );
			push( @got, join( ' ', $facilities{ $priority >> 3 } // $priority >> 3, (qw( emerg alert crit err warning notice info debug ))[ $priority & 7 ], $ident, $pid eq $$ ? 'ours' : $pid, $message ) );
		} else {
			push( @got, 'unreadable ' . $raw );
		}
	} ## end while ( defined( $syslog->recv...))
	return \@got;
} ## end sub logged

{
	package WithIdent;
	use Log::Drek 'log_drek', { ident => 'exampled' };
	sub say_it { return log_drek(@_); }
}
{
	package Another;
	use Log::Drek 'log_drek', { ident => 'other' };
	sub say_it { return log_drek(@_); }
}
{
	package Plain;
	use Log::Drek qw( log_drek );
	sub say_it { return log_drek(@_); }
}
{
	package Elsewhere;
	use Log::Drek 'log_drek', { ident => 'mailer', facility => 'mail' };
	sub say_it { return log_drek(@_); }
}
{
	package OnlyFacility;
	use Log::Drek 'log_drek', { facility => 'local0' };
	sub say_it { return log_drek(@_); }
}
{
	package Nothing;
	use Log::Drek;
}

#
# importing
#

ok( !Nothing->can('log_drek'), 'nothing is exported unless asked for' );
my @refused = (
	[ q{'other_drek'},                     qr/^Log::Drek does not export other_drek at / ],
	[ q{'log_drek', { name => 'x' }},      qr/^Log::Drek has no option name at / ],
	[ q{'log_drek', { ident => '' }},      qr/^The ident for Log::Drek has to be a non-empty string at / ],
	[ q{'log_drek', { ident => undef }},   qr/^The ident for / ],
	[ q{'log_drek', { ident => ['x'] }},   qr/^The ident for / ],
	[ q{'log_drek', { facility => '' }},   qr{^The facility for Log::Drek has to be a non-empty string at } ],
	[ q{'log_drek', { facility => 'x' }},  qr{^The facility for Log::Drek, "x", is not one there is at } ],
	[ q{'log_drek', { facility => 'kern' }}, qr{^The facility for Log::Drek, "kern", is not one there is at } ],
	[ q{'also_print'},                     qr{^Log::Drek does not export also_print at } ],
);
foreach my $case (@refused) {
	my ( $args, $says ) = @{$case};
	ok( !eval( 'package Refused; use Log::Drek ' . $args . '; 1' ), 'refused... ' . $args );
	like( $@, $says, 'and it says why' );
}
is_deeply( logged(), [], 'and importing it logs nothing' );

#
# what is logged
#

my @cases = (
	[ [ 'info', 'started' ],                       'daemon info exampled ours started',      'a message' ],
	[ [ 'err', 'broke' ],                          'daemon err exampled ours broke',         'the level is kept' ],
	[ [ 'warning', 'odd', 42 ],                    'daemon warning exampled ours 42 : odd',  'a tracking int goes ahead of it' ],
	[ [ 'info', 'odd', 0 ],                        'daemon info exampled ours 0 : odd',      'be it 0' ],
	[ [ 'info', 'up', undef, 'exampled-www' ],     'daemon info exampled-www ours up',       'a ident is used' ],
	[ [ 'info', 'again' ],                         'daemon info exampled ours again',        'for only that one' ],
	[ [ undef, 'no level' ],                       'daemon info exampled ours no level',     'no level is info' ],
	[ [ 'bogus', 'a level there is none of' ],     'daemon info exampled ours a level there is none of', 'as is one there is none of' ],
	[ [ '', 'a empty level' ],                     'daemon info exampled ours a empty level', 'and a empty one' ],
	[ [ 'mail', 'a facility' ],                    'daemon info exampled ours a facility',   'and what is no level' ],
	[ [ 'error', 'by its other name' ],            'daemon err exampled ours by its other name', 'error is err' ],
	[ [ 'WARN', 'by its other name' ],             'daemon warning exampled ours by its other name', 'and warn is warning, in any case' ],
	[ [ 'info', 'elsewhere', undef, undef, 'local3' ], 'local3 info exampled ours elsewhere', 'a facility is used' ],
	[ [ 'info', 'again' ],                         'daemon info exampled ours again',        'for only that one' ],
	[ [ 'info', 'where', 7, 'x', 'bogus' ],        'daemon info x ours 7 : where',           'and one there is none of is daemon' ],
	[ [ 'info', 'not the kernel', undef, undef, 'kern' ], 'daemon info exampled ours not the kernel', 'as is kern' ],
	[ [ 'info', "ends in one\n" ],                 'daemon info exampled ours ends in one',  'a newline at the end is removed' ],
	[ [ 'info', '100% %s %m %n' ],                 'daemon info exampled ours 100% %s %m %n', 'a message is not taken for a format' ],
	[ ['info'],                                    'daemon info exampled ours ',             'no message is a empty one' ],
);
foreach my $case (@cases) {
	my ( $args, $wanted, $says ) = @{$case};
	my @given = @{$args};
	is_deeply( [ WithIdent::say_it( @{$args} ) ], [], $says . ', nothing being returned' );
	is_deeply( logged(), [$wanted], 'and it is logged as it should be' );
	is_deeply( $args, \@given, 'what was passed being left as it was' );
}

#
# each package has its own ident, all being the one connection
#

my @got;
WithIdent::say_it( 'info', 'a' );
push( @got, @{ logged() } );
Another::say_it( 'info', 'b' );
push( @got, @{ logged() } );
{
	local $0 = '/usr/local/bin/some_program';
	Plain::say_it( 'info', 'c' );
	Log::Drek::log_drek( 'info', 'd' );
	push( @got, @{ logged() } );
}
Another::say_it( 'info', 'e', undef, 'given' );
push( @got, @{ logged() } );
WithIdent::say_it( 'info', 'f' );
push( @got, @{ logged() } );
is_deeply(
	\@got,
	[
		'daemon info exampled ours a',
		'daemon info other ours b',
		'daemon info some_program ours c',
		'daemon info some_program ours d',
		'daemon info given ours e',
		'daemon info exampled ours f',
	],
	'each package logs under its own ident, or that of the program with none'
);

@got = ();
{
	local $0 = 'some_program';
	foreach my $args ( [ \&Elsewhere::say_it, 'info', 'a' ], [ \&WithIdent::say_it, 'info', 'b' ], [ \&OnlyFacility::say_it, 'info', 'c' ], [ \&Elsewhere::say_it, 'info', 'd', undef, 'x', 'user' ], [ \&Elsewhere::say_it, 'info', 'e' ] ) {
		my ( $say_it, @with ) = @{$args};
		$say_it->(@with);
		push( @got, @{ logged() } );
	}
}
is_deeply(
	\@got,
	[ 'mail info mailer ours a', 'daemon info exampled ours b', 'local0 info some_program ours c', 'user info x ours d', 'mail info mailer ours e' ],
	'and as its own facility'
);

# every one of them is one syslog takes, a message to it not turning up as some
# other. what a system lacks is by another name, so only that they are logged
foreach my $facility ( qw( auth authpriv console cron daemon ftp lpr mail news ntp security syslog user uucp ), map { 'local' . $_ } 0 .. 7 ) {
	WithIdent::say_it( 'notice', 'x', undef, undef, $facility );
	like( join( '', @{ logged() } ), qr{^\S+ notice exampled ours x\z}, 'the facility ' . $facility . ' can be logged as' );
}

#
# something else using syslog
#

WithIdent::say_it( 'info', 'ahead of it' );
logged();
{
	no warnings 'redefine';
	my $opens = 0;
	my $open  = \&Sys::Syslog::openlog;
	local *Log::Drek::openlog = sub { $opens++; return $open->(@_); };
	WithIdent::say_it( 'info', $_ ) foreach ( 1 .. 5 );
	is( $opens, 0, 'syslog is not opened again for each message' );
	is( scalar( @{ logged() } ), 5, 'all of which are logged' );

	Sys::Syslog::openlog( 'theirs', 'pid', 'mail' );
	Sys::Syslog::syslog( 'info', '%s', 'x' );
	Sys::Syslog::closelog();
	logged();
	WithIdent::say_it( 'info', 'after' );
	is_deeply( logged(), ['daemon info exampled ours after'], 'it being closed by something else is noticed' );

	Sys::Syslog::closelog();
	Sys::Syslog::openlog( 'theirs', 'pid', 'mail' );
	Sys::Syslog::syslog( 'info', '%s', 'x' );
	is_deeply( logged(), ['mail info theirs ours x'], 'something else having it open' );
	WithIdent::say_it( 'info', 'after' );
	is_deeply( logged(), ['daemon info exampled ours after'], 'and as some other facility is as well' );
}

#
# opening it. the syslog of the system only takes a ident for a new connection,
# which a socket of our own can not show
#

{
	no warnings 'redefine';
	my @did;
	my $works = 1;
	local *Log::Drek::openlog  = sub { push( @did, 'open ' . join( ' ', @_ ) ); $Sys::Syslog::facility = $_[2]; return 1; };
	local *Log::Drek::closelog = sub { push( @did, 'close' ); $Sys::Syslog::facility = ''; return 1; };
	local *Log::Drek::syslog   = sub { die("broken\n") if !$works; push( @did, $_[2] ); return 1; };

	WithIdent::say_it( 'info', $_, undef, $_ ) foreach ( 'first', 'second' );
	is_deeply(
		\@did,
		[ 'close', 'open first cons,pid daemon', 'first', 'close', 'open second cons,pid daemon', 'second' ],
		'it is closed ahead of being opened as another ident'
	);

	open( my $real_stderr, '>&', \*STDERR ) || die($!);
	close(STDERR);
	$works = 0;
	WithIdent::say_it( 'info', 'lost', undef, 'second' );
	$works = 1;
	open( STDERR, '>&', $real_stderr ) || die($!);
	@did = ();
	WithIdent::say_it( 'info', 'back', undef, 'second' );
	is_deeply( \@did, [ 'close', 'open second cons,pid daemon', 'back' ], 'and is opened again after it did not work' );
	$Sys::Syslog::facility = '';
}

#
# printing as well
#

# runs the passed sub with STDERR going to a file, and returns what was printed
sub printed {
	my ($code) = @_;

	open( my $real_stderr, '>&', \*STDERR ) || die($!);
	close(STDERR);
	open( STDERR, '>', $dir . '/printed' ) || die($!);
	my $lived = eval { $code->(); 1; };
	my $error = $@;
	close(STDERR);
	open( STDERR, '>&', $real_stderr ) || die($!);
	die($error) if !$lived;
	open( my $fh, '<', $dir . '/printed' ) || die($!);
	return join( '', <$fh> );
} ## end sub printed

is( Log::Drek::also_print(), 0, 'printing is not on to begin with' );
is( printed( sub { WithIdent::say_it( 'err', 'quiet' ); } ), '', 'and nothing is' );
is_deeply( logged(), ['daemon err exampled ours quiet'], 'only logged' );

is( Log::Drek::also_print('yes'), 1, 'it can be turned on' );
is( Log::Drek::also_print(),      1, 'and asking leaves it so' );
is(
	printed(
		sub {
			WithIdent::say_it( 'info', "started\n" );
			WithIdent::say_it( 'warn', 'odd', 42 );
			WithIdent::say_it( 'bogus', 'what' );
			WithIdent::say_it( 'info', '100% %s' );
		}
	),
	"exampled info: started\nexampled warning: 42 : odd\nexampled info: what\nexampled info: 100% %s\n",
	'each is printed, as it is logged'
);
is( scalar( @{ logged() } ), 4, 'and is logged as well' );
is( printed( sub { Another::say_it( 'info', 'b' ); } ), "other info: b\n", 'it is for every package' );
logged();

{
	no warnings 'redefine';
	local *Log::Drek::syslog = sub { die("no connection to syslog available\n"); };
	is( printed( sub { WithIdent::say_it( 'err', 'help' ); } ), "exampled err: help\n", 'one syslog does not take is printed only the once' );
}

{
	my @warnings;
	local $SIG{__WARN__} = sub { push( @warnings, $_[0] ); };
	is( printed( sub { WithIdent::say_it( 'info', "caf\x{e9} \x{2013}" ); } ), "exampled info: caf\xc3\xa9 \xe2\x80\x93\n", 'any characters can be printed' );
	is_deeply( [ grep { !/Wide character in/ || /print/ } @warnings ], [], 'with no warning of it' );
	logged();
}

# STDERR being a pipe nothing is reading
{
	my $pid = fork();
	if ( !defined($pid) ) {
		die( 'fork failed... ' . $! );
	}
	if ( !$pid ) {
		pipe( my $reader, my $writer ) || die($!);
		close($reader);
		open( STDERR, '>&', $writer ) || die($!);
		$SIG{PIPE} = 'DEFAULT';
		WithIdent::say_it( 'info', 'x' );
		require POSIX;
		POSIX::_exit( $SIG{PIPE} eq 'DEFAULT' ? 7 : 8 );
	}
	waitpid( $pid, 0 );
	is( $?, 7 << 8, 'STDERR being a pipe nothing reads does not end the program' );
	logged();
}

is( Log::Drek::also_print(0), 0, 'and it can be turned back off' );
is( printed( sub { WithIdent::say_it( 'info', 'quiet' ); } ), '', 'nothing being printed after' );
logged();

#
# a fork
#

WithIdent::say_it( 'info', 'ahead of it' );
logged();
my $pid = fork();
if ( !defined($pid) ) {
	die( 'fork failed... ' . $! );
}
if ( !$pid ) {
	WithIdent::say_it( 'info', 'from the child' );
	require POSIX;
	POSIX::_exit(0);
}
waitpid( $pid, 0 );
WithIdent::say_it( 'info', 'from the parent' );
is_deeply( logged(), [ 'daemon info exampled ' . $pid . ' from the child', 'daemon info exampled ours from the parent' ], 'a child logs with its own PID, over the connection from before the fork' );

#
# the caller is left as it was, and syslog not working is not its problem
#

{
	my $handled = 0;
	local $SIG{__DIE__} = sub { $handled++; };
	eval { die("theirs\n"); };
	$handled = 0;
	WithIdent::say_it( 'bogus', 'x' );
	is( $@,       "theirs\n", 'a error the caller has is left be' );
	is( $handled, 0,          'and its die handler not called' );
	logged();
}

{
	no warnings 'redefine';
	my $broken = 1;
	my $send   = \&Sys::Syslog::syslog;
	local *Log::Drek::syslog = sub { die("no connection to syslog available\n") if $broken; return $send->(@_); };
	my @warnings;
	local $SIG{__WARN__} = sub { push( @warnings, $_[0] ); };

	open( my $real_stderr, '>&', \*STDERR ) || die($!);
	close(STDERR);
	open( STDERR, '>', $dir . '/stderr' ) || die($!);
	my $lived = eval { WithIdent::say_it( 'err', 'help', 7 ); 1; };
	close(STDERR);
	my $lived_closed = eval { WithIdent::say_it( 'err', 'help' ); 1; };
	open( STDERR, '>&', $real_stderr ) || die($!);

	ok( $lived, 'syslog not working does not die' );
	open( my $fh, '<', $dir . '/stderr' ) || die($!);
	is( join( '', <$fh> ), "exampled err: 7 : help\n", 'the message going to STDERR' );
	ok( $lived_closed, 'nor does it with STDERR closed' );
	is_deeply( \@warnings, [], 'or warn' );

	$broken = 0;
	WithIdent::say_it( 'info', 'back' );
	is_deeply( logged(), ['daemon info exampled ours back'], 'and once it works again so does this' );
}

done_testing;
