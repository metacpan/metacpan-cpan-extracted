#!perl
# what a galla keeps over a restart and a sweep, and what it says of what it can
# not write... where it had read its logs to, names that are not ASCII, buckets
# with a long find_time, the ledger a sibling compacts, and a list it can not read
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

use JSON::MaybeXS ();
use App::Baphomet::Galla ();

my $dir = tempdir( CLEANUP => 1 );
make_path( $dir . '/rules/syslog', $dir . '/run' );

my @said;
{
	no warnings 'redefine';
	*App::Baphomet::Galla::log_drek  = sub { push( @said, $_[1] ); return; };
	*App::Baphomet::Galla::_send_ban = sub { return; };
}

sub write_file {
	my ( $path, $content ) = @_;

	open( my $fh, '>', $path ) || die( $path . '... ' . $! );
	print $fh $content;
	close($fh);
	return;
}

write_file( $dir . '/rules/syslog/bad.yaml',
	"---\nrule_gates:\n  - daemons: [ sshd ]\n  - message_regexp:\n      - 'bad from %%%%SRC%%%%'\n  - ban_var: [ SRC ]\n" );

# a galla of the passed name, over the tablets of the passed dir
sub galla_of {
	my (%told) = @_;

	my $name = $told{name} // 'sshd';
	my $log  = $told{log}  // $dir . '/log';
	if ( !-e $log ) {
		write_file( $log, '' );
	}
	my $cache = $dir . '/' . $told{cache};
	make_path($cache);
	my $global    = $told{global}    // '';
	my $find_time = $told{find_time} // 600;
	write_file( $dir . '/' . $name . '.toml', <<"EOC" );
run_base_dir = "$dir/run"
tablet_base_dir = "$cache"
rules_dir = "$dir/rules"
ereshkigal_socket = "$dir/none.sock"
find_time = $find_time
$global
[kur.$name]
[kur.$name.w]
log = "$log"
parser = "bsd_syslog"
rule = "syslog/bad"
EOC
	my $galla = App::Baphomet::Galla->new( 'config' => $dir . '/' . $name . '.toml', 'name' => $name );
	if ( $galla->{perror} ) {
		die( $galla->{errorString} );
	}
	return $galla;
} ## end sub galla_of

#
# names and values that are not ASCII
#

my $cafe = "caf\xc3\xa9";
my $log  = $dir . '/' . $cafe . '.log';
write_file( $log, "one\ntwo\n" );
my $before = galla_of( 'cache' => 'names', 'log' => $log );
$before->{positions}{$log} = { 'inode' => ( stat($log) )[1], 'offset' => 4 };
$before->{tracked}{queue}{k}  = { 'expires' => time + 600, 'fields' => { 'who' => $cafe } };
$before->{marks}{seen}{$cafe} = { 'expires' => time + 600, 'value' => $cafe };
$before->checkpoint;
my $after = galla_of( 'cache' => 'names', 'log' => $log );
is( $after->{positions}{$log}{offset}, 4, 'where a log with a name that is not ASCII was read to is known after a restart' );
ok( exists( $after->{marks}{seen}{$cafe} ), 'a brand is found under a key that is not' );
is( $after->_eve_utf8( $after->{tracked}{queue}{k}{fields}{who} ), "caf\x{e9}", 'and a restored value is the text it is in the EVE log' );
is( $after->_eve_utf8( $after->{marks}{seen}{$cafe}{value} ), "caf\x{e9}", 'a brand\'s as well' );

#
# weights and long find_times
#

my $now = time;
$before = galla_of( 'cache' => 'weights', 'find_time' => 604800 );
$before->{counters}{'192.0.2.1'} = [ [ $now, 0.00005 ] ];
$before->{counters}{'192.0.2.2'} = [ [ $now - 172800, 1 ] ];
$before->{counters}{'192.0.2.3'} = [ [ $now - 700000, 1 ] ];
$before->{subnet_counters}{v4}{'192.0.2.0/24'}    = [ [ $now,          0.00005, '192.0.2.1' ] ];
$before->{subnet_counters}{v4}{'198.51.100.0/24'} = [ [ $now - 172800, 1,       '198.51.100.1' ] ];
$before->{distinct_counters}{'syslog/bad'}{'192.0.2.2'} = { 'x' => $now - 172800 };
foreach my $when ( 'a sweep', 'a restart' ) {
	my $galla = $before;
	if ( $when eq 'a restart' ) {
		$before->checkpoint;
		$galla = galla_of( 'cache' => 'weights', 'find_time' => 604800 );
	} else {
		$galla->_sweep;
	}
	is( $galla->{counters}{'192.0.2.1'}[0][1], 0.00005, 'a weight perl writes as 5e-05 is that after ' . $when );
	is( $galla->{subnet_counters}{v4}{'192.0.2.0/24'}[0][1], 0.00005, 'one of a subnet too' );
	ok( exists( $galla->{counters}{'192.0.2.2'} ),                                'a hit of two days ago is there after ' . $when . ' with a find_time of a week' );
	ok( exists( $galla->{subnet_counters}{v4}{'198.51.100.0/24'} ),               'as is one of a subnet' );
	ok( exists( $galla->{distinct_counters}{'syslog/bad'}{'192.0.2.2'}{x} ),      'and a distinct value' );
	ok( !exists( $galla->{counters}{'192.0.2.3'} ),                               'and one past the week is not' );
} ## end foreach my $when ( 'a sweep', 'a restart' )
my $short = galla_of( 'cache' => 'short' );
$short->{counters}{'192.0.2.2'} = [ [ $now - 172800, 1 ] ];
$short->_sweep;
ok( !exists( $short->{counters}{'192.0.2.2'} ), 'with a short find_time it is let go after a day' );

#
# the ledger, with a sibling compacting it
#

my %ledger = ( 'cache' => 'ledger', 'global' => "ledger_keep = 1000\n[recidive]\nkur = \"recidive\"\nfind_time = 1000\nmax_score = 99" );
my $counting = galla_of( %ledger, 'name' => 'a' );
my $sibling  = galla_of( %ledger, 'name' => 'b' );
write_file( $counting->ledger_path,
	"epoch,kur,ip,rule,watcher\n" . join( '', map { ( $now - 5000 ) . ",x,198.51.100.$_,old,old\n" } 1 .. 20 ) );
is( $counting->_ledger_append_and_count('192.0.2.1'), 1, 'a first banishment' );
$sibling->_ledger_compact;
foreach my $int ( 1 .. 40 ) {
	$sibling->_ledger_append_and_count( $int % 2 ? '192.0.2.1' : '192.0.2.2' );
}
is( $counting->_ledger_append_and_count('192.0.2.1'), 22, 'every one is counted after a sibling compacted it and it grew back' );
$sibling->_ledger_compact;
is( $counting->_ledger_append_and_count('192.0.2.1'), 23, 'and after a compaction that dropped nothing' );
is( $sibling->_ledger_append_and_count('192.0.2.1'), 24, 'the sibling having the same count' );

#
# what can not be read or written
#

my $galla = galla_of( 'cache' => 'odd' );
$galla->_brand_banished( '192.0.2.9', 0 );
ok( $galla->{marks}{banished}{'192.0.2.9'}{expires} > time + 300_000_000, 'a ban with no end is branded for years' );
$galla->_brand_banished( '192.0.2.9', 600 );
ok( $galla->{marks}{banished}{'192.0.2.9'}{expires} <= time + 600, 'and one with a end after it for that long' );
$galla->_brand_banished( '192.0.2.10', undef );
ok( $galla->{marks}{banished}{'192.0.2.10'}{expires} <= time + 86400, 'one of the kur\'s length for a day' );

# a directory in its place can be read by nobody, root running the tests or not
my $feed = $dir . '/feed';
make_path($feed);
my $slot = { 'key' => 'x', 'type' => 'cidr', 'nocase' => 0, 'path' => $feed };
@said = ();
$galla->_load_namtar_file($slot);
is_deeply( $galla->{namtar_files}{x}{set}, {}, 'a list that can not be read matches nobody' );
is( scalar( grep { /can not be read/ } @said ), 1, 'and is logged' );
$galla->_sweep;
is( scalar( grep { /can not be read/ } @said ), 1, 'the once, however often it is tried' );
my $mtime = ( stat($feed) )[9];
rmdir($feed);
write_file( $feed, "192.0.2.0/24\n" );
utime( $mtime, $mtime, $feed );
$galla->_sweep;
isnt( scalar( keys( %{ $galla->{namtar_files}{x}{set} } ) ), 0, 'and is loaded once it can be, though its mtime is what it was' );

SKIP: {
	skip( 'no /dev/full here', 1 ) if ( !-w '/dev/full' );
	@said                = ();
	$galla->{eve_enable} = 1;
	$galla->{eve_log}    = '/dev/full';
	$galla->_eve_emit( 'found', {} );
	is( scalar( grep { /writing to the EVE log/ } @said ), 1, 'a EVE event that could not be written is logged' );
	$galla->{eve_enable} = 0;
}

#
# a key of several captures, one of them made to read as more
#

my $odd = "neti\x1fUS";
make_path( $dir . '/rules/json' );
write_file( $dir . '/rules/json/pair.yaml',
	"---\nmark_only: true\nrule_gates:\n  - match:\n      - { field: ip, regexp: '.' }\n  - ban_var: [ ip ]\n"
		. "  - mark: { name: pair, vars: [ user, geo ], ttl: 600 }\n" );
write_file( $dir . '/pair.toml', <<"EOC" );
run_base_dir = "$dir/run"
tablet_base_dir = "$dir/odd"
rules_dir = "$dir/rules"
ereshkigal_socket = "$dir/none.sock"
eve_enable = true
eve_log = "$dir/pair.json"
[kur.pair]
[kur.pair.w]
log = "$dir/log"
parser = "json"
rule = "json/pair"
EOC
my $pairing = App::Baphomet::Galla->new( 'config' => $dir . '/pair.toml', 'name' => 'pair' );
is( $pairing->{errorString} // '', '', 'a galla marking by a pair' );
$pairing->_handle_line( 'w', '{"ip":"192.0.2.1","user":"neti\u001fUS","geo":"x"}', $dir . '/log' );
$pairing->_handle_line( 'w', '{"ip":"192.0.2.1","user":"neti","geo":"US\u001fx"}', $dir . '/log' );
my $shown = $pairing->_cmd_marked->{marks}{pair};
is( scalar( keys( %{$shown} ) ), 2, 'two pairs are two brands, whatever is in them' );
is_deeply(
	[ sort { $a->[0] cmp $b->[0] } map { $_->{key} } values( %{$shown} ) ],
	[ [ 'neti', "US\x1fx" ], [ $odd, 'x' ] ],
	'and the marked command has each as it was'
);
open( my $eve, '<', $dir . '/pair.json' ) || die($!);
my @events = map { JSON::MaybeXS::decode_json($_) } <$eve>;
close($eve);
is_deeply(
	[ map { $_->{marks_set}[0]{key} } grep { $_->{marks_set} } @events ],
	[ "$odd\x1fx", "neti\x1fUS\x1fx" ],
	'the EVE event having the captures joined and not escaped'
);
$pairing->checkpoint;
my $again = App::Baphomet::Galla->new( 'config' => $dir . '/pair.toml', 'name' => 'pair' );
is_deeply( $again->_cmd_marked->{marks}{pair}, $shown, 'and a restart has them the same' );

done_testing;
