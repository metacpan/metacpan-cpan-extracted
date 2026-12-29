#!perl
# SSL_OCSP_FULL_CHAIN must only use the verified chain for OCSP requests and
# not additional certificates sent by the peer - see GH#186

use strict;
use warnings;
use Net::SSLeay;
use Socket;
use IO::Socket::SSL;
use IO::Socket::SSL::Utils;

do './testlib.pl' || do './t/testlib.pl' || die "no testlib";

if ( ! IO::Socket::SSL->can_ocsp_full_chain ) {
    print "1..0 # Skipped: no support for SSL_OCSP_FULL_CHAIN\n";
    exit;
}

$|=1;
print "1..5\n";

my $ca_subj = { commonName => 'IO::Socket::SSL Test CA' };
my ($ca,$cakey) = CERT_create(CA => 1, subject => $ca_subj);
my ($leaf,$leafkey) = CERT_create(
    subject => { commonName => 'server.local' },
    subjectAltNames => [[ DNS => 'server.local' ]],
    ext => [{ sn => 'authorityInfoAccess',
	data => 'OCSP - URI:http://leaf.ocsp.test/' }],
    issuer => [ $ca,$cakey ],
);
# an additional certificate sent by the server, which is not part of the
# verified chain. Its OCSP URI should never be used by the client.
my ($rogue) = CERT_create(
    subject => { commonName => 'rogue' },
    ext => [{ sn => 'authorityInfoAccess',
	data => 'OCSP - URI:http://rogue.ocsp.test/' }],
    issuer => [ $ca,$cakey ],
);

my $server = IO::Socket::SSL->new(
    LocalAddr => '127.0.0.1',
    LocalPort => 0,
    Listen => 2,
    SSL_cert => [ $leaf, $rogue ],
    SSL_key => $leafkey,
) || do {
    print "not ok # server creation failed: $SSL_ERROR\n";
    exit;
};
ok(1,"Server Initialization");
my $saddr = $server->sockhost.':'.$server->sockport;

defined( my $pid = fork() ) || die $!;
if ( $pid == 0 ) {
    close($server);
    my $client = IO::Socket::SSL->new(
	PeerAddr => $saddr,
	Domain => AF_INET,
	SSL_ca => [ $ca ],
	SSL_verifycn_name => 'server.local',
	SSL_verifycn_scheme => 'http',
	SSL_ocsp_mode => SSL_OCSP_NO_STAPLE|SSL_OCSP_FULL_CHAIN,
    ) or do {
	print "not ok # client ssl connect: $SSL_ERROR\n";
	exit;
    };
    ok(1,"client ssl connect");
    my @peer = $client->peer_certificates;
    ok(@peer == 2,"server sent 2 certificates");
    my @chain = map { CERT_asHash($_)->{subject}{commonName} }
	$client->chain_certificates;
    ok("@chain" eq "server.local IO::Socket::SSL Test CA",
	"verified chain: @chain");
    my $resolver = $client->ocsp_resolver;
    my %req = $resolver->requests;
    my @uri = sort keys %req;
    ok("@uri" eq "http://leaf.ocsp.test/",
	"OCSP requests only for verified chain: @uri");
    exit;
}

my $csock = $server->accept;
wait;
