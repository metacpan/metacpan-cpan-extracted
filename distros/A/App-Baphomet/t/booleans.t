#!perl
use 5.006;
use strict;
use warnings;
use Test::More;
use File::Temp qw( tempdir );
use File::Path qw( make_path );
use App::Baphomet::Config qw( load_config check_kur_def watcher_is_journal );
use App::Baphomet::Rules ();

# every setting that is on or off, through the YAML of a rule file and the TOML
# of the config as they are really read... true, false, 1, and 0 are taken and
# nothing else, a no or a off being a word and so true if it were only asked
# for its truth

my $dir = tempdir( CLEANUP => 1 );
make_path( $dir . '/json', $dir . '/syslog' );

my @taken   = ( 'true', 'false', '1', '0' );
my @refused = ( 'yes', 'no', 'on', 'off', 'False', 'TRUE', '"false"', '"true"', '""', 'maybe', '2' );

my $rule_int = 0;

# the error of loading a rule of the passed type and YAML, '' when it loads
sub rule_error {
	my ( $type, $yaml ) = @_;
	my $name = $type . '/r' . $rule_int++;
	open( my $fh, '>', $dir . '/' . $name . '.yaml' ) || die($!);
	print $fh "---\n" . $yaml;
	close($fh);
	return eval { App::Baphomet::Rules->new( 'rules_dir' => $dir, 'shipped' => 0 )->load($name); 1 } ? '' : $@;
} ## end sub rule_error

# each a rule with a VALUE where the setting goes, a second item naming the type
# when it is not json
my $match = "  - match:\n      - { field: ip, regexp: '.' }\n";
my $ban   = "  - ban_var: [ ip ]\n";
my $line  = "'{\"ip\":\"192.0.2.7\",\"user\":\"neti\"}'";
my %rules = (
	'eve_only'        => ["eve_only: VALUE\nrule_gates:\n$match$ban"],
	'eve_line'        => ["eve_line: VALUE\nrule_gates:\n$match$ban"],
	'mark_only'       => ["mark_only: VALUE\nrule_gates:\n$match$ban"],
	'track_only'      => ["track_only: VALUE\nrule_gates:\n$match$ban  - track: { name: t, key: user, fields: [ ip ], ttl: 60 }\n"],
	'gate all'        => ["rule_gates:\n  - gate:\n      - { field: ip, op: contains, values: [ a ], all: VALUE }\n$ban"],
	'gate negate'     => ["rule_gates:\n  - gate:\n      - { field: ip, op: eq, value: a, negate: VALUE }\n$ban"],
	'gate nocase'     => ["rule_gates:\n  - gate:\n      - { field: ip, op: eq, value: a, nocase: VALUE }\n$ban"],
	'exists negate'   => ["rule_gates:\n  - gate:\n      - { field: ip, op: exists, negate: VALUE }\n$ban"],
	'condition'       => ["rule_gates:\n  - condition:\n      condition: a\n      selections:\n        a: [ { field: ip, op: eq, value: a, negate: VALUE } ]\n$ban"],
	'ban_not_internal' => ["rule_gates:\n$match$ban  - ban_not_internal: VALUE\n"],
	'message_json'    => ["rule_gates:\n  - daemons: [ x ]\n  - message_json: VALUE\n  - message_regexp: [ '%%%%SRC%%%%' ]\n  - ban_var: [ SRC ]\n", 'syslog'],
	'account exists'  => ["rule_gates:\n$match$ban  - account: { var: user, exists: VALUE }\n"],
	'account system'  => ["rule_gates:\n$match$ban  - account: { var: user, system: VALUE }\n"],
	'banished now'    => ["rule_gates:\n$match$ban  - banished: { now: VALUE }\n"],
	'dnsbl negate'    => ["rule_gates:\n$match$ban  - dnsbl: { zones: bl.example.org, negate: VALUE }\n"],
	'reverse_dns negate' => ["rule_gates:\n$match$ban  - reverse_dns: { matches: x, negate: VALUE }\n"],
	'reverse_dns forward_confirm' => ["rule_gates:\n$match$ban  - reverse_dns: { matches: x, forward_confirm: VALUE }\n"],
);
foreach my $setting ( sort( keys(%rules) ) ) {
	my ( $yaml, $type ) = @{ $rules{$setting} };
	my %error_of = map { $_ => rule_error( $type // 'json', $yaml =~ s/VALUE/$_/r ) } ( @taken, @refused );
	is_deeply( [ grep { $error_of{$_} ne '' } @taken ], [], $setting . ' of a rule takes true, false, 1, and 0' )
		|| diag( join( "\n", grep { $_ ne '' } @error_of{@taken} ) );
	is_deeply( [ grep { $error_of{$_} !~ /not true or false/ } @refused ], [], 'and refuses any other word' );
}

# blank is not set, but for a gate that is nothing besides
is( rule_error( 'json', "eve_only: ~\nrule_gates:\n$match$ban" ), '', 'a blank eve_only is one not set' );
like( rule_error( 'json', "rule_gates:\n$match$ban  - ban_not_internal:\n" ), qr/is not true or false/, 'a ban_not_internal told nothing is refused' );

# what a false says is still what it does
foreach my $false ( 'false', '0' ) {
	my $name = 'json/r' . $rule_int;
	is( rule_error( 'json', "eve_line: $false\nmark_only: $false\neve_only: $false\nrule_gates:\n$match$ban" ), '', 'a rule of ' . $false );
	my $rule = App::Baphomet::Rules->new( 'rules_dir' => $dir, 'shipped' => 0 )->load($name);
	is_deeply( [ $rule->eve_line, $rule->mark_only, $rule->eve_only ], [ 0, 0, 0 ], 'has each of them off' );
}

# the tests of a rule... a absent, and a found that is a count as well
my $expects = "rule_gates:\n$match$ban  - mark: { name: m, ttl: 60 }\ntests:\n  positive:\n    - message: $line\n";
is( rule_error( 'json', $expects . "      found: 1\n" ),    '', 'a found of a count' );
is( rule_error( 'json', $expects . "      found: true\n" ), '', 'a found of true' );
like( rule_error( 'json', $expects . "      found: false\n" ), qr/expected found=0 but got found=1/, 'a found of false is none' );
like( rule_error( 'json', $expects . "      found: yes\n" ),   qr/found is not a count, or true or false/, 'a found of yes is refused' );
like( rule_error( 'json', $expects =~ s/192\.0\.2\.7/x/r . "      found: no\n" ), qr/found is not a count, or true or false/, 'as is one of no' );
foreach my $absent ( 'no', 'off', '"false"' ) {
	like( rule_error( 'json', $expects . "      found: 1\n      marks_expected: [ { name: n, key: x, absent: $absent } ]\n" ),
		qr/a absent that is not true or false/, 'a absent of ' . $absent . ' is refused' );
}
is( rule_error( 'json', $expects . "      found: 1\n      marks_expected: [ { name: m, key: 192.0.2.7, absent: false } ]\n" ), '', 'and one of false expects the mark' );

#
# the config
#

# the error of a config with the passed text ahead of the kur and in its
# watcher, '' when it is taken. TOML has no bare word but true and false
sub config_error {
	my ( $top, $kur, $watcher ) = @_;
	open( my $fh, '>', $dir . '/config.toml' ) || die($!);
	print $fh $top . "\n[kur.sshd]\n" . $kur . "\n[kur.sshd.auth]\nrule = \"syslog/sshd\"\n" . $watcher . "\n";
	close($fh);
	return eval { my $config = load_config( $dir . '/config.toml' ); check_kur_def( 'sshd', $config->{kur}{sshd} ); 1 } ? '' : $@;
}

my @toml_refused = ( '"yes"', '"no"', '"off"', '"false"', '"true"', '""', '2' );
my $log          = 'log = "/var/log/auth.log"';
my @config       = ( map { [ $_, 'top level', sub { ( $_[0], '', $log ) } ] }
		qw( enable_auth eve_enable allow_per_rule_thresholds eve_only track_only_eve_store observe_ignored enable_dns enable_rdns enable_dnsbl )
);
foreach my $toggle ( 'allow_per_rule_thresholds', 'eve_only', 'track_only_eve_store', 'observe_ignored' ) {
	push( @config, [ $toggle, 'kur',     sub { ( '', $_[0], $log ) } ] );
	push( @config, [ $toggle, 'watcher', sub { ( '', '',    $log . "\n" . $_[0] ) } ] );
}
push( @config, [ 'eve_only', 'rule_config', sub { ( '', '', $log . "\n[kur.sshd.auth.rule_config.\"syslog/sshd\"]\n" . $_[0] ) } ] );
push( @config, [ 'nocase', 'namtar list', sub { ( "[namtar_lists.bait]\ntype = \"string\"\nfiles = \"/x\"\n" . $_[0], '', $log ) } ] );
push( @config, [ 'local', 'redis option', sub { ( "[ClayTablet]\nbackend = \"redis\"\n[ClayTablet.options]\n" . $_[0], '', $log ) } ] );
foreach my $setting (@config) {
	my ( $name, $where, $lines ) = @{$setting};
	my %error_of = map { $_ => config_error( $lines->("$name = $_") ) } ( @taken, @toml_refused );
	is_deeply( [ grep { $error_of{$_} ne '' } @taken ], [], $where . ' ' . $name . ' takes true, false, 1, and 0' )
		|| diag( join( "\n", grep { $_ ne '' } @error_of{@taken} ) );
	is_deeply( [ grep { $error_of{$_} !~ /\Q$name\E.* not true(?: or|,) false/ } @toml_refused ], [], 'and refuses any other' );
} ## end foreach my $setting (@config)
is( config_error( "[ClayTablet]\nbackend = \"redis\"\n[ClayTablet.options.local]\nbase_dir = \"/x\"", '', $log ), '', 'a table is still a local' );
is( config_error( "[ClayTablet]\nbackend = \"clay\"\n[ClayTablet.options]\nlocal = \"no\"", '', $log ), '', 'and what one is to another backend is its own' );

# a journal is true, false, or matches
foreach my $journal ( 'true', '1', '"_COMM=sshd"', '"/usr/sbin/sshd"', '[ "_COMM=sshd", "+", "_COMM=su" ]' ) {
	is( config_error( '', '', 'journal = ' . $journal ), '', 'a journal of ' . $journal );
}
foreach my $journal ( 'false', '0' ) {
	is( config_error( '', '', $log . "\njournal = " . $journal ), '', 'a journal of ' . $journal . ' beside a log is none' );
}
foreach my $journal ( '"yes"', '"no"', '"true"', '"false"', '""' ) {
	like( config_error( '', '', 'journal = ' . $journal ), qr/a journal that is not true, false, or a match/, 'a journal of ' . $journal . ' is refused' );
}

done_testing;
