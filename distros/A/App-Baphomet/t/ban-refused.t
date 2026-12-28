#!perl
# the manager answers a ban with a status of ok once it has passed it on, and
# what each kur made of it is inside the answer... so a ban no kur took has to
# pend and be retried, not be logged as landed
use 5.006;
use strict;
use warnings;
use Test::More;
use File::Temp qw( tempdir );
use File::Path qw( make_path );

BEGIN {
	eval { require Ereshkigal::Client; };
	if ($@) {
		plan skip_all => 'Ereshkigal::Client not available';
	}
}

use App::Baphomet::Galla ();

my $dir = tempdir( CLEANUP => 1 );
make_path( $dir . '/rules/syslog', $dir . '/run', $dir . '/eve' );
open( my $fh, '>', $dir . '/rules/syslog/sshd.yaml' ) || die($!);
print $fh
	"---\nrule_gates:\n  - daemons: [ sshd ]\n  - message_regexp:\n      - 'from %%%%SRC%%%%'\n  - ban_var: [ SRC ]\n";
close($fh);
open( $fh, '>', $dir . '/config.toml' ) || die($!);
print $fh <<"EOC";
run_base_dir = "$dir/run"
tablet_base_dir = "$dir/cache"
rules_dir = "$dir/rules"
ereshkigal_socket = "$dir/nonexistent.sock"
eve_log = "$dir/eve/eve.json"
eve_enable = true

[recidive]
kur = "recidive"
max_score = 1

[kur.sshd]
ban_time = 300

[kur.sshd.authlog]
log = "$dir/log"
parser = "bsd_syslog"
rule = "syslog/sshd"
EOC
close($fh);

# the answer the manager gives per kur asked for, and every line logged
my ( %answers, @asked, @logged );
{
	no warnings 'redefine';
	*Ereshkigal::Client::call = sub {
		my ( $self, $command, $args ) = @_;
		push( @asked, { 'command' => $command, %{$args} } );
		my $answer = $answers{ $args->{kur} };
		return ref($answer) eq 'CODE' ? $answer->($args) : $answer;
	};
	*App::Baphomet::Galla::log_drek = sub { push( @logged, $_[1] ); return; };
}

sub ok_answer {
	my (%kurs) = @_;
	return { 'status' => 'ok', 'result' => { 'kurs' => \%kurs } };
}
my $ok      = { 'status' => 'ok' };
my $refused = { 'status' => 'error', 'error' => 'the firewall said no' };

# a galla with nothing counted yet, the recidive kur taking all it is sent
my $galla;

sub fresh_galla {
	unlink( glob( $dir . '/cache/*' ) );
	unlink( $dir . '/eve/eve.json' );
	$galla   = App::Baphomet::Galla->new( 'config' => $dir . '/config.toml', 'name' => 'sshd' );
	@asked   = ();
	@logged  = ();
	%answers = ( 'recidive' => ok_answer( 'recidive' => { 'ips' => {} } ) );
	return;
}

sub recidive_events {
	open( my $eve_fh, '<', $dir . '/eve/eve.json' ) || return 0;
	my $count = grep { /"recidive":true/ } <$eve_fh>;
	close($eve_fh);
	return $count;
}

#
# the ways a lone kur does not take a ban
#

my %not_taken = (
	'the kur not running'      => ok_answer( 'sshd' => { 'error' => 'not running' } ),
	'the firewall refusing it' => ok_answer( 'sshd' => { 'ips'   => { '192.0.2.7' => $refused } } ),
	'no kur answering at all'  => ok_answer(),
	'the manager rejecting it' => {
		'status' => 'ok',
		'result' => { 'kurs' => { 'sshd' => { 'ips' => {} } }, 'rejected' => { '192.0.2.7' => $refused } },
	},
	'the whole request refused' => { 'status' => 'error', 'error' => 'No such kur instance, "sshd"' },
);
foreach my $case ( sort( keys(%not_taken) ) ) {
	fresh_galla();
	$answers{sshd} = $not_taken{$case};
	$galla->_ban_ip( '192.0.2.7', 300 );

	is( $galla->{pending_bans}{'192.0.2.7'}, 300, $case . '... the ban pends' );
	is( $galla->{stats}{ban_errors},         1,   '... ticks ban_errors' );
	ok( !%{ $galla->{inflight_bans} }, '... is no longer in flight' );
	is( scalar( grep { /^banished 192/ } @logged ), 0, '... and is not logged as banished' );

	$galla->_drain_pending_group( $galla->{pending_bans}, 0 );
	is( $galla->{pending_bans}{'192.0.2.7'}, 300, '... it stays pending while refused' );
	ok( !%{ $galla->{inflight_bans} }, '... and free for the next sweep' );

	$answers{sshd} = ok_answer( 'sshd' => { 'ips' => { '192.0.2.7' => $ok } } );
	$galla->_drain_pending_group( $galla->{pending_bans}, 0 );
	ok( !%{ $galla->{pending_bans} }, '... and lands once the kur takes it' );
	is( scalar( grep { /^banished 192/ } @logged ), 1, '... which is then logged' );
	is( $galla->{stats}{bans},                      1, '... the one determination counted once throughout' );
} ## end foreach my $case ( sort( keys(%not_taken) ) )

fresh_galla();
$answers{sshd} = ok_answer( 'sshd' => { 'error' => 'not running' } );
$galla->_ban_ip( '192.0.2.7', 300 );
ok( scalar( grep { /192\.0\.2\.7 to Kur failed, will retry\.\.\. sshd\.\.\. not running/ } @logged ),
	'the log says which kur and why' );

#
# a batch is judged per address, a kur answering under its own spelling
#

fresh_galla();
$answers{sshd}
	= ok_answer( 'sshd' => { 'ips' => { '192.0.2.7' => $ok, '192.0.2.8' => $refused, '2001:db8::1' => $refused } } );
%{ $galla->{pending_bans} } = map { $_ => 300 } ( '192.0.2.7', '192.0.2.8', '2001:DB8:0::1' );
$galla->_drain_pending_group( $galla->{pending_bans}, 0 );
is( scalar(@asked), 1, 'three pendings went out as one request' );
is_deeply(
	[ sort( keys( %{ $galla->{pending_bans} } ) ) ],
	[ '192.0.2.8', '2001:DB8:0::1' ],
	'the refused of a batch stay pending, the taken one does not'
);
ok( !%{ $galla->{inflight_bans} }, 'and none is left in flight' );
is( $galla->{stats}{ban_errors},                      1, 'the failures of a batch tick once' );
is( scalar( grep { /^retrying 2 pending/ } @logged ), 1, 'and are logged once' );

#
# a gate... landed once a member takes it
#

fresh_galla();
$answers{sshd} = ok_answer( 'one' => { 'ips' => { '192.0.2.7' => $ok } }, 'two' => { 'error' => 'not running' } );
$galla->_ban_ip( '192.0.2.7', 300 );
ok( !%{ $galla->{pending_bans} }, 'a ban one member of a gate took is not sent again' );
is( $galla->{stats}{ban_errors}, 1, 'the member that did not take it is counted' );
is( scalar( grep { /192\.0\.2\.7 landed, but not on every kur.*two\.\.\. not running/ } @logged ),
	1, 'and named in the log' );

fresh_galla();
$answers{sshd} = ok_answer( 'one' => { 'error' => 'not running' }, 'two' => { 'ips' => { '192.0.2.7' => $refused } } );
$galla->_ban_ip( '192.0.2.7', 300 );
ok( exists( $galla->{pending_bans}{'192.0.2.7'} ), 'a ban no member took pends' );
is( $galla->{stats}{ban_errors}, 1, 'as the one failure' );

#
# subnets
#

my $cidr_off = 'CIDR bans are not enabled for this kur';

fresh_galla();
$answers{sshd} = ok_answer( 'sshd' => { 'error' => $cidr_off } );
$galla->_ban_subnet( '192.0.2.0/24', 300, undef, 5, undef );
is( $galla->{pending_cidr_bans}{'192.0.2.0/24'}, 300, 'a CIDR refused by a kur with enable_cidr off pends' );
$answers{sshd} = ok_answer( 'sshd' => { 'cidrs' => { '192.0.2.0/24' => $ok } } );
$galla->_drain_pending_group( $galla->{pending_cidr_bans}, 1 );
ok( !%{ $galla->{pending_cidr_bans} }, 'and lands once it is on' );

my $drop = { 'dropped' => 1, 'reason' => $cidr_off };
fresh_galla();
$answers{sshd} = ok_answer( 'sshd' => $drop );
$galla->_ban_subnet( '192.0.2.0/24', 300, undef, 5, undef );
ok( !%{ $galla->{pending_cidr_bans} } && !%{ $galla->{inflight_bans} },
	'a CIDR the kur silently dropped is not retried' );
is( $galla->{stats}{ban_errors},                                           0, 'nor is it a error' );
is( scalar( grep { /^banished 192/ } @logged ),                            0, 'but it is not logged as banished' );
is( scalar( grep { /^Kur dropped the ban of 192\.0\.2\.0\/24/ } @logged ), 1, 'it is logged as dropped' );

fresh_galla();
$answers{sshd} = ok_answer( 'one' => $drop, 'two' => { 'cidrs' => { '192.0.2.0/24' => $ok } } );
$galla->_ban_subnet( '192.0.2.0/24', 300, undef, 5, undef );
is( scalar( grep { /^banished 192/ } @logged ), 1, 'a member dropping beside one that takes it is banished' );
is( $galla->{stats}{ban_errors},                0, 'and no error, the drop being asked for' );

#
# the recidive escalation, whose event is written on delivery and not retried
#

my %escalations = (
	'taken'   => [ 1, 0, ok_answer( 'recidive' => { 'ips'   => { '192.0.2.7' => $ok } } ) ],
	'refused' => [ 0, 1, ok_answer( 'recidive' => { 'error' => 'not running' } ) ],
);
foreach my $case ( sort( keys(%escalations) ) ) {
	my ( $events, $errors, $answer ) = @{ $escalations{$case} };
	fresh_galla();
	$answers{sshd}     = ok_answer( 'sshd' => { 'ips' => { '192.0.2.7' => $ok } } );
	$answers{recidive} = $answer;
	$galla->_ban_ip( '192.0.2.7', 300 );
	is( recidive_events(),           $events, 'a escalation ' . $case . ' writes ' . $events . ' event(s)' );
	is( $galla->{stats}{ban_errors}, $errors, '... and ticks ' . $errors . ' error(s)' );
	ok( !%{ $galla->{pending_bans} }, '... and pends nothing' );
} ## end foreach my $case ( sort( keys(%escalations) ) )

fresh_galla();
$answers{sshd}     = ok_answer( 'sshd'     => { 'cidrs' => { '192.0.2.0/24' => $ok } } );
$answers{recidive} = ok_answer( 'recidive' => $drop );
$galla->_ban_subnet( '192.0.2.0/24', 300, undef, 5, undef );
is( recidive_events(), 0, 'a escalation the recidive kur dropped writes no event' );

#
# the same over the async client, against a socket
#

SKIP: {
	eval {
		require POE;
		require POE::Component::Server::JSONUnix;
		require POE::Component::Server::JSONUnix::Client;
	};
	if ($@) {
		skip( 'POE::Component::Server::JSONUnix::Client not available', 4 );
	}

	# short, as AF_UNIX paths are bound at 104 chars
	my $socket_dir = tempdir( 'bphXXXXXX', TMPDIR => 1, CLEANUP => 1 );
	fresh_galla();
	$galla->{recidive}          = undef;
	$galla->{ereshkigal_socket} = $socket_dir . '/kur.sock';

	my $up = 0;
	POE::Component::Server::JSONUnix->spawn(
		'socket_path' => $galla->{ereshkigal_socket},
		'alias'       => 'fake_kur',
		'commands'    => {
			'ban' => sub {
				return { 'kurs' =>
						{ 'sshd' => $up ? { 'ips' => { '192.0.2.7' => $ok } } : { 'error' => 'not running' } } };
			},
		},
	);
	$galla->_spawn_kur_client;

	POE::Session->create(
		'inline_states' => {
			'_start' => sub {
				$galla->_ban_ip( '192.0.2.7', 300 );
				$_[ POE::Session::KERNEL() ]->delay( 'refused', 1 );
				return;
			},
			'refused' => sub {
				is( $galla->{pending_bans}{'192.0.2.7'}, 300, 'async, a refused ban pends' );
				ok( !%{ $galla->{inflight_bans} }, 'async, and is no longer in flight' );
				$up = 1;
				$galla->_drain_pending_group( $galla->{pending_bans}, 0 );
				$_[ POE::Session::KERNEL() ]->delay( 'landed', 1 );
				return;
			},
			'landed' => sub {
				ok( !%{ $galla->{pending_bans} }, 'async, and lands on a later sweep' );
				is( scalar( grep { /^banished 192/ } @logged ), 1, 'async, logged once it has' );
				$galla->{kur_client}->shutdown;
				$_[ POE::Session::KERNEL() ]->post( 'fake_kur', 'shutdown' );
				return;
			},
		},
	);
	POE::Kernel->run;
} ## end SKIP:

done_testing();
