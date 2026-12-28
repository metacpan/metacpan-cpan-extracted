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

use App::Baphomet ();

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

# the group of the current user, so socket_group resolves with out root
my $group = getgrgid( ( split( /\s+/, $) ) )[0] );

sub write_config {
	my ( $extra, $toplevel ) = @_;
	$toplevel = '' if !defined($toplevel);
	open( my $config_fh, '>', $dir . '/config.toml' ) || die($!);
	print $config_fh <<"EOC";
run_base_dir = "$dir/run"
rules_dir = "$dir/rules"
socket_group = "$group"
$toplevel

[kur.sshd]
ban_time = 300

[kur.sshd.authlog]
log = "$dir/log"
parser = "bsd_syslog"
rule = "syslog/sshd"
$extra
EOC
	close($config_fh);
	return;
} ## end sub write_config

write_config('');

my $baphomet = App::Baphomet->new( 'config' => $dir . '/config.toml' );
ok( defined($baphomet), 'new worked' );
is( $baphomet->socket_path, $dir . '/run/socket', 'socket_path' );
is( $baphomet->pid_path,    $dir . '/run/pid',    'pid_path' );
is( $baphomet->galla_socket_path('sshd'), $dir . '/run/galla/sshd.sock', 'galla_socket_path' );
ok( -d $dir . '/run/galla', 'run galla dir created' );
ok( defined( $baphomet->{gallas}{sshd} ), 'galla registered for the kur' );
ok( defined( $baphomet->{socket_gid} ),   'socket group resolved' );

my @cmd = $baphomet->_build_galla_cmd('sshd');
is_deeply(
	\@cmd,
	[ 'galla', '--foreground', '--name', 'sshd', '--config', $dir . '/config.toml' ],
	'galla cmd built as expected'
);

# no config at all
ok( !eval { App::Baphomet->new( 'config' => $dir . '/nonexistent.toml' ); 1 }, 'new dies on a missing config' );

# a kur missing its rule
write_config( "\n[kur.sshd.badwatcher]\nlog = \"$dir/log\"\nparser = \"bsd_syslog\"\nrule = \"syslog/missing\"\n" );
ok( !eval { App::Baphomet->new( 'config' => $dir . '/config.toml' ); 1 }, 'new dies on a missing rule' );
like( $@, qr/missing/, 'error mentions the rule' );

# a kur with a unknown parser
write_config( "\n[kur.sshd.badwatcher]\nlog = \"$dir/log\"\nparser = \"cuneiform\"\nrule = \"syslog/sshd\"\n" );
ok( !eval { App::Baphomet->new( 'config' => $dir . '/config.toml' ); 1 }, 'new dies on a unknown parser' );

# a kur with no watchers
write_config("\n[kur.empty]\nban_time = 300\n");
ok( !eval { App::Baphomet->new( 'config' => $dir . '/config.toml' ); 1 }, 'new dies on a watcherless kur' );

# a watcher with a log array and a glob passes validation
write_config(
	"\n[kur.sshd.globwatcher]\nlog = [ \"$dir/log\", \"$dir/jails/*/auth.log\" ]\nparser = \"bsd_syslog\"\nrule = \"syslog/sshd\"\n"
);
ok( eval { App::Baphomet->new( 'config' => $dir . '/config.toml' ); 1 }, 'log arrays with globs check out' )
	|| diag($@);

# but a empty log array does not
write_config("\n[kur.sshd.badwatcher]\nlog = [ ]\nparser = \"bsd_syslog\"\nrule = \"syslog/sshd\"\n");
ok( !eval { App::Baphomet->new( 'config' => $dir . '/config.toml' ); 1 }, 'new dies on a empty log array' );

#
# %group% references... the preflight expands them the same as the galla,
# so a grouped rule list passes and a bad group fails here, not at spawn
#

make_path( $dir . '/groups/syslog' );
open( my $group_fh, '>', $dir . '/groups/syslog/testgroup' ) || die($!);
print $group_fh "# the one rule\nsyslog/sshd\n";
close($group_fh);

sub write_group_config {
	my ($rule) = @_;
	open( my $config_fh, '>', $dir . '/config.toml' ) || die($!);
	print $config_fh <<"EOC";
run_base_dir = "$dir/run"
rules_dir = "$dir/rules"
groups_dir = "$dir/groups"
socket_group = "$group"

[kur.sshd]
ban_time = 300

[kur.sshd.authlog]
log = "$dir/log"
parser = "bsd_syslog"
rule = [ "$rule" ]
EOC
	close($config_fh);
	return;
} ## end sub write_group_config

write_group_config('%syslog/testgroup%');
ok( eval { App::Baphomet->new( 'config' => $dir . '/config.toml' ); 1 }, 'a %group% rule entry passes preflight' )
	|| diag($@);

write_group_config('%syslog/nogroup%');
ok( !eval { App::Baphomet->new( 'config' => $dir . '/config.toml' ); 1 }, 'a missing group fails preflight' );
like( $@, qr/expand/, 'and the error names the expansion' );

write_config('');

#
# the Neti gate... auth config
#

write_config( '', "enable_auth = true\nauthed_users = [ \"alice\" ]\nauthed_groups = [ \"wheel\" ]" );
my $authed = App::Baphomet->new( 'config' => $dir . '/config.toml' );
is( $authed->{enable_auth}, 1, 'enable_auth read as 1' );
is_deeply( $authed->{authed_users},  ['alice'], 'authed_users read' );
is_deeply( $authed->{authed_groups}, ['wheel'], 'authed_groups read' );

# the Neti gate is a JSONUnix permission policy... no policy when auth is
# off, so the manager spawns ungated
write_config('');
my $plain = App::Baphomet->new( 'config' => $dir . '/config.toml' );
is( $plain->{enable_auth}, 0, 'enable_auth defaults off' );
is( $plain->_neti_permissions, undef, 'auth off... no permission policy' );

# with auth on... a single %DEFAULT% rule denying by default and allowing UID
# 0 (root), the authed users, and the authed groups. JSONUnix does the actual
# membership resolution and enforcement, tested in its own dist
my $policy = $authed->_neti_permissions;
is( $policy->{default}, 'deny', 'the policy denies by default' );
is_deeply(
	$policy->{commands}{'%DEFAULT%'},
	{ 'users' => [ 0, 'alice' ], 'groups' => ['wheel'] },
	'the %DEFAULT% rule allows root, the authed users, and the authed groups'
);

# a bad authed list is a config error
write_config( '', "enable_auth = true\nauthed_users = \"notanarray\"" );
ok( !eval { App::Baphomet->new( 'config' => $dir . '/config.toml' ); 1 }, 'a non-array authed_users is a error' );

#
# command_perms... per command rules laid over the baseline
#

my $perms_toplevel = <<'EOT';
enable_auth = true
authed_users = [ "nanni" ]
authed_groups = [ "ops" ]

[command_perms]
default = "deny"

[command_perms.commands.status]
users = [ "nanni" ]

[command_perms.commands.stop]
users = [ "nanni" ]
groups = [ "ops" ]
deny_users = [ "ea-nasir" ]

[command_perms.commands.watching]
deny_users = [ "ea-nasir" ]
EOT
write_config( '', $perms_toplevel );
my $cperms = App::Baphomet->new( 'config' => $dir . '/config.toml' );
ok( defined($cperms), 'a config with command_perms builds' ) || diag($@);
my $cpolicy = $cperms->_neti_permissions;

is( $cpolicy->{default}, 'deny', 'command_perms carries the default verdict through' );
is_deeply(
	$cpolicy->{commands}{'%DEFAULT%'},
	{ 'users' => [ 0, 'nanni' ], 'groups' => ['ops'] },
	'the %DEFAULT% baseline still allows root, authed users, and authed groups'
);
is_deeply(
	$cpolicy->{commands}{status},
	{ 'users' => [ 0, 'nanni' ] },
	'a per-command allow-list gets root threaded in beside nanni'
);
is_deeply(
	$cpolicy->{commands}{stop},
	{ 'users' => [ 0, 'nanni' ], 'groups' => ['ops'], 'deny_users' => ['ea-nasir'] },
	'stop allows root, nanni, and ops, and turns ea-nasir away'
);
is_deeply(
	$cpolicy->{commands}{watching},
	{ 'deny_users' => ['ea-nasir'] },
	'a deny-only rule is left as written, no root threaded in, so it still falls through'
);

# the default verdict may open up, and a whole command may be a bare
# allow/deny shorthand
write_config( '',
	"enable_auth = true\n\n[command_perms]\ndefault = \"allow\"\n\n[command_perms.commands]\nstatus = \"allow\"\nstop = \"deny\"\n"
);
my $cshort  = App::Baphomet->new( 'config' => $dir . '/config.toml' );
my $spolicy = $cshort->_neti_permissions;
is( $spolicy->{default},           'allow', 'command_perms default may be allow' );
is( $spolicy->{commands}{status},  'allow', 'a bare allow shorthand rides through' );
is( $spolicy->{commands}{stop},    'deny',  'a bare deny shorthand rides through' );
ok( defined( $spolicy->{commands}{'%DEFAULT%'} ), 'the baseline rule is still present alongside the shorthands' );

# command_perms is validated even with auth off, but yields no policy then
write_config( '', "enable_auth = false\n\n[command_perms]\ndefault = \"deny\"\n\n[command_perms.commands.status]\nusers = [ \"nanni\" ]\n" );
my $coff = App::Baphomet->new( 'config' => $dir . '/config.toml' );
ok( defined($coff), 'command_perms validates with auth off' ) || diag($@);
is( $coff->_neti_permissions, undef, 'auth off... command_perms yields no policy' );

# command_perms config errors
write_config( '', "enable_auth = true\n\n[command_perms.commands.frobnicate]\nusers = [ \"nanni\" ]\n" );
ok( !eval { App::Baphomet->new( 'config' => $dir . '/config.toml' ); 1 }, 'a rule naming an unknown command is a error' );

write_config( '', "enable_auth = true\n\n[command_perms]\ndefault = \"maybe\"\n" );
ok( !eval { App::Baphomet->new( 'config' => $dir . '/config.toml' ); 1 }, 'a default that is not allow/deny is a error' );

write_config( '', "enable_auth = true\n\n[command_perms.commands.stop]\nfolks = [ \"nanni\" ]\n" );
ok( !eval { App::Baphomet->new( 'config' => $dir . '/config.toml' ); 1 }, 'an unknown rule key is a error' );

write_config( '', "enable_auth = true\n\n[command_perms.commands.stop]\nusers = \"nanni\"\n" );
ok( !eval { App::Baphomet->new( 'config' => $dir . '/config.toml' ); 1 }, 'a non-array rule list is a error' );

write_config( '', "enable_auth = true\n\n[command_perms.commands]\nstop = 5\n" );
ok( !eval { App::Baphomet->new( 'config' => $dir . '/config.toml' ); 1 }, 'a rule that is neither string nor table is a error' );

#
# banished... the manager now gathers who Kur holds, so the CLI rides the
# one socket. the kur set it answers over is testable without a live Ereshkigal
#

ok( App::Baphomet::Config::known_command('banished'), 'banished is a nameable, gateable command' );

# start_server dies on any drift between it's handler table and the command
# list, and after daemonizing that death has nowhere to go, so every handled
# command being nameable is worth checking where it is cheap to see
foreach my $handled (qw( status status_all status_galla accused marked tracked watching banished digest stop )) {
	ok( App::Baphomet::Config::known_command($handled), $handled . ' is a nameable, gateable command' );
}

write_config( '', "[recidive]\nkur = \"recidive\"" );
my $withrec = App::Baphomet->new( 'config' => $dir . '/config.toml' );
ok( defined($withrec), 'a manager with a recidive kur builds' ) || diag($@);

# the watched kurs plus the recidive kur, which has no galla of it's own
is_deeply(
	[ sort( $withrec->_banished_kurs( {} ) ) ],
	[ 'recidive', 'sshd' ],
	'the fed kurs are the watched ones plus the recidive kur'
);

# a name narrows to the one kur
is_deeply( [ $withrec->_banished_kurs( { 'args' => { 'name' => 'sshd' } } ) ], ['sshd'], 'a name narrows the set' );
is_deeply(
	[ $withrec->_banished_kurs( { 'args' => { 'name' => 'recidive' } } ) ],
	['recidive'],
	'the recidive kur may be named too'
);

# a name that is not one this Baphomet feeds is refused
ok(
	!eval { $withrec->_banished_kurs( { 'args' => { 'name' => 'nope' } } ); 1 },
	'a kur this Baphomet does not feed is refused'
);

# with no recidive, just the watched kurs
write_config('');
my $norec = App::Baphomet->new( 'config' => $dir . '/config.toml' );
is_deeply( [ $norec->_banished_kurs( {} ) ], ['sshd'], 'no recidive, just the watched kurs' );

#
# socket_mode / socket_group
#

write_config( '', 'socket_mode = "0640"' );
ok( eval { App::Baphomet->new( 'config' => $dir . '/config.toml' ); 1 }, 'a valid socket_mode checks out' ) || diag($@);

write_config( '', 'socket_mode = "garbage"' );
ok( !eval { App::Baphomet->new( 'config' => $dir . '/config.toml' ); 1 }, 'a non-octal socket_mode is a error' );

write_config( '', 'socket_mode = "999"' );
ok( !eval { App::Baphomet->new( 'config' => $dir . '/config.toml' ); 1 }, 'a non-octal-digit socket_mode is a error' );

#
# what would have every galla die at its start is refused here
#

make_path( $dir . '/rules/json', $dir . '/groups/json' );

# writes a rule matching a ACCOUNT and a SRC, the passed gate its last
sub write_gated {
	my ( $name, $gate ) = @_;
	open( my $rule_fh, '>', $dir . '/rules/syslog/' . $name . '.yaml' ) || die($!);
	print $rule_fh "---\nrule_gates:\n  - daemons: [ sshd ]\n"
		. "  - message_regexp: [ 'bad (?<ACCOUNT>\\S+) from %%%%SRC%%%%' ]\n  - ban_var: [ SRC ]\n  - $gate\n";
	close($rule_fh);
	return;
}
write_gated( 'abroad', "country: { isnot: [ '%%%country_codes{home}%%%' ] }" );
write_gated( 'hours',  'active_time: { is: [ office ] }' );
write_gated( 'hashed', 'digest: { var: ACCOUNT }' );
write_gated( 'munged', 'mungers: [ no_such_set ]' );
write_gated( 'often',  'banished: { times: 30, within: 3600 }' );
write_gated( 'marks',  'marked: { name: seen }' );
open( $fh, '>', $dir . '/rules/json/flow.yaml' ) || die($!);
print $fh "---\nrule_gates:\n  - match:\n      - { field: ip, regexp: '.' }\n  - ban_var: [ ip ]\n";
close($fh);
open( $fh, '>', $dir . '/groups/json/flows' ) || die($!);
print $fh "json/flow\n";
close($fh);
open( $fh, '>', $dir . '/digest.key' ) || die($!);
print $fh "0123456789abcdef\n";
close($fh);

# the error of a new over a config of the passed top level lines, rule, and
# lines of the kur, '' when it is taken
sub refusal_of {
	my ( $top, $rule, $kur ) = @_;
	open( my $config_fh, '>', $dir . '/config.toml' ) || die($!);
	print $config_fh "run_base_dir = \"$dir/run\"\nrules_dir = \"$dir/rules\"\ngroups_dir = \"$dir/groups\"\n"
		. "socket_group = \"$group\"\n$top\n[kur.sshd]\n$kur\n[kur.sshd.authlog]\nlog = \"$dir/log\"\n"
		. "parser = \"bsd_syslog\"\nrule = \"$rule\"\n";
	close($config_fh);
	return eval { App::Baphomet->new( 'config' => $dir . '/config.toml' ); 1 } ? '' : $@;
} ## end sub refusal_of

my $key_line = 'digest_key = "' . $dir . '/digest.key"';
my $override = "\nmax_score = 9\n";
my $other_watcher
	= '[kur.sshd.other]' . "\nlog = \"$dir/log\"\nparser = \"bsd_syslog\"\nrule = \"syslog/marks\"\n";
foreach my $config (
	[ 'a rule_config group there is none of', qr/rule_config of the watcher "authlog" of the kur "sshd".*syslog\/nogroup/,
		'', 'syslog/sshd', '[kur.sshd.rule_config."%syslog/nogroup%"]' . $override ],
	[ 'a rule_config of a kur naming a rule there is none of',
		qr/:3:.*rule_config of the kur "sshd" names "syslog\/ssshd", which no watcher of it lists/,
		'', 'syslog/sshd', '[kur.sshd.rule_config."syslog/ssshd"]' . $override ],
	[ 'one naming a rule that is there and not listed', qr/names "syslog\/marks", which no watcher/,
		'', 'syslog/sshd', '[kur.sshd.rule_config."syslog/marks"]' . $override ],
	[ 'one of a watcher naming a rule only another lists',
		qr/rule_config of the watcher "other" of the kur "sshd" names "syslog\/sshd", which that watcher does not list/,
		'', 'syslog/sshd', $other_watcher . '[kur.sshd.other.rule_config."syslog/sshd"]' . $override ],
	[ 'two at once', qr/names "syslog\/aa", "syslog\/bb", which/,
		'', 'syslog/sshd', '[kur.sshd.rule_config."syslog/bb"]' . $override . '[kur.sshd.rule_config."syslog/aa"]' . $override ],
	[ 'a group the parser can not feed', qr/"json\/flow" of the watcher "authlog" of the kur "sshd" is of the type "json"/,
		'', '%json/flows%', '' ],
	[ 'a country list there is none of', qr/country_codes\{home\}/,           '',                         'syslog/abroad', '' ],
	[ 'a window there is none of',       qr/active_time\{office\}/,           '',                         'syslog/hours',  '' ],
	[ 'a digest_key that is not there',  qr/:1:.*none\.key.*could not be read/, 'digest_key = "/none.key"', 'syslog/sshd',   '' ],
	[ 'a digest gate and no digest_key', qr/digest gate.*with out digest_key/, '',                         'syslog/hashed', '' ],
	[ 'a tablet backend there is none of', qr/:1:.*could not load the backend "clya"/, "[ClayTablet]\nbackend = \"clya\"", 'syslog/sshd', '' ],
	[ 'a munger set there is none of', qr/no_such_set/, '', 'syslog/munged', '' ],
	[ 'more bans than are remembered', qr/30 bans.*only the last 20/, '', 'syslog/often',  '' ],
	)
{
	my ( $what, $says, @lines ) = @{$config};
	like( refusal_of(@lines), $says, $what . ' fails preflight' );
}
foreach my $config (
	[ 'a rule_config group',   '', 'syslog/sshd', '[kur.sshd.rule_config."%syslog/testgroup%"]' . $override ],
	[ 'a rule_config rule',    '', 'syslog/sshd', '[kur.sshd.rule_config."syslog/sshd"]' . $override ],
	[ 'one listed by a group', '', '%syslog/testgroup%', '[kur.sshd.rule_config."syslog/sshd"]' . $override ],
	[ 'one of a kur that only one watcher lists', '', 'syslog/sshd', $other_watcher . '[kur.sshd.rule_config."syslog/marks"]' . $override ],
	[ 'a group the watcher lists none of', '', 'syslog/marks', '[kur.sshd.rule_config."%syslog/testgroup%"]' . $override ],
	[ 'a country list',        "[country_codes]\nhome = [ \"US\" ]", 'syslog/abroad', '' ],
	[ 'one the kur has',       '', 'syslog/abroad', "[kur.sshd.country_codes]\nhome = [ \"US\" ]" ],
	[ 'a digest_key',          $key_line, 'syslog/hashed', '' ],
	[ 'a tablet backend',      "[ClayTablet]\nbackend = \"file\"", 'syslog/sshd', '' ],
	[ 'a history that long',   'banished_history = 30', 'syslog/often', '' ],
	[ 'a gate over what only a galla has', '', 'syslog/marks', '' ],
	)
{
	my ( $what, @lines ) = @{$config};
	is( refusal_of(@lines), '', $what . ' that is there passes it' );
}

#
# settings errors read as sentences
#

foreach my $bad (
	[ 'usedns = "yes"', '', 'The top level usedns is not one of no, resolve_ban, or resolve_seen' ],
	[ 'max_score = "x"', '', 'max_score, "x", is not a positive int' ],
	[ 'rescan_start = "middle"', '', 'rescan_start is not one of top or end' ],
	[ '', 'usedns = "yes"',           'The kur "sshd" has a bad setting... usedns is not one of no, resolve_ban, or resolve_seen' ],
	[ '', 'default_severity = "bad"', 'The kur "sshd" has a bad setting... default_severity is not one of info/low/medium/high/critical' ],
	[ '', 'overlap = "every"',        'The kur "sshd" has a bad setting... overlap is not one of first/shadow/all' ],
	[ '', 'ban_time = "x"',           'The kur "sshd" has a bad setting... ban_time, "x", is not a non-negative int of seconds' ],
	[ '', 'maxscore = 1',             'The kur "sshd" has a bad setting... "maxscore" is not a known setting' ],
	[ '', "[kur.sshd.country_codes]\nhome = []", 'The kur "sshd" has a bad setting... country_codes list "home" is not a non-empty array' ],
	[ '', "[kur.sshd.rule_config.\"syslog/sshd\"]\nmax_score = \"x\"", 'The kur "sshd" has a bad setting... rule_config rule "syslog/sshd" max_score, "x", is not a positive int' ],
	)
{
	my ( $top, $kur, $says ) = @{$bad};
	like( refusal_of( $top, 'syslog/sshd', $kur ), qr/: \Q$says\E at /, $says );
}

#
# a tablet backend with out the module it is built on
#

my $redis_lines = "[ClayTablet]\nbackend = \"redis\"\n[ClayTablet.options]\nserver = \"127.0.0.1:1\"";
{
	local @INC = ( sub { die("no such module\n") if $_[1] eq 'Redis/Fast.pm'; return; }, @INC );
	like(
		refusal_of( $redis_lines, 'syslog/sshd', '' ),
		qr/:1:.*needs Redis::Fast, which could not be loaded.*no such module/,
		'the redis backend fails preflight with out Redis::Fast'
	);
	is( refusal_of( '', 'syslog/sshd', '' ), '', 'which the file backend does not need' );
}
{
	# a stand in that counts its connections, so this asks nothing of the host
	my $source = 'package Redis::Fast; our $connects = 0; sub new { $connects++; die("refused\n"); } 1;';
	local @INC = ( sub { return $_[1] eq 'Redis/Fast.pm' ? \$source : undef; }, @INC );
	is( refusal_of( $redis_lines, 'syslog/sshd', '' ), '', 'with it a Redis that is down does not stop the manager' );
	no warnings 'once';
	is( $Redis::Fast::connects, 0, 'as it is not asked' );
}

done_testing;
