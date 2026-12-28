#!perl
# under usedns a hostname off the log is counted by, and a tablet is read a
# line at a time... so a value with a newline in it must not get to write a row
# of its own, which would be a score for whoever it names
use 5.006;
use strict;
use warnings;
use Test::More;
use File::Temp    qw( tempdir );
use File::Path    qw( make_path );
use JSON::MaybeXS qw( encode_json );

BEGIN {
	eval { require Ereshkigal::Client; };
	if ($@) {
		plan skip_all => 'Ereshkigal::Client not available';
	}
}

use App::Baphomet::Galla ();

my $dir = tempdir( CLEANUP => 1 );
make_path( $dir . '/rules/json', $dir . '/run' );
open( my $fh, '>', $dir . '/rules/json/fail.yaml' ) || die($!);
print $fh "rule_gates:\n  - gate:\n      - field: ev\n        values: [ fail ]\n  - ban_var: [ src ]\n";
close($fh);
open( $fh, '>', $dir . '/config.toml' ) || die($!);
print $fh <<"EOC";
run_base_dir = "$dir/run"
tablet_base_dir = "$dir/cache"
rules_dir = "$dir/rules"
ereshkigal_socket = "$dir/nonexistent.sock"
max_score = 5
enable_dns = true

[kur.app]
ban_time = 300

[kur.app.w]
log = "$dir/log"
parser = "json"
rule = "json/fail"
usedns = "resolve_ban"
EOC
close($fh);

my %asked;

sub new_galla {
	my ($mode) = @_;

	my $galla = App::Baphomet::Galla->new( 'config' => $dir . '/config.toml', 'name' => 'app' );
	# set here as a host with no Net::DNS has it as no
	$galla->{watchers}{w}{settings}{usedns} = $mode;
	$galla->{dns_resolve} = sub { $asked{ $_[0] } = 1; return ['192.0.2.50']; };
	return $galla;
}

sub feed {
	my ( $galla, $src ) = @_;
	$galla->_handle_line( 'w', encode_json( { 'ev' => 'fail', 'src' => $src } ), $dir . '/log' );
	return;
}

my $victim = '198.51.100.7';
my @forged
	= ( "x\n$victim," . time . ",4,,\n", "x\r$victim", "bad host.example", "tab\there.example", "nul\0.example" );

foreach my $mode ( 'resolve_ban', 'resolve_seen', 'no' ) {
	my $galla = new_galla($mode);
	%asked = ();
	foreach my $value (@forged) {
		feed( $galla, $value );
	}
	is_deeply( $galla->{counters}, {}, 'under ' . $mode . ' a value that is no hostname is not counted' );
	is_deeply( \%asked,            {}, '... nor looked up' );
	is( $galla->{stats}{hostname_dropped}, scalar(@forged), '... and is ticked as dropped' );
	is( $galla->{stats}{matched},          scalar(@forged), '... the lines still matching' );
} ## end foreach my $mode ( 'resolve_ban', 'resolve_seen'...)

# what a hostname can be is still counted by
my $galla = new_galla('resolve_ban');
my @names = ( 'host.example', '_under.example', 'xn--jos-dma.example', "jos\x{e9}.example", '10-0-0-1.example' );
foreach my $name (@names) {
	feed( $galla, $name );
}
is( scalar( keys( %{ $galla->{counters} } ) ), scalar(@names), 'a hostname still is, what ever one is made of' );

# and the tablet holds however a newline got into a bucket
$galla->{counters} = {
	"x\n$victim," . time . ",4,,\n" => [ [ time, 1, "json/fail\n$victim,1,1,,", "neti\r\n$victim,1,1,," ] ],
	'192.0.2.9'                     => [ [ time, 2, 'json/fail',                'neti' ] ],
};
$galla->checkpoint;
my $reborn = new_galla('resolve_ban');
ok( !exists( $reborn->{counters}{$victim} ), 'a newline in a bucket writes no row of its own' );
is( scalar( keys( %{ $reborn->{counters} } ) ), 2, 'each bucket coming back as the one it was' );
is_deeply(
	$reborn->{counters}{'192.0.2.9'},
	[ [ $reborn->{counters}{'192.0.2.9'}[0][0], 2, 'json/fail', 'neti' ] ],
	'and one with none just as it was'
);

done_testing();
