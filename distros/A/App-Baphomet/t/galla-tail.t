#!perl
# the logs of a galla followed for real, by the states of its tailing session...
# lines coming in under the file they are of, what is logged of the following,
# where each was read to kept over a restart, and rescan_start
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
use App::Baphomet::Galla ();

my $dir = tempdir( CLEANUP => 1 );
make_path( $dir . '/rules/syslog', $dir . '/run', $dir . '/tablets', $dir . '/logs' );

# what was logged, and each line handled as "WATCHER FILE LINE"
my ( @said, @handled );
{
	no warnings 'redefine';
	*App::Baphomet::Galla::log_drek     = sub { push( @said, $_[0] . ' ' . $_[1] ); return; };
	*App::Baphomet::Galla::_handle_line = sub { push( @handled, join( ' ', $_[1], $_[3] =~ s{^\Q$dir\E/logs/}{}r, $_[2] ) ); return; };

	# ten seconds is a while for a test to wait on
	my $new = \&POE::Wheel::ExtendedFollowTail::new;
	*POE::Wheel::ExtendedFollowTail::new
		= sub { my ( $class, %args ) = @_; return $new->( $class, %args, 'RescanInterval' => 0.2, 'PollInterval' => 0.05 ); };
}

sub append {
	my ( $file, $content ) = @_;

	open( my $fh, '>>', $dir . '/logs/' . $file ) || die( $file . '... ' . $! );
	print $fh $content;
	close($fh);
	return;
}

open( my $rule_fh, '>', $dir . '/rules/syslog/bad.yaml' ) || die($!);
print $rule_fh "---\nrule_gates:\n  - daemons: [ sshd ]\n  - message_regexp:\n      - 'bad from %%%%SRC%%%%'\n  - ban_var: [ SRC ]\n";
close($rule_fh);

# a galla with the passed top level config, over the one set of tablets
sub galla_of {
	my ($global) = @_;

	open( my $fh, '>', $dir . '/config.toml' ) || die($!);
	print $fh <<"EOC";
run_base_dir = "$dir/run"
tablet_base_dir = "$dir/tablets"
rules_dir = "$dir/rules"
ereshkigal_socket = "$dir/none.sock"
$global
[kur.sshd]
[kur.sshd.auth]
log = [ "$dir/logs/auth.log", "$dir/logs/late.log" ]
rule = "syslog/bad"
[kur.sshd.jails]
log = "$dir/logs/jail-*.log"
rule = "syslog/bad"
[kur.sshd.none]
log = "$dir/logs/none-*.log"
rule = "syslog/bad"
EOC
	close($fh);

	return App::Baphomet::Galla->new( 'config' => $dir . '/config.toml', 'name' => 'sshd' );
} ## end sub galla_of

# runs a galla's tailing session through a list of steps, each a sub and a sub
# that is true once what it waits for has come, and stops it as a stop does, with
# a checkpoint first
sub tailed {
	my ( $galla, @steps ) = @_;

	( @said, @handled ) = ();
	my $tries = 0;
	POE::Session->create(
		'object_states' => [
			$galla => {
				'_start'        => '_poe_start',
				'got_line'      => '_poe_got_line',
				'tail_error'    => '_poe_tail_error',
				'tail_reset'    => '_poe_tail_reset',
				'tail_follow'   => '_poe_tail_follow',
				'tail_unfollow' => '_poe_tail_unfollow',
				'stop_tails'    => '_poe_stop_tails',
				'sweep'         => '_poe_sweep',
			},
		],
		'inline_states' => {
			'step' => sub {
				if ( !@steps ) {
					$galla->checkpoint;
					$_[KERNEL]->yield('stop_tails');
					return;
				}
				my ( $ready, $step ) = @{ $steps[0] };
				if ( !$ready->() && $tries++ < 200 ) {
					$_[KERNEL]->delay( 'step' => 0.05 );
					return;
				}
				$tries = 0;
				shift(@steps);
				$step->();
				$_[KERNEL]->yield('step');
			},
		},
	);
	$poe_kernel->post( 'galla-tails-sshd', 'step' );
	POE::Kernel->run;
	return;
} ## end sub tailed

sub said    { my ($what) = @_; return sub { return scalar( grep { $_ eq $what } @said ); }; }
sub handled { my ($what) = @_; return sub { return scalar( grep { $_ eq $what } @handled ); }; }

#
# a first run
#

append( 'auth.log',   "old\n" );
append( 'jail-a.log', "old\n" );
my $galla = galla_of('');
is( $galla->{rescan_start}, 'top', 'rescan_start is top with none set' );
is_deeply( { $galla->_watcher_following( $galla->{watchers}{auth}, 'globs' ) }->{following}, [], 'nothing is followed till it runs' );
tailed(
	$galla,
	[
		said( 'info following "' . $dir . '/logs/jail-a.log" for the watcher "jails"' ),
		sub {
			my @following = @{ { $galla->_watcher_following( $galla->{watchers}{auth}, 'globs' ) }->{following} };
			is_deeply( \@following, [ $dir . '/logs/auth.log', $dir . '/logs/late.log' ], 'a watcher follows its logs, there or not' );
			is_deeply(
				[ sort(@said) ],
				[
					sort(
						'err the log "' . $dir . '/logs/late.log" of the watcher "auth" does not exist yet',
						'info following "' . $dir . '/logs/late.log" for the watcher "auth"',
						'info following "' . $dir . '/logs/auth.log" for the watcher "auth"',
						'info following "' . $dir . '/logs/jail-a.log" for the watcher "jails"',
						'err the watcher "none" resolved to no files at all... globs will be rechecked',
					)
				],
				'and it is said, as it is that one is not there and that a watcher has none'
			);
			is_deeply( \@handled, [], 'what was in them already is not read' );
			append( 'auth.log',   "a1\n" );
			append( 'jail-b.log', "b1\n" );
			append( 'late.log',   "l1\n" );
		}
	],
	[
		sub { return @handled >= 3; },
		sub {
			is_deeply( [ sort(@handled) ], [ 'auth auth.log a1', 'auth late.log l1', 'jails jail-b.log b1' ], 'a line comes under its watcher and file, a new log being read from the top' );
			ok( said( 'info resuming "' . $dir . '/logs/jail-b.log" at offset 0 for the watcher "jails"' )->(), 'which is said' );
			ok( said('info the log of the watcher "auth" was reset... rotated?')->(), 'as is one that was not there coming to be' );
			append( 'auth.log', "whole\nhal" );
		}
	],
	[
		handled('auth auth.log whole'),
		sub { unlink( $dir . '/logs/jail-b.log' ) || die($!); }
	],
	[
		said( 'info no longer following "' . $dir . '/logs/jail-b.log" for the watcher "jails"... unmatched' ),
		sub { ok( !grep( { /jail-b/ } @{ { $galla->_watcher_following( $galla->{watchers}{jails}, 'globs' ) }->{following} } ), 'a log that is gone is let go of' ); }
	],
);
is_deeply( $galla->{tail_to_watcher}, {}, 'a stop lets go of the lot' );

#
# and over a restart
#

open( my $positions_fh, '<', $dir . '/tablets/galla.sshd.positions.csv' ) || die($!);
my @rows = <$positions_fh>;
close($positions_fh);
is( scalar(@rows), 4, 'the tablet has a header and a row for each log on disk' );
is( $rows[0], "file,inode,offset\n", 'the header as it was' );
like( $rows[1], qr/^\Q$dir\E\/logs\/auth\.log,\d+,13$/, 'and a line half written is not counted in its row' );

append( 'auth.log',   "f\nwhile down\n" );
append( 'jail-c.log', "c1\n" );
tailed(
	galla_of('rescan_start = "end"'),
	[
		handled('auth auth.log while down'),
		sub {
			is_deeply( [ grep { /^auth/ } @handled ], [ 'auth auth.log half', 'auth auth.log while down' ], 'a restart reads on from there, the half written line whole' );
			ok( said( 'info resuming "' . $dir . '/logs/auth.log" at offset 13 for the watcher "auth"' )->(), 'and says so' );
			append( 'jail-d.log', "early\n" );
		}
	],
	[
		said( 'info following "' . $dir . '/logs/jail-d.log" for the watcher "jails"' ),
		sub { append( 'jail-d.log', "d1\n" ); }
	],
	[
		handled('jails jail-d.log d1'),
		sub {
			is_deeply( [ grep { /^jails/ } @handled ], ['jails jail-d.log d1'], 'with a rescan_start of end a new log is read from its end, as one never seen is at start' );
			append( 'auth.log', "unfin" );
			rename( $dir . '/logs/auth.log', $dir . '/logs/auth.log.1' ) || die($!);
			append( 'auth.log', "new\n" );
		}
	],
	[
		handled('auth auth.log new'),
		sub { is_deeply( [ @handled[ -2, -1 ] ], [ 'auth auth.log unfin', 'auth auth.log new' ], 'a line half written when a log is rotated is not run in to the first of the new one' ); }
	],
);

done_testing;
