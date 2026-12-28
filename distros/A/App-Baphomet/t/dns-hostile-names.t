#!perl
# the names the background DNS engine asks about are hostile input, out of a
# log line or a PTR record its owner wrote. none of them may end the galla,
# and one that can be asked about has to be asked about. the DNS client is the
# real one, with only the send to the wire stood in for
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
	eval {
		require Net::DNS;
		require POE::Component::Client::DNS;
	};
	if ($@) {
		plan skip_all => 'Net::DNS or POE::Component::Client::DNS not available';
	}
} ## end BEGIN

use POE;
use App::Baphomet::Galla ();

# encodes the query as the real one does, dying where it would, then sends
# nothing... the client tries again until the timeout and answers a failure
my %sent;
{
	no warnings 'redefine';
	*Net::DNS::Resolver::Base::bgsend = sub {
		my ( $resolver, $name, $type ) = @_;
		my $packet = Net::DNS::Packet->new( $name, $type );
		$packet->data;
		$sent{ ( $packet->question )[0]->qname } = 1;
		return undef;
	};
}

my $dir = tempdir( CLEANUP => 1 );
make_path( $dir . '/rules/raw', $dir . '/run' );
open( my $fh, '>', $dir . '/rules/raw/hostile.yaml' ) || die($!);
print $fh "---\nrule_gates:\n  - message_regexp:\n      - 'bad thing from (?<NAME>.+)'\n  - ban_var:\n      - NAME\n";
close($fh);
open( $fh, '>', $dir . '/config.toml' ) || die($!);
print $fh <<"EOC";
run_base_dir = "$dir/run"
tablet_base_dir = "$dir/cache"
rules_dir = "$dir/rules"
ereshkigal_socket = "$dir/nonexistent.sock"
enable_dns = true
usedns_timeout = 1
rdns_timeout = 1

[kur.app]
ban_time = 300

[kur.app.seen]
log = "$dir/log"
parser = "raw"
rule = "raw/hostile"
usedns = "resolve_seen"
EOC
close($fh);

my $galla = App::Baphomet::Galla->new( 'config' => $dir . '/config.toml', 'name' => 'app' );
$galla->_open_rdns;
$galla->{dns_async} = 1;

# a PTR answer is handed over folded, the rest goes the real way
my $real_query = \&App::Baphomet::Galla::_dns_query_bg;
{
	no warnings 'redefine';
	*App::Baphomet::Galla::_dns_query_bg = sub {
		my ( $self, $kind, $qname, $qtype, $done ) = @_;
		if ( $qtype eq 'PTR' ) {
			$done->( ['0'] );
			return;
		}
		return $real_query->(@_);
	};
}

my @unaskable = ( 'a..b', '.foo', ( 'x' x 64 ) . '.example', '' );
my @askable   = ( '0',    'fine.example', "jos\xc3\xa9.example" );

my %answered;
my $finished;
POE::Session->create(
	'inline_states' => {
		'_start' => sub {
			$_[KERNEL]->alias_set('galla-tails-app');
			$_[KERNEL]->yield('ask');
			$_[KERNEL]->delay( 'finish', 4 );
			return;
		},
		'ask' => sub {
			# a line naming each, as a tail would hand it over
			foreach my $name ( grep { $_ ne '' } @unaskable, @askable ) {
				$galla->_handle_line( 'seen', 'bad thing from ' . $name, $dir . '/log' );
			}
			foreach my $name ( @unaskable, @askable ) {
				$galla->_resolve_hostname_async( $name,
					sub { $answered{$name} = defined( $_[0] ) ? 'addresses' : 'failure'; } );
			}
			# and a address whose owner made its PTR record the name 0
			$galla->_rdns_fire( 'ptr:192.0.2.7', time );
			return;
		},
		'finish' => sub {
			$finished = 1;
			$galla->{dns_client}->shutdown;
			$_[KERNEL]->alias_remove('galla-tails-app');
			return;
		},
	},
	'object_states' => [
		$galla => {
			'dns_start'    => '_poe_dns_start',
			'dns_answered' => '_poe_dns_answered',
		},
	],
);

ok( eval { POE::Kernel->run; 1 }, 'no name ends the event loop' ) || diag($@);
ok( $finished,                    'and it runs on to its own end' );

foreach my $name ( @unaskable, @askable ) {
	is( $answered{$name}, 'failure', '"' . substr( $name, 0, 20 ) . '" was answered as a failure' );
}

is_deeply(
	[ sort( keys(%sent) ) ],
	[ sort( '0', 'fine.example', 'xn--jos-dma.example' ) ],
	'the askable names were asked about, as the names they are, and no other was'
);

ok( exists( $galla->{rdns_cache}{'fwd:0'} ),           'a PTR of 0 has its forward confirmation looked up' );
ok( !$galla->{rdns_cache}{'fwd:0'}{inflight},          'and it settles' );
ok( !defined( $galla->{rdns_cache}{'fwd:0'}{answer} ), 'as a failure here, nothing having answered' );

# a PTR record with no data, as it comes off the wire
my $packet = Net::DNS::Packet->new( '7.2.0.192.in-addr.arpa', 'PTR' );
$packet->push( 'answer' => Net::DNS::RR->new('7.2.0.192.in-addr.arpa. 60 IN PTR') );
$packet->push( 'answer' => Net::DNS::RR->new('7.2.0.192.in-addr.arpa. 60 IN PTR crawl.example.com.') );
is_deeply( App::Baphomet::Galla::_dns_fold( $packet, 'PTR' ),
	['crawl.example.com'], 'a PTR record naming nothing is left out' );

done_testing();
