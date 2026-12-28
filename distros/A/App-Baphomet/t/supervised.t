#!perl
# the children run for real... the manager starting, restarting, and stopping
# gallas, and a galla the journalctl of a journal watcher, with scripts standing
# in for both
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

use POE;
use App::Baphomet        ();
use App::Baphomet::Galla ();

my $dir = tempdir( CLEANUP => 1 );
make_path( $dir . '/rules/syslog', $dir . '/run', $dir . '/tablets' );

# what was logged, as "LEVEL MESSAGE", and each journal line handled
my ( @said, @handled );
{
	no warnings 'redefine';
	*App::Baphomet::log_drek            = sub { push( @said, $_[0] . ' ' . $_[1] ); return; };
	*App::Baphomet::Galla::log_drek     = *App::Baphomet::log_drek;
	*App::Baphomet::Galla::_handle_line = sub { push( @handled, join( ' ', @_[ 1, 3 ], $_[2] =~ /"n":(\d+)/, $_[0]{journal_cursors}{ $_[1] }, $poe_kernel->alias_list ) ); return; };
}

sub script {
	my ( $name, $body ) = @_;

	open( my $fh, '>', $dir . '/' . $name ) || die($!);
	print $fh "#!/bin/sh\n" . $body;
	close($fh);
	chmod( 0755, $dir . '/' . $name ) || die($!);
	return;
}

# how many of what was logged match
sub logged {
	my ($re) = @_;
	return scalar( grep { $_ =~ $re } @said );
}

# waits for the passed sub to be true, then goes on to the next one, each being
# a array ref of what to wait for and what to then do. a wait of over twenty
# seconds is given up on, and what comes after is tested as it is
sub in_steps {
	my @steps = @_;

	my $tries = 0;
	POE::Session->create(
		'inline_states' => {
			'_start' => sub { $_[KERNEL]->yield('step'); },
			'step'   => sub {
				my ( $ready, $then ) = @{ $steps[0] };
				if ( !$ready->() && $tries++ < 200 ) {
					$_[KERNEL]->delay( 'step' => 0.1 );
					return;
				}
				$tries = 0;
				shift(@steps);
				$then->();
				if (@steps) {
					$_[KERNEL]->yield('step');
				}
			},
		}
	);
	return;
} ## end sub in_steps

my $group = getgrgid( ( split( /\s+/, $) ) )[0] );
open( my $config_fh, '>', $dir . '/config.toml' ) || die($!);
print $config_fh <<"EOC";
run_base_dir = "$dir/run"
tablet_base_dir = "$dir/tablets"
rules_dir = "$dir/rules"
socket_group = "$group"
ereshkigal_socket = "$dir/none.sock"
galla_bin = "$dir/galla"
journalctl_bin = "$dir/journalctl"
timeout = 1

[kur.dies]
[kur.dies.auth]
log = "$dir/log"
rule = "syslog/bad"

[kur.stubborn]
[kur.stubborn.auth]
log = "$dir/log"
rule = "syslog/bad"

[kur.journal]
[kur.journal.auth]
journal = [ "_COMM=sshd" ]
rule = "syslog/bad"
EOC
close($config_fh);
open( my $rule_fh, '>', $dir . '/rules/syslog/bad.yaml' ) || die($!);
print $rule_fh "---\nrule_gates:\n  - daemons: [ sshd ]\n  - message_regexp:\n      - 'bad from %%%%SRC%%%%'\n  - ban_var: [ SRC ]\n";
close($rule_fh);

#
# the manager and its gallas. dies says a thing on each output and exits,
# stubborn takes no notice of a TERM, and journal is well behaved
#

script( 'galla', <<'EOS' );
case "$3" in
	dies) echo out words; echo last words >&2; exit 3 ;;
	stubborn) trap '' TERM; while :; do sleep 1; done ;;
	journal) exec sleep 300 ;;
esac
EOS

my $baphomet = App::Baphomet->new( 'config' => $dir . '/config.toml' );
my ( $status, $stopped_at );
in_steps(
	[
		sub { return logged(qr/galla "dies" died/) == 2; },
		sub {
			$status = $baphomet->_cmd_status->{gallas};
			# the third start is two seconds off, so this has it stopped with a
			# restart waiting
			$stopped_at = time;
			$poe_kernel->post( 'baphomet_manager', 'stop_all' );
		}
	],
);
{
	# all of start_server but the socket server, which needs a peer to auth
	no warnings 'redefine';
	local *POE::Component::Server::JSONUnix::spawn = sub { return bless( {}, 'NoServer' ); };
	$baphomet->start_server;
}
my $took = time - $stopped_at;

my $command = quotemeta( $dir . '/galla --foreground --name dies --config ' . $dir . '/config.toml' );
is( logged(qr/^info spawned galla "dies" as PID [0-9]+\.\.\. $command$/), 2, 'one that dies is started again, till stopped' );
is( logged(qr/^info galla "dies" stdout\.\.\. out words$/),               2, 'what it says on stdout is logged each time' );
is( logged(qr/^err galla "dies" stderr\.\.\. last words$/),               2, 'and on stderr' );
is( logged(qr/^info galla "dies" PID [0-9]+ exited with 3$/),             2, 'as is how it exited' );
is_deeply( [ grep { /died/ } @said ], [ map { 'err galla "dies" died, restarting in ' . $_ . ' seconds' } 1, 2 ], 'each restart waits for twice as long' );

is( $status->{dies}{running},  0,     'one waiting to be restarted is not running' );
is( $status->{dies}{pid},      undef, 'and has no PID' );
is( $status->{dies}{restarts}, 2,     'its restarts are counted' );
is( $status->{journal}{running},  1, 'one that is fine is running' );
like( $status->{journal}{pid}, qr/^[0-9]+$/, 'and has a PID' );
is( $status->{journal}{restarts}, 0, 'with no restarts' );

is( logged(qr/^err stopping galla "journal" via it's socket failed, sending TERM/), 1, 'one that can not be asked to stop is TERMed' );
is( logged(qr/^info galla "journal" PID [0-9]+ was killed by signal 15$/),          1, 'which it is logged as having ended by' );
is( logged(qr/^err galla "stubborn" is still running past the stop grace period, sending TERM$/), 1, 'one that does not stop is TERMed again' );
is( logged(qr/^err galla "stubborn" is still running past the stop grace period, sending KILL$/), 1, 'then KILLed' );
is( logged(qr/^info galla "stubborn" PID [0-9]+ was killed by signal 9$/),                        1, 'which ends it' );
cmp_ok( $took, '<', 10, 'and the manager is then done, nothing waiting to be restarted holding it' );
ok( !kill( 0, $status->{$_}{pid} ), $_ . ' is gone' ) foreach ( 'journal', 'stubborn' );

#
# a galla and its journalctl. it gives one line and exits the first two times it
# is run, and stays the third, keeping what it was run with
#

script( 'journalctl', <<"EOS" );
echo "\$*" >> "$dir/ran"
n=\$(( \$(wc -l < "$dir/ran") ))
echo "{\\"__CURSOR\\":\\"s=\$n\\",\\"n\\":\$n}"
echo complaint >&2
if [ \$n -lt 3 ]; then exit 0; fi
exec sleep 300
EOS

@said = ();
my $galla = App::Baphomet::Galla->new( 'config' => $dir . '/config.toml', 'name' => 'journal' );
my ( $running, $waiting );
in_steps(
	[ sub { return logged(qr/exited, restarting/); }, sub { $waiting = { $galla->_watcher_following( $galla->{watchers}{auth}, 'globs' ) }; } ],
	[
		sub { return @handled == 3 && logged(qr/said/) == 3; },
		sub {
			$running    = { $galla->_watcher_following( $galla->{watchers}{auth}, 'globs' ) };
			$stopped_at = time;
			$galla->{stopping} = 1;
			$poe_kernel->post( 'galla-tails-journal', 'stop_tails' );
		}
	],
);
{
	no warnings 'redefine';
	local *POE::Component::Server::JSONUnix::spawn = sub { return bless( {}, 'NoServer' ); };
	local *App::Baphomet::Galla::_spawn_kur_client = sub { return; };
	$galla->start_server;
}
$took = time - $stopped_at;

is_deeply( \@handled, [ map { 'auth journal:_COMM=sshd ' . $_ . ' s=' . $_ . ' galla-tails-journal' } 1 .. 3 ], 'each line is handled the once, from the session of the tails, its cursor kept' );
open( my $ran_fh, '<', $dir . '/ran' ) || die($!);
chomp( my @ran = <$ran_fh> );
is_deeply(
	\@ran,
	[ map { '--follow --output json ' . $_ . ' _COMM=sshd' } '--lines 0', '--after-cursor s=1', '--after-cursor s=2' ],
	'and each restart carries on from it'
);
is( logged(qr/^info following the journal for the watcher "auth"\.\.\. \Q$dir\E\/journalctl --follow --output json --after-cursor s=2 _COMM=sshd$/), 1, 'what is run is logged' );
is( logged(qr/^err journalctl for the watcher "auth" said\.\.\. complaint$/), 3, 'as is what it says on stderr' );
is_deeply( [ grep { /restarting/ } @said ], [ map { 'err journalctl for the watcher "auth" exited, restarting in ' . $_ . ' seconds' } 1, 2 ], 'and each restart, waiting for twice as long' );
is( $waiting->{journal_running}, 0, 'one waiting to be restarted is not running' );
is( $running->{journal_running}, 1, 'one that is up is' );
cmp_ok( $took, '<', 5, 'and the galla stops with it' );

done_testing;
