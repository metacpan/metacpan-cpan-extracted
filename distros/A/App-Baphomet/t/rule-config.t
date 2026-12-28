#!perl
use 5.006;
use strict;
use warnings;
use Test::More;
use File::Temp    qw( tempdir );
use File::Path    qw( make_path );
use JSON::MaybeXS qw( decode_json );
use JSON::PP      ();

BEGIN {
	eval { require Ereshkigal::Client; };
	if ($@) {
		plan skip_all => 'Ereshkigal::Client not available';
	}
}

use App::Baphomet::Galla  ();
use App::Baphomet::Config qw( check_kur_def resolve_rule_config );

my $dir = tempdir( CLEANUP => 1 );
make_path( $dir . '/rules/json', $dir . '/run', $dir . '/cache', $dir . '/eve' );

#
# resolve_rule_config... kur under watcher, merged per rule then per key
#

# nothing set anywhere resolves to nothing
is_deeply( resolve_rule_config( {}, {} ), {}, 'no rule_config resolves to a empty hash' );
is_deeply( resolve_rule_config( undef, undef ), {}, 'undef levels are tolerated' );

# a kur-only table carries through untouched, eve_only normalized, weight a number
my $resolved = resolve_rule_config(
	{ rule_config => { 'json/suricata-admin' => { max_score => 1, eve_only => JSON::PP::true, weight => 2 } } }, {} );
is( $resolved->{'json/suricata-admin'}{max_score}, 1, 'kur rule_config max_score carries through' );
is( $resolved->{'json/suricata-admin'}{eve_only},  1, 'a TOML true eve_only normalizes to 1' );
is( $resolved->{'json/suricata-admin'}{weight},    2, 'weight resolves as a number' );

# the watcher merges over the kur per key... it tweaks severity while the
# kur's max_score and ban_time stay inherited, and its own rule stands alone
$resolved = resolve_rule_config(
	{ rule_config => { 'json/suricata-admin' => { max_score => 1, ban_time => 4242, severity => 'critical' } } },
	{ rule_config => { 'json/suricata-admin' => { severity => 'high' }, 'json/suricata-dos' => { weight => 3 } } },
);
is( $resolved->{'json/suricata-admin'}{max_score}, 1,      'the kur max_score survives a watcher that does not touch it' );
is( $resolved->{'json/suricata-admin'}{ban_time},  4242,   'the kur ban_time is inherited' );
is( $resolved->{'json/suricata-admin'}{severity},  'high', 'the watcher severity wins over the kur' );
is( $resolved->{'json/suricata-dos'}{weight},      3,      'a watcher-only rule stands on its own' );

#
# a %group% key spreads its table over every rule the group names
#

my %groups = (
	'json/suricata-pair' => [ 'json/suricata-admin', 'json/suricata-dos' ],
	'json/suricata-solo' => ['json/suricata-admin'],
);
my $expander = sub { return @{ $groups{ $_[0] } || [] }; };

# the whole family put in observe mode from one stanza... the case that
# prompted this, standing a new ban family up under eve_only
$resolved = resolve_rule_config(
	{ rule_config => { '%json/suricata-pair%' => { eve_only => JSON::PP::true } } },
	{}, $expander );
is( $resolved->{'json/suricata-admin'}{eve_only}, 1, 'a group key reaches its first member' );
is( $resolved->{'json/suricata-dos'}{eve_only},   1, 'a group key reaches its second member' );

# a rule named outright beats the group it belongs to, at the same level
$resolved = resolve_rule_config(
	{
		rule_config => {
			'%json/suricata-pair%' => { eve_only => JSON::PP::true, max_score => 5 },
			'json/suricata-admin'  => { eve_only => JSON::PP::false },
		}
	},
	{},
	$expander
);
is( $resolved->{'json/suricata-admin'}{eve_only},  0, 'a rule named outright beats its group at the same level' );
is( $resolved->{'json/suricata-admin'}{max_score}, 5, 'the group keys it did not override still apply' );
is( $resolved->{'json/suricata-dos'}{eve_only},    1, 'the rest of the group is untouched by the one exception' );

# and a watcher group still layers over a kur group
$resolved = resolve_rule_config(
	{ rule_config => { '%json/suricata-pair%' => { max_score => 5, ban_time => 60 } } },
	{ rule_config => { '%json/suricata-solo%' => { max_score => 9 } } },
	$expander
);
is( $resolved->{'json/suricata-admin'}{max_score}, 9,  'a watcher group wins over a kur group' );
is( $resolved->{'json/suricata-admin'}{ban_time},  60, 'the kur group keys it did not touch are inherited' );
is( $resolved->{'json/suricata-dos'}{max_score},   5,  'a member of only the kur group keeps the kur value' );

# a group key with no resolver is fatal, never silently dropped... an eve_only
# that quietly did not apply is a rule banning while the operator watches
eval {
	resolve_rule_config( { rule_config => { '%json/suricata-pair%' => { eve_only => JSON::PP::true } } }, {} );
};
like( $@, qr/no group resolver was given/, 'a group key with no resolver dies rather than dropping the override' );

#
# check_kur_def... a valid rule_config at both levels, and the rejections
#

my $valid = {
	max_score   => 3,
	rule_config => { 'json/suricata-admin' => { max_score => 1, ban_time => 3600, severity => 'high' } },
	eve         => {
		log         => $dir . '/eve.json',
		parser      => 'json',
		rule        => [ 'json/suricata-admin', 'json/suricata-dos' ],
		rule_config => { 'json/suricata-dos' => { max_score => 20, weight => 2, eve_only => JSON::PP::true } },
	},
};
eval { check_kur_def( 'ids', $valid ); };
is( $@, '', 'a kur with rule_config at both levels validates' );

# each rejection... a bad rule name, a unknown override, a zero threshold, a
# bad weight, a bad severity, a non-table override, and a non-hash table
my @bad = (
	[ { 'notarule'          => { max_score => 1 } }, qr/invalid rule/,                       'a rule name without a slash' ],
	[ { '%notagroup%'       => { max_score => 1 } }, qr/invalid rule/,                       'a group without a slash' ],
	[ { '%json/x'           => { max_score => 1 } }, qr/invalid rule/,                       'a half-wrapped group key' ],
	[ { 'json/x'            => { max_scoree => 1 } }, qr/unknown override "max_scoree"/,      'a misspelled override key' ],
	[ { 'json/x'            => { max_score => 0 } },  qr/not a positive int/,                 'a zero max_score' ],
	[ { 'json/x'            => { weight => 'heavy' } }, qr/not a positive number/,            'a non-numeric weight' ],
	[ { 'json/x'            => { weight => 0 } },     qr/not a positive number/,              'a zero weight' ],
	[ { 'json/x'            => { severity => 'urgent' } }, qr/info.low.medium.high.critical/, 'a bogus severity' ],
	[ { 'json/x'            => 'nope' },              qr/not a table of overrides/,           'a scalar where a table belongs' ],
	[ 'nope',                                        qr/not a hash of per-rule override/,     'a scalar rule_config' ],
);
foreach my $case (@bad) {
	my ( $rule_config, $re, $desc ) = @{$case};
	my $def = { max_score => 3, rule_config => $rule_config, eve => { %{ $valid->{eve} } } };
	delete( $def->{eve}{rule_config} );
	eval { check_kur_def( 'ids', $def ); };
	like( $@, $re, 'rejected: ' . $desc );
}

#
# galla behavior... the config table over live rules, the flag deliberately
# off to prove the override speaks regardless
#

my %rules = (
	'suricata-admin' => '',
	'suricata-dos'   => '',
	'plain'          => '',
);
foreach my $name ( keys(%rules) ) {
	open( my $rfh, '>', $dir . '/rules/json/' . $name . '.yaml' ) || die($!);
	print $rfh "---\nrule_gates:\n  - gate:\n      - field: which\n        values: [ "
		. $name
		. " ]\n  - ban_var:\n      - src_ip\n"
		. $rules{$name};
	close($rfh);
}

open( my $cfg, '>', $dir . '/config.toml' ) || die($!);
print $cfg <<"EOC";
run_base_dir = "$dir/run"
tablet_base_dir = "$dir/cache"
rules_dir = "$dir/rules"
ereshkigal_socket = "$dir/nonexistent.sock"
eve_log = "$dir/eve/eve.json"
eve_enable = 1
allow_per_rule_thresholds = false

[kur.ids]
max_score = 3

[kur.ids.rule_config."json/suricata-admin"]
max_score = 1
ban_time = 4242
severity = "critical"

[kur.ids.eve]
log = "$dir/eve.json"
parser = "json"
rule = [ "json/suricata-admin", "json/suricata-dos", "json/plain" ]

[kur.ids.eve.rule_config."json/suricata-admin"]
severity = "high"

[kur.ids.eve.rule_config."json/suricata-dos"]
weight = 3

[kur.ids.eve.rule_config."json/plain"]
eve_only = true
EOC
close($cfg);

my @sent;
{
	no warnings 'redefine';
	*App::Baphomet::Galla::_send_ban = sub { push( @sent, [ $_[1], $_[2] ] ); return; };
}

sub read_events {
	my $path = $dir . '/eve/eve.json';
	return () if !-f $path;
	open( my $efh, '<', $path ) || die($!);
	my @lines = <$efh>;
	close($efh);
	return map { decode_json($_) } @lines;
}

sub feed {
	my ( $galla, $which, $ip ) = @_;
	$galla->_handle_line( 'eve', '{"which":"' . $which . '","src_ip":"' . $ip . '"}', $dir . '/eve.json' );
	return;
}

my $galla = App::Baphomet::Galla->new( config => $dir . '/config.toml', name => 'ids' );
is( $galla->{watchers}{eve}{settings}{allow_per_rule_thresholds}, 0, 'the per-rule-thresholds flag is off' );

# admin... a config max_score of 1 bans on the first hit despite the flag,
# with the config ban_time, forming a per-rule bucket that drops on the ban
@sent = ();
feed( $galla, 'suricata-admin', '203.0.113.1' );
is_deeply( \@sent, [ [ '203.0.113.1', 4242 ] ], 'a config max_score 1 bans on the first hit, flag off, config ban_time' );
ok( !defined( $galla->{rule_counters}{'json/suricata-admin'}{'203.0.113.1'} ), 'the per-rule bucket dropped on the ban' );

# the watcher severity won over the kur, and reached EVE... the first hit
# crosses and banishes, so the match surfaces as a banish (which stands for
# the line), not a found beside it
my ($admin_banish)
	= grep { $_->{event_type} eq 'banish' && ( $_->{banishing}[0] || '' ) eq '203.0.113.1' } read_events();
ok( defined($admin_banish), 'the admin match produced a banish event, not a redundant found' );
is( scalar( grep { $_->{event_type} eq 'found' && ( $_->{found}{src_ip} || '' ) eq '203.0.113.1' } read_events() ),
	0, 'and no found beside the banish' );
is( $admin_banish->{severity}, 'high', 'the watcher rule_config severity won over the kur and reached EVE' );

# dos... a config weight of 3 reaches the watcher max_score of 3 in one hit,
# again with the flag off, counting in the shared bucket
@sent = ();
feed( $galla, 'suricata-dos', '203.0.113.2' );
is_deeply( \@sent, [ [ '203.0.113.2', undef ] ], 'a config weight 3 bans in one hit against a max_score of 3' );

# plain... a config eve_only routes the hit to the shadow bucket, never a ban
@sent = ();
feed( $galla, 'plain', '203.0.113.3' );
is_deeply( \@sent, [], 'a config eve_only rule never bans' );
ok( defined( $galla->{shadow_counters}{'203.0.113.3'} ), 'its hit lands in the shadow bucket' );
ok( !defined( $galla->{counters}{'203.0.113.3'} ),       'and not the real one' );

# the galla refuses a name that is astray as the manager does
open( $cfg, '>', $dir . '/astray.toml' ) || die($!);
print $cfg "run_base_dir = \"$dir/run\"\ntablet_base_dir = \"$dir/cache\"\nrules_dir = \"$dir/rules\"\n"
	. "[kur.ids]\n[kur.ids.eve]\nlog = \"$dir/eve.json\"\nparser = \"json\"\nrule = \"json/plain\"\n"
	. "[kur.ids.eve.rule_config.\"json/plian\"]\neve_only = true\n";
close($cfg);
ok( !eval { App::Baphomet::Galla->new( 'config' => $dir . '/astray.toml', 'name' => 'ids' ); 1 }, 'a rule_config rule spelled wrong is refused' );
like( $@, qr/:6:.*watcher "eve" of the kur "ids" names "json\/plian", which that watcher does not list/, 'and named' );

done_testing;
