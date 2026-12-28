#!perl
# a hit past its find_time stays in its bucket until the next hit there or the
# sweeper clears it... so everything that reads a bucket, and not only what
# counts into one, has to leave it out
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
make_path( $dir . '/rules/raw', $dir . '/run' );

sub rule {
	my ( $name, @lines ) = @_;

	open( my $rule_fh, '>', $dir . '/rules/raw/' . $name . '.yaml' ) || die($!);
	print $rule_fh join( "\n", @lines ) . "\n";
	close($rule_fh);
	return;
}
rule( 'quick', 'rule_gates:',    '  - message_regexp: ["^quick %%%%SRC%%%%"]', '  - ban_var: [ SRC ]' );
rule( 'slow',  'rule_gates:',    '  - message_regexp: ["^slow %%%%SRC%%%%"]',  '  - ban_var: [ SRC ]' );
rule( 'own',   'find_time: 100', 'rule_gates:', '  - message_regexp: ["^own %%%%SRC%%%%"]', '  - ban_var: [ SRC ]' );
rule(
	'scored', 'rule_gates:',
	'  - message_regexp: ["^s %%%%SRC%%%%"]',
	'  - ban_var: [ SRC ]',
	'  - scored: { above: 3 }'
);
rule(
	'breadth',
	'rule_gates:',
	'  - message_regexp: ["^b %%%%SRC%%%%"]',
	'  - ban_var: [ SRC ]',
	'  - breadth: { rules: 2, seconds: 86000 }'
);

# a galla whose watchers are each a name and its settings
sub galla_of {
	my (%watchers) = @_;

	my $config = <<"EOC";
run_base_dir = "$dir/run"
tablet_base_dir = "$dir/cache"
rules_dir = "$dir/rules"
ereshkigal_socket = "$dir/nonexistent.sock"
max_score = 50
find_time = 600

[kur.app]
ban_time = 300
EOC
	foreach my $name ( sort( keys(%watchers) ) ) {
		$config .= "\n[kur.app.$name]\nlog = \"$dir/log\"\nparser = \"raw\"\n$watchers{$name}\n";
	}
	open( my $config_fh, '>', $dir . '/config.toml' ) || die($!);
	print $config_fh $config;
	close($config_fh);
	unlink( glob( $dir . '/cache/*' ) );
	return App::Baphomet::Galla->new( 'config' => $dir . '/config.toml', 'name' => 'app' );
} ## end sub galla_of

my $address = '192.0.2.7';

# hits of a rule, one each of the passed ages in seconds, the oldest first
sub aged {
	my ( $rule_name, @ages ) = @_;

	return [ map { [ time - $_, 1, $rule_name, undef ] } @ages ];
}

#
# all of it past the find_time
#

my $galla = galla_of( 'w' => 'rule = [ "raw/quick", "raw/slow", "raw/scored", "raw/breadth" ]' );
$galla->{counters}{$address} = aged( 'raw/quick', 7200, 7200, 7200, 7200 );
is( $galla->_address_score( $address, 0 ), 0, 'hits past the find_time add up to nothing' );
is_deeply( $galla->_rules_hit( $address, 0 ), [], 'and are no rule\'s' );
is_deeply( $galla->_cmd_accused->{accused},   {}, 'accused leaves the address out' );
is( $galla->_cmd_status->{tracked_ips}, 0, 'and status does not count it' );

$galla->_handle_line( 'w', 's ' . $address, $dir . '/log' );
$galla->_handle_line( 'w', 'b ' . $address, $dir . '/log' );
is_deeply(
	[ map { $_->[2] } @{ $galla->{counters}{$address} } ],
	[ ('raw/quick') x 4 ],
	'neither a scored nor a breadth gate holds on them, so neither rule counted'
);

#
# some of it
#

$galla->{counters}{$address} = aged( 'raw/quick', 7200, 601, 500, 10 );
is( $galla->_address_score( $address, 0 ),         2, 'the live ones still add up' );
is( $galla->_address_score( $address, time - 60 ), 1, 'and a shorter reach back is still a shorter one' );
my $accused = $galla->_cmd_accused->{accused}{$address};
is( $accused->{hits},  2, 'accused counts the live ones' );
is( $accused->{score}, 2, 'and scores them' );
ok( abs( $accused->{first} - ( time - 500 ) ) <= 1, 'from the oldest of them' );
is( $galla->_cmd_status->{tracked_ips}, 1, 'status counts the address once any is live' );

# what is read is what the next hit is added to
my $read = $galla->_address_score( $address, 0 );
$galla->_handle_line( 'w', 'quick ' . $address, $dir . '/log' );
is( scalar( @{ $galla->{counters}{$address} } ), $read + 1, 'the next hit is added to just what was read' );

# at the very edge, where counting has it gone
$galla->{counters}{$address} = aged( 'raw/quick', 600 );
is( $galla->_address_score( $address, 0 ), 0, 'a hit of just the find_time is gone, as it is to the counting' );

# observe mode's
$galla->{counters}        = {};
$galla->{shadow_counters} = { $address => aged( 'raw/quick', 7200, 10 ) };
is( $galla->_address_score( $address, 0 ), 1, 'the shadow bucket is read the same' );
is_deeply( $galla->_rules_hit( $address, 0 ), ['raw/quick'], 'by both' );

#
# two find_times in the one shared bucket, where the longest is what counts
#

$galla                       = galla_of( 'a' => 'rule = "raw/quick"', 'b' => "rule = \"raw/slow\"\nfind_time = 3600" );
$galla->{counters}{$address} = aged( 'raw/quick', 1200 );
$read                        = $galla->_address_score( $address, 0 );
is( $read, 1, 'a hit a watcher of a longer find_time still counts is still read' );
$galla->_handle_line( 'b', 'slow ' . $address, $dir . '/log' );
is( scalar( @{ $galla->{counters}{$address} } ), $read + 1, 'as that watcher does count it' );

#
# a rule with a find_time and so a bucket of its own
#

$galla = galla_of( 'w' => "rule = [ \"raw/quick\", \"raw/own\" ]\nallow_per_rule_thresholds = true" );
$galla->{counters}{$address}                 = aged( 'raw/quick', 200 );
$galla->{rule_counters}{'raw/own'}{$address} = aged( 'raw/own',   200, 50 );
is( $galla->_address_score( $address, 0 ), 2, 'a bucket goes by the find_time of its own rule' );
$accused = $galla->_cmd_accused->{accused}{$address};
is( $accused->{hits},                   2, 'in accused as well' );
is( $accused->{rules}{'raw/own'}{hits}, 1, 'and in its breakdown by rule' );
$galla->{rule_counters}{'raw/own'}{$address} = aged( 'raw/own', 200 );
ok( !defined( $galla->_cmd_accused->{accused}{$address}{rules} ), 'which leaves out a rule with none live' );

# a bucket restored from before its rule lost its own find_time
$galla->{rule_counters} = { 'raw/gone' => { $address => aged( 'raw/gone', 7200, 300 ) } };
is( $galla->_address_score( $address, 0 ), 2, 'one of a rule nothing counts by now goes by the longest find_time' );

#
# subnets
#

$galla = galla_of( 'w' => "rule = \"raw/quick\"\nban_subnet_v4 = 24\nsubnet_find_time = 1000" );
$galla->{subnet_counters} = {
	'v4' => {
		'192.0.2.0/24'    => [ [ time - 5000, 1, $address ] ],
		'198.51.100.0/24' => [ [ time - 900,  1, '198.51.100.1' ] ]
	},
	'v6' => { '2001:db8::/64' => [ [ time - 1001, 1, '2001:db8::1' ] ] },
};
is( $galla->_cmd_status->{tracked_subnets}, 1, 'status counts the subnets with a live tally' );

done_testing();
