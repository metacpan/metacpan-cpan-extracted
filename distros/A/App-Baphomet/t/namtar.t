#!perl
use 5.006;
use strict;
use warnings;
use Test::More;
use File::Temp qw( tempdir );
use File::Path qw( make_path );
use JSON::MaybeXS ();

BEGIN {
	eval { require Ereshkigal::Client; };
	if ($@) {
		plan skip_all => 'Ereshkigal::Client not available';
	}
}

use App::Baphomet::Galla  ();
use App::Baphomet::Rule   ();
use App::Baphomet::Config qw( kur_split resolve_namtar_lists );
use Log::Gate             qw( bind_rule_gates );

my $dir = tempdir( CLEANUP => 1 );
make_path( $dir . '/rules/json', $dir . '/run', $dir . '/cache' );

#
# config layer... resolve, validate, and the kur_split hash-setting
#

my $resolved = resolve_namtar_lists(
	{ namtar_lists => { bad => '/g/bad', tor => [ '/g/t1', '/g/t2' ] } },
	{ namtar_lists => { bad => [ '/k/bad1', '/k/bad2' ] } },
	{ namtar_lists => { tor => '/w/tor' } }
);
is_deeply(
	$resolved->{bad},
	{ type => 'cidr', nocase => 0, paths => [ '/k/bad1', '/k/bad2' ] },
	'kur overrides a same-named list, resolving to a cidr spec'
);
is_deeply(
	$resolved->{tor},
	{ type => 'cidr', nocase => 0, paths => ['/w/tor'] },
	'watcher overrides and a scalar normalizes to a array'
);

# the typed table form resolves its type, nocase, and files
my $typed = resolve_namtar_lists(
	{ namtar_lists => { users => { type => 'string', files => '/g/users', nocase => JSON::MaybeXS::true() } } },
	undef, undef
);
is_deeply(
	$typed->{users},
	{ type => 'string', nocase => 1, paths => ['/g/users'] },
	'a typed string list resolves its type, nocase, and files'
);

is( App::Baphomet::Config::_namtar_lists_error( { x => '/p' },        'w' ), undef, 'a path passes' );
is( App::Baphomet::Config::_namtar_lists_error( { x => [ '/a', '/b' ] }, 'w' ), undef, 'a array of paths passes' );
is( App::Baphomet::Config::_namtar_lists_error( { x => { type => 'string', files => '/p' } }, 'w' ),
	undef, 'a typed string list passes' );
is( App::Baphomet::Config::_namtar_lists_error( { x => { files => [ '/a', '/b' ] } }, 'w' ),
	undef, 'a typed table without a type defaults to cidr and passes' );
like( App::Baphomet::Config::_namtar_lists_error( { x => [] }, 'w' ), qr/empty array/, 'a empty array fails' );
like( App::Baphomet::Config::_namtar_lists_error( { x => [''] }, 'w' ), qr/non-empty path/, 'a empty path fails' );
like( App::Baphomet::Config::_namtar_lists_error( { x => { type => 'glob', files => '/p' } }, 'w' ),
	qr/type that is not/, 'a unknown type fails' );
like( App::Baphomet::Config::_namtar_lists_error( { x => { type => 'string' } }, 'w' ),
	qr/missing files/, 'a typed table without files fails' );
like( App::Baphomet::Config::_namtar_lists_error( { x => { type => 'cidr', files => '/p', nocase => JSON::MaybeXS::true() } }, 'w' ),
	qr/nocase on a non-string/, 'nocase on a cidr list fails' );
like( App::Baphomet::Config::_namtar_lists_error( { x => { type => 'string', files => '/p', huh => 1 } }, 'w' ),
	qr/unknown key/, 'a unknown key in a typed table fails' );

my ( $settings, $watchers ) = kur_split( { namtar_lists => { a => '/p' }, w => { log => 'x' } } );
ok( defined( $settings->{namtar_lists} ),  'kur_split keeps namtar_lists a setting' );
ok( !defined( $watchers->{namtar_lists} ), '...and not a watcher' );

#
# rule def validation of the namtar_list gate
#

# what every rule here has around its namtar_list gate... the gate that judges
# the record ahead of it, and the ban_var naming the offender
my $match_gate = { gate    => [ { field => 'event', values => ['fail'] } ] };
my $ban_gate   = { ban_var => ['ip'] };
my %bad = (
	'not a hash'            => ['bad'],
	'a entry without lists' => { var => 'ip' },
	'both list and lists'   => { list => 'bad', lists => ['tor'] },
	'a bad list name'       => { list => 'bad name' },
	'a unknown key'         => { list => 'bad', nope => 1 },
	'an empty var'          => { list => 'bad', var => '' },
);
foreach my $desc ( sort( keys(%bad) ) ) {
	eval {
		# behind the ban_var, where a namtar_list gate may sit however it is keyed
		App::Baphomet::Rule->new(
			name => 'json/x',
			def  => { rule_gates => [ $match_gate, $ban_gate, { namtar_list => $bad{$desc} } ] }
		);
	};
	like( $@, qr/^The namtar_list gate of the rule "json\/x"/, 'a namtar_list gate with ' . $desc . ' refuses to load' );
}

# good gates load and compile list/lists and the var normalized
my $rule = App::Baphomet::Rule->new(
	name => 'json/x',
	def  => {
		rule_gates => [
			$match_gate,
			{ namtar_list => { list => 'bad', var => 'peer' } },
			$ban_gate,
			{ namtar_list => { lists => [ 'tor', 'vpn' ] } }
		]
	}
);
my @compiled = grep { $_->{type} eq 'namtar_list' } @{ $rule->rule_gates };
is_deeply( $compiled[0]{lists}, ['bad'],        'a scalar list normalizes to a array' );
is( $compiled[0]{var}, 'peer', 'the var is kept' );
is_deeply( $compiled[1]{lists}, [ 'tor', 'vpn' ], 'a lists array is kept' );

#
# galla behavior over real CIDR files
#

open( my $fh, '>', $dir . '/bad.cidr' ) || die($!);
print $fh "10.0.0.0/8\n192.0.2.5\n";
close($fh);
open( $fh, '>', $dir . '/tor.cidr' ) || die($!);
print $fh "# tor exit nodes\n203.0.113.0/24\n";
close($fh);
open( $fh, '>', $dir . '/override-bad.cidr' ) || die($!);
print $fh "198.51.100.0/24\n";
close($fh);
# string list files... one exact-case, one meant for a nocase gate
open( $fh, '>', $dir . '/users.list' ) || die($!);
print $fh "# bait accounts\nroot\nadmin\noracle\n";
close($fh);
open( $fh, '>', $dir . '/badbots.list' ) || die($!);
print $fh "EvilBot\nScanner\n";
close($fh);
# note: $dir/missing.cidr is deliberately never created

# the galla keys its namtar cache by (type, nocase, path)
sub slotkey { return join( "\0", @_ ); }

# the gates of each below the one every rule here leads with... a namtar_list
# gate on a var reads the offense, so it is ahead of the ban_var, and one on
# the offender is behind it
my %rules = (
	'block'       => "  - ban_var: [ ip ]\n  - namtar_list: { list: bad }\n",
	'block-union' => "  - ban_var: [ ip ]\n  - namtar_list: { lists: [ bad, tor ] }\n",
	'guard'       => "  - namtar_list: { list: bad, var: peer }\n  - ban_var: [ src_ip ]\n",
	'empty'       => "  - ban_var: [ ip ]\n  - namtar_list: { list: missing }\n",
	'bait'        => "  - namtar_list: { list: users, var: user }\n  - ban_var: [ src_ip ]\n",
	'bait-ci'     => "  - namtar_list: { list: bots, var: agent }\n  - ban_var: [ src_ip ]\n",
	'mixed'       => "  - namtar_list: { lists: [ tor, users ], var: token }\n  - ban_var: [ src_ip ]\n",
);
foreach my $name ( keys(%rules) ) {
	open( my $rf, '>', $dir . '/rules/json/' . $name . '.yaml' ) || die($!);
	print $rf "---\nmax_score: 1\nrule_gates:\n  - gate:\n      - field: event\n        values: [ fail ]\n"
		. $rules{$name};
	close($rf);
}

open( my $cfg, '>', $dir . '/config.toml' ) || die($!);
print $cfg <<"EOC";
run_base_dir = "$dir/run"
tablet_base_dir = "$dir/cache"
rules_dir = "$dir/rules"
ereshkigal_socket = "$dir/nonexistent.sock"

[namtar_lists]
bad = "$dir/bad.cidr"
tor = "$dir/tor.cidr"
missing = "$dir/missing.cidr"

[namtar_lists.users]
type = "string"
files = "$dir/users.list"

[namtar_lists.bots]
type = "string"
files = "$dir/badbots.list"
nocase = true

[kur.nam]
max_score = 5
allow_per_rule_thresholds = true

[kur.nam.blockw]
log = "$dir/l1"
parser = "json"
rule = [ "json/block" ]

[kur.nam.unionw]
log = "$dir/l2"
parser = "json"
rule = [ "json/block-union" ]

[kur.nam.guardw]
log = "$dir/l3"
parser = "json"
rule = [ "json/guard" ]

[kur.nam.emptyw]
log = "$dir/l4"
parser = "json"
rule = [ "json/empty" ]

[kur.nam.overridew]
log = "$dir/l5"
parser = "json"
rule = [ "json/block" ]

[kur.nam.overridew.namtar_lists]
bad = "$dir/override-bad.cidr"

[kur.nam.baitw]
log = "$dir/l6"
parser = "json"
rule = [ "json/bait" ]

[kur.nam.baitciw]
log = "$dir/l7"
parser = "json"
rule = [ "json/bait-ci" ]

[kur.nam.mixedw]
log = "$dir/l8"
parser = "json"
rule = [ "json/mixed" ]
EOC
close($cfg);

my @sent;
{
	no warnings 'redefine';
	*App::Baphomet::Galla::_send_ban = sub { push( @sent, $_[1] ); return; };
	*App::Baphomet::Galla::log_drek  = sub { return; };    # hush the empty-file warning
}

my $json = JSON::MaybeXS->new( 'canonical' => 1 );

sub feed {
	my ( $galla, $watcher, %fields ) = @_;
	$galla->_handle_line( $watcher, $json->encode( \%fields ), $dir . '/l' );
	return;
}

my $galla = App::Baphomet::Galla->new( config => $dir . '/config.toml', name => 'nam' );

# offender-keyed, one list
@sent = ();
feed( $galla, 'blockw', event => 'fail', ip => '10.1.2.3' );
is_deeply( \@sent, ['10.1.2.3'], 'an offender inside a listed CIDR is banished' );
feed( $galla, 'blockw', event => 'fail', ip => '192.0.2.5' );
is_deeply( \@sent, [ '10.1.2.3', '192.0.2.5' ], 'an offender matching a listed address is banished' );
@sent = ();
feed( $galla, 'blockw', event => 'fail', ip => '8.8.8.8' );
is_deeply( \@sent, [], 'an offender on no list fails closed' );

# multiple lists in one entry are unioned
@sent = ();
feed( $galla, 'unionw', event => 'fail', ip => '203.0.113.9' );
is_deeply( \@sent, ['203.0.113.9'], 'a offender on the second of two unioned lists is banished' );
@sent = ();
feed( $galla, 'unionw', event => 'fail', ip => '10.5.5.5' );
is_deeply( \@sent, ['10.5.5.5'], 'and one on the first list too' );

# var gate... check the peer, ban the src
@sent = ();
feed( $galla, 'guardw', event => 'fail', peer => '10.9.9.9', src_ip => '8.8.8.8' );
is_deeply( \@sent, ['8.8.8.8'], 'a var gate bans the src when the checked peer is listed' );
@sent = ();
feed( $galla, 'guardw', event => 'fail', peer => '8.8.8.8', src_ip => '1.2.3.4' );
is_deeply( \@sent, [], 'a var gate vetoes the whole result when the peer is not listed' );

# a watcher that overrides the list resolves against different files
@sent = ();
feed( $galla, 'overridew', event => 'fail', ip => '10.1.2.3' );
is_deeply( \@sent, [], 'an override watcher spares an offender its overridden list does not hold' );
feed( $galla, 'overridew', event => 'fail', ip => '198.51.100.7' );
is_deeply( \@sent, ['198.51.100.7'], 'and banishes one the overridden list does hold' );

# a missing file loaded empty, so its gate matches nobody
is_deeply( $galla->{namtar_files}{ slotkey( 'cidr', 0, $dir . '/missing.cidr' ) }{set},
	{}, 'a missing feed loads as a empty set' );
@sent = ();
feed( $galla, 'emptyw', event => 'fail', ip => '10.1.2.3' );
is_deeply( \@sent, [], 'a gate over a missing feed fails closed' );

#
# string list gates... exact and nocase, and a mixed-type union
#

# a var gate over a string list bans the src when the checked field is listed
@sent = ();
feed( $galla, 'baitw', event => 'fail', user => 'root', src_ip => '8.8.8.8' );
is_deeply( \@sent, ['8.8.8.8'], 'a string gate bans the src when the checked field is a listed name' );
@sent = ();
feed( $galla, 'baitw', event => 'fail', user => 'neti', src_ip => '1.2.3.4' );
is_deeply( \@sent, [], 'a string gate vetoes when the field is not a listed name' );
@sent = ();
feed( $galla, 'baitw', event => 'fail', user => 'ROOT', src_ip => '1.2.3.4' );
is_deeply( \@sent, [], 'an exact string gate is case sensitive' );

# a nocase string gate folds case both ways
@sent = ();
feed( $galla, 'baitciw', event => 'fail', agent => 'evilbot', src_ip => '9.9.9.9' );
is_deeply( \@sent, ['9.9.9.9'], 'a nocase string gate matches a case-folded value' );
@sent = ();
feed( $galla, 'baitciw', event => 'fail', agent => 'Firefox', src_ip => '1.2.3.4' );
is_deeply( \@sent, [], 'a nocase string gate still vetoes an unlisted value' );

# one entry unioning a cidr list and a string list dispatches per slot
@sent = ();
feed( $galla, 'mixedw', event => 'fail', token => '203.0.113.9', src_ip => '5.5.5.5' );
is_deeply( \@sent, ['5.5.5.5'], 'a mixed union matches a value on the cidr slot' );
@sent = ();
feed( $galla, 'mixedw', event => 'fail', token => 'admin', src_ip => '6.6.6.6' );
is_deeply( \@sent, ['6.6.6.6'], 'a mixed union matches a value on the string slot' );
@sent = ();
feed( $galla, 'mixedw', event => 'fail', token => 'nobody', src_ip => '7.7.7.7' );
is_deeply( \@sent, [], 'a mixed union vetoes a value on neither slot' );

#
# a feed reloads on mtime change... the missing file appears, the sweeper
# picks it up, and its gate starts matching
#

open( $fh, '>', $dir . '/missing.cidr' ) || die($!);
print $fh "172.16.0.0/12\n";
close($fh);
$galla->_sweep;
@sent = ();
feed( $galla, 'emptyw', event => 'fail', ip => '172.16.5.5' );
is_deeply( \@sent, ['172.16.5.5'], 'the sweeper picks up a feed that appeared' );

# an existing feed gaining an entry, with a bumped mtime so the sweep sees it
my $cached = $galla->{namtar_files}{ slotkey( 'cidr', 0, $dir . '/bad.cidr' ) }{mtime};
open( $fh, '>', $dir . '/bad.cidr' ) || die($!);
print $fh "10.0.0.0/8\n192.0.2.5\n8.8.8.8\n";
close($fh);
utime( $cached + 5, $cached + 5, $dir . '/bad.cidr' );
$galla->_sweep;
@sent = ();
feed( $galla, 'blockw', event => 'fail', ip => '8.8.8.8' );
is_deeply( \@sent, ['8.8.8.8'], 'a reloaded feed matches its new entry' );

#
# a reference to a list the watcher does not define is fatal at bind
#

my $ref_rule = App::Baphomet::Rule->new(
	name => 'json/z',
	def  => { rule_gates => [ $match_gate, $ban_gate, { namtar_list => { list => 'nope' } } ] }
);
eval {
	bind_rule_gates( $ref_rule->rule_gates,
		{ namtar_files => {}, namtar_lists => { bad => { type => 'cidr', nocase => 0, paths => ['/x'] } } }, 'where' );
};
like( $@, qr/nope.*not a defined list/, 'referencing a undefined namtar list dies' );
my $ok = bind_rule_gates(
	$ref_rule->rule_gates,
	{ namtar_files => {}, namtar_lists => { nope => { type => 'string', nocase => 1, paths => [ '/a', '/b' ] } } }, 'where'
);
my ($ref_gate) = grep { $_->{type} eq 'namtar_list' } @{ $ok->{offense} };
is_deeply(
	$ref_gate->{slots},
	[
		{ key => slotkey( 'string', 1, '/a' ), type => 'string', nocase => 1, path => '/a' },
		{ key => slotkey( 'string', 1, '/b' ), type => 'string', nocase => 1, path => '/b' },
	],
	'a defined reference resolves to its typed slots'
);

done_testing;
