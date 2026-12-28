#!perl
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
make_path( $dir . '/rules/syslog' );
make_path( $dir . '/run' );

open( my $fh, '>', $dir . '/rules/syslog/sshd.yaml' ) || die($!);
print $fh <<'EOR';
---
rule_gates:
  - daemons:
      - sshd
  - message_regexp:
      - 'bad thing from %%%%SRC%%%%'
  - ban_var:
      - SRC
tests:
  positive:
    - message: "Jul 12 08:15:50 mail01 sshd[1]: bad thing from 1.2.3.4"
      found: 1
      data:
        SRC: "1.2.3.4"
EOR
close($fh);

open( $fh, '>', $dir . '/rules/syslog/other.yaml' ) || die($!);
print $fh <<'EOR';
---
rule_gates:
  - daemons:
      - otherd
  - message_regexp:
      - 'worse thing involving %%%%ADDR%%%%'
      - 'bad thing from %%%%ADDR%%%%'
  - ban_var:
      - ADDR
tests:
  positive:
    - message: "Jul 12 08:15:50 mail01 otherd[1]: worse thing involving 1.2.3.4"
      found: 1
      data:
        ADDR: "1.2.3.4"
EOR
close($fh);

open( $fh, '>', $dir . '/rules/syslog/sshd2.yaml' ) || die($!);
print $fh <<'EOR';
---
rule_gates:
  - daemons:
      - sshd
  - message_regexp:
      - 'bad thing from %%%%ADDR%%%%'
  - ban_var:
      - ADDR
tests:
  positive:
    - message: "Jul 12 08:15:50 mail01 sshd[1]: bad thing from 1.2.3.4"
      found: 1
      data:
        ADDR: "1.2.3.4"
EOR
close($fh);

open( $fh, '>', $dir . '/log' ) || die($!);
print $fh '';
close($fh);

make_path( $dir . '/glob' );
foreach my $glob_file ( 'a.log', 'b.log' ) {
	open( $fh, '>', $dir . '/glob/' . $glob_file ) || die($!);
	print $fh '';
	close($fh);
}

open( $fh, '>', $dir . '/config.toml' ) || die($!);
print $fh <<"EOC";
run_base_dir = "$dir/run"
tablet_base_dir = "$dir/cache"
rules_dir = "$dir/rules"
ereshkigal_socket = "$dir/nonexistent.sock"
max_score = 3
find_time = 600
ignore_ips = [ "127.0.0.0/8" ]

[kur.sshd]
ban_time = 300
ignore_ips = [ "198.51.100.99" ]

[kur.sshd.authlog]
log = "$dir/log"
parser = "bsd_syslog"
rule = "syslog/sshd"

[kur.sshd.otherlog]
log = "$dir/log"
parser = "bsd_syslog"
rule = "syslog/sshd"
max_score = 7

[kur.sshd.multilog]
log = "$dir/log"
rule = [ "syslog/sshd", "syslog/other" ]
max_score = 2

[kur.sshd.globlog]
log = [ "$dir/log", "$dir/glob/*.log", "$dir/notyet.log" ]
rule = "syslog/sshd"

[kur.sshd.firstlog]
log = "$dir/log"
parser = "bsd_syslog"
rule = [ "syslog/sshd", "syslog/sshd2" ]

[kur.sshd.shadowlog]
log = "$dir/log"
parser = "bsd_syslog"
rule = [ "syslog/sshd", "syslog/sshd2" ]
max_score = 2
overlap = "shadow"

[kur.sshd.alllog]
log = "$dir/log"
parser = "bsd_syslog"
rule = [ "syslog/sshd", "syslog/sshd2" ]
max_score = 2
overlap = "all"
EOC
close($fh);

#
# new
#

my $galla = App::Baphomet::Galla->new( 'config' => $dir . '/config.toml', 'name' => 'sshd' );
ok( defined($galla), 'new worked' );
is( $galla->socket_path, $dir . '/run/galla/sshd.sock', 'socket_path' );
is( $galla->pid_path,    $dir . '/run/galla/sshd.pid',  'pid_path' );
ok( -d $dir . '/run/galla', 'run galla dir created' );

# settings layering... global max_score, kur ban_time, watcher max_score
is( $galla->{watchers}{authlog}{settings}{max_score},  3,   'watcher inherits global max_score' );
is( $galla->{watchers}{authlog}{settings}{ban_time},    300, 'watcher inherits kur ban_time' );
is( $galla->{watchers}{authlog}{settings}{find_time},   600, 'watcher inherits global find_time' );
is( $galla->{watchers}{otherlog}{settings}{max_score}, 7,   'watcher override of max_score' );

ok( !eval { App::Baphomet::Galla->new( 'config' => $dir . '/config.toml', 'name' => 'nope' ); 1 },
	'new dies on a unknown kur' );

#
# log specs... arrays, globs, and literals
#

is_deeply(
	$galla->{watchers}{globlog}{log_spec},
	[ $dir . '/log', $dir . '/glob/*.log', $dir . '/notyet.log' ],
	'log array kept as the spec'
);
is_deeply( $galla->{watchers}{authlog}{log_spec}, [ $dir . '/log' ], 'scalar log becomes a one entry spec' );

#
# line handling, with _send_ban swapped out for a recorder
#

my @sent;
my $send_calls = 0;
my $send_error;
{
	no warnings 'redefine';
	*App::Baphomet::Galla::_send_ban = sub {
		my ( $self, $ip, $ban_time ) = @_;
		if ( defined($send_error) ) {
			die($send_error);
		}
		$send_calls++;
		# the sweep drain sends a batch as one arrayref request... record it
		# per ip so the assertions read the same either way
		foreach my $one ( ref($ip) eq 'ARRAY' ? @{$ip} : ($ip) ) {
			push( @sent, { 'ip' => $one, 'ban_time' => $ban_time } );
		}
		return;
	};
}

sub feed {
	my ($message) = @_;
	$galla->_handle_line( 'authlog', 'Jul 12 08:15:50 mail01 sshd[1]: ' . $message );
	return;
}

feed('bad thing from 1.2.3.4');
feed('bad thing from 1.2.3.4');
is( scalar(@sent),                            0, 'no ban below max_score' );
is( scalar( @{ $galla->{counters}{'1.2.3.4'} } ), 2, 'counter counting' );

feed('bad thing from 1.2.3.4');
is( scalar(@sent),          1,         'ban at max_score' );
is( $sent[0]{ip},           '1.2.3.4', 'banned the right IP' );
is( $sent[0]{ban_time},     300,       'ban_time forwarded' );
ok( !defined( $galla->{counters}{'1.2.3.4'} ), 'counter reset after the ban' );
is( $galla->{stats}{bans},    1, 'bans stat' );
is( $galla->{stats}{matched}, 3, 'matched stat' );
is( $galla->{stats}{lines},   3, 'lines stat' );

# other IPs counted separately
feed('bad thing from 5.6.7.8');
is( scalar(@sent), 1, 'other IP not banned yet' );
is( scalar( @{ $galla->{counters}{'5.6.7.8'} } ), 1, 'other IP counted separately' );

# non-matching and unparsable lines
feed('nothing of note');
is( $galla->{stats}{matched}, 4, 'non-matching line not matched' );
$galla->_handle_line( 'authlog', 'complete garbage' );
is( $galla->{stats}{unparsed}, 1, 'unparsable line counted' );
is( scalar(@sent),             1, 'neither banned anything' );

# find_time expiry... age the existing hits out and hit again
$galla->{counters}{'5.6.7.8'} = [ [ time - 700, 1 ], [ time - 650, 1 ] ];
feed('bad thing from 5.6.7.8');
is( scalar( @{ $galla->{counters}{'5.6.7.8'} } ), 1, 'aged out hits no longer count' );
is( scalar(@sent), 1, 'no ban after aging out' );

#
# rule lists... first match wins, per rule daemon gates and ban_var
#

is_deeply(
	[ map { $_->{name} } @{ $galla->{watchers}{multilog}{bindings} } ],
	[ 'syslog/sshd', 'syslog/other' ],
	'rule list loaded in order'
);
is( $galla->{watchers}{multilog}{parser}, 'syslog', 'parser defaults to syslog when unspecified' );

# a otherd line passes through sshd's daemon gate untouched and matches the second rule
$galla->_handle_line( 'multilog', 'Jul 12 08:15:50 mail01 otherd[9]: worse thing involving 7.7.7.7' );
$galla->_handle_line( 'multilog', 'Jul 12 08:15:50 mail01 otherd[9]: worse thing involving 7.7.7.7' );
is( $sent[-1]{ip}, '7.7.7.7', 'second rule in the list matched and banned via its own ban_var' );

# a line matching both rules of the sshd rule counts once... matched went up by
# exactly 2 for the 2 lines above
my $matched_before = $galla->{stats}{matched};
$galla->_handle_line( 'multilog', 'Jul 12 08:15:50 mail01 sshd[9]: bad thing from 8.8.8.8' );
is( $galla->{stats}{matched}, $matched_before + 1, 'a line is counted once across the rule list' );

#
# overlap... first is first-match-wins, shadow demotes later firing rules to
# observe mode, all judges every firing rule for real
#

is( $galla->{watchers}{multilog}{settings}{overlap},  'first',  'overlap defaults to first' );
is( $galla->{watchers}{shadowlog}{settings}{overlap}, 'shadow', 'watcher overlap override' );

# under first, only the winner deposits... the second rule never sees the line
$galla->_handle_line( 'firstlog', 'Jul 12 08:15:50 mail01 sshd[9]: bad thing from 6.6.6.8' );
is( scalar( @{ $galla->{counters}{'6.6.6.8'} } ), 1, 'under first only the winner deposited' );
ok( !defined( $galla->{shadow_counters}{'6.6.6.8'} ), 'and nothing was shadow counted' );

# under shadow, the winner deposits real and the demoted second rule shadow
my $matched_before_overlap = $galla->{stats}{matched};
$galla->_handle_line( 'shadowlog', 'Jul 12 08:15:50 mail01 sshd[9]: bad thing from 6.6.6.6' );
is( scalar( @{ $galla->{counters}{'6.6.6.6'} } ),        1, 'the winner deposited real' );
is( scalar( @{ $galla->{shadow_counters}{'6.6.6.6'} } ), 1, 'the demoted rule deposited shadow' );
is( $galla->{stats}{matched}, $matched_before_overlap + 2, 'both firing rules matched' );
is( $galla->{stats}{demoted}, 1, 'the demotion counted' );

# the real judgment is the winner's alone... max_score 2 bans on the second
# line, the demoted rule's shadow crossing raising a alert instead, just as
# observe mode would
my $overlap_sent_before = scalar(@sent);
$galla->_handle_line( 'shadowlog', 'Jul 12 08:15:50 mail01 sshd[9]: bad thing from 6.6.6.6' );
is( scalar(@sent), $overlap_sent_before + 1, 'the winner banned at max_score, the demoted rule banned nothing' );
is( $sent[-1]{ip}, '6.6.6.6', 'and banned the right IP' );
is( $galla->{stats}{alerts}, 1, 'the demoted crossing raised a alert' );
ok( !defined( $galla->{shadow_counters}{'6.6.6.6'} ), 'shadow counter reset by the alert' );

# a demoted rule honors ignore_ips as a real judgment would
my $overlap_ignored_before = $galla->{stats}{ignored};
$galla->_handle_line( 'shadowlog', 'Jul 12 08:15:50 mail01 sshd[9]: bad thing from 127.0.0.6' );
is( $galla->{stats}{ignored}, $overlap_ignored_before + 2, 'winner and demoted rule both honored ignore_ips' );
ok( !defined( $galla->{shadow_counters}{'127.0.0.6'} ), 'no shadow deposit for a ignored IP' );

# under all, every firing rule deposits real... two rules, one line, and the
# max_score of 2 crossed with in the one record
my $all_sent_before = scalar(@sent);
$galla->_handle_line( 'alllog', 'Jul 12 08:15:50 mail01 sshd[9]: bad thing from 6.6.6.7' );
is( scalar(@sent), $all_sent_before + 1, 'under all both rules deposited real and the one line banned' );
is( $sent[-1]{ip}, '6.6.6.7', 'the right IP banned' );
ok( !defined( $galla->{counters}{'6.6.6.7'} ), 'counter reset by the ban' );

#
# ignore_ips... global plus kur, checked before anything accumulates
#

my $ignored_before = $galla->{stats}{ignored};
foreach ( 1 .. 4 ) {
	feed('bad thing from 127.0.0.5');
	feed('bad thing from 198.51.100.99');
}
is( $galla->{stats}{ignored}, $ignored_before + 8, 'ignored hits counted' );
ok( !defined( $galla->{counters}{'127.0.0.5'} ),     'globally ignored IP has no counter' );
ok( !defined( $galla->{counters}{'198.51.100.99'} ), 'kur ignored IP has no counter' );
ok( !( grep { $_->{ip} =~ /^(?:127\.|198\.51\.100\.99)/ } @sent ), 'no ignored IP was ever banned' );

#
# ban failure and the retry sweep
#

my $sent_before = scalar(@sent);
$send_error = "no answer from below\n";
$galla->{counters}{'9.9.9.9'} = [ [ time, 1 ], [ time, 1 ] ];
feed('bad thing from 9.9.9.9');
is( scalar(@sent),                     $sent_before, 'failed ban not recorded as sent' );
is( $galla->{stats}{ban_errors},       1,            'ban_errors stat' );
is( $galla->{pending_bans}{'9.9.9.9'}, 300,          'failed ban pending retry' );

$send_error = undef;
$galla->_sweep;
is( scalar(@sent), $sent_before + 1, 'sweep retried the pending ban' );
is( $sent[-1]{ip}, '9.9.9.9',        'retried the right IP' );
ok( !defined( $galla->{pending_bans}{'9.9.9.9'} ), 'pending ban cleared' );

# several pendings owed the same ban_time drain as one batched request
$galla->{pending_bans}{'9.9.9.10'} = 300;
$galla->{pending_bans}{'9.9.9.11'} = 300;
my $calls_before = $send_calls;
$galla->_sweep;
is( $send_calls, $calls_before + 1, 'two pendings with one ban_time went out as one request' );
is( scalar( grep { $_->{ip} =~ /^9\.9\.9\.1[01]$/ } @sent ), 2, 'and both were delivered' );
ok( !%{ $galla->{pending_bans} }, 'the pending queue drained whole' );

#
# status
#

my $status = $galla->_cmd_status;
is( $status->{name}, 'sshd', 'status name' );
# bans counts determinations, not deliveries, now that the record is
# written when the decision is made... the two pendings injected straight
# into the queue above bypassed that, so they delivered without a record
is( $status->{stats}{bans}, scalar(@sent) - 2, 'status stats... bans counts ban determinations' );
is( ref( $status->{watchers}{authlog} ), 'HASH', 'status watchers' );

done_testing;
