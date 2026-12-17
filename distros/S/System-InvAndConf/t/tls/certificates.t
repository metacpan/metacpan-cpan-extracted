#!perl
use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Test::More;
use File::Basename qw(dirname);
use File::Path     qw(make_path);
use File::Slurp    qw(read_file write_file);
use File::Spec     qw();
use File::Temp     qw(tempdir);
use System::InvAndConf::Util;
use System::InvAndConf::TLS;
use System::InvAndConf::TLS::Inventory::Certificates;

if ( !eval { require Net::SSLeay; 1 } ) {
	plan skip_all => 'Net::SSLeay not installed';
}

my $C    = 'System::InvAndConf::TLS::Inventory::Certificates';
my $data = dirname(__FILE__) . '/../data';

my %pem = (
	leaf => scalar( read_file( $data . '/tls-leaf.pem' ) ),
	ca   => scalar( read_file( $data . '/tls-ca.pem' ) ),
	ed   => scalar( read_file( $data . '/tls-ed25519.pem' ) ),
);
my $leaf_der = read_file( $data . '/tls-leaf.der', binmode => ':raw' );
# Not a real key, only something PEM shaped that is not a certificate.
my $fake_key = "-----BEGIN PRIVATE KEY-----\nbm90IGEga2V5\n-----END PRIVATE KEY-----\n";

my $root = tempdir( CLEANUP => 1 );
$System::InvAndConf::Util::ROOT = $root;
my $put_in = sub {
	my ( $path, $content ) = @_;
	make_path( dirname( $root . $path ) );
	write_file( $root . $path, { binmode => ':raw' }, $content );
};

# read_certificate
my $leaf = $C->read_certificate( $data . '/tls-leaf.pem' );
is( $leaf->{error},       undef,             'leaf read' );
is( $leaf->{common_name}, 'www.example.org', 'common name' );
like( $leaf->{subject}, qr/CN=www\.example\.org/, 'subject' );
like( $leaf->{issuer},  qr/CN=Example Test CA/,   'issuer' );
is(
	$leaf->{sans},
	'www.example.org,example.org,192.0.2.10,2001:db8::1,email:hostmaster@example.org',
	'DNS, IPv4, IPv6, and email alt names'
);
is( $leaf->{serial},              '1001',                                                     'serial' );
is( $leaf->{not_before},          '2026-11-05T07:16:39Z',                                     'not before' );
is( $leaf->{not_after},           '2036-11-02T07:16:39Z',                                     'not after' );
is( $leaf->{key_type},            'rsa',                                                      'RSA' );
is( $leaf->{key_bits},            2048,                                                       'RSA bits' );
is( $leaf->{signature_algorithm}, 'ecdsa-with-SHA256',                                        'signed by the EC CA' );
is( $leaf->{sha256},      '3e4d27ab091bfc8776848fdaf0a8e6cfdf8cfee2a32e6d15733c9ace7325ca9a', 'fingerprint' );
is( $leaf->{self_signed}, 0,                                                                  'not self signed' );
is( $leaf->{ca},          0,                                                                  'not a CA' );
is( $leaf->{chain},       1,                                                                  'one certificate' );

my $ca = $C->read_certificate( $data . '/tls-ca.pem' );
is_deeply( [ @{$ca}{qw(key_type key_bits self_signed ca sans)} ], [ 'ec', 256, 1, 1, undef ], 'EC CA' );
is( $C->read_certificate( $data . '/tls-ed25519.pem' )->{key_type}, 'ed25519', 'Ed25519' );

$put_in->( '/x/leaf.der', $leaf_der );
is( $C->read_certificate( $root . '/x/leaf.der' )->{sha256}, $leaf->{sha256}, 'DER' );
$put_in->( '/x/combined.pem', $fake_key . $pem{ed} . $pem{ca} );
my $combined = $C->read_certificate( $root . '/x/combined.pem' );
is( $combined->{common_name}, 'router.example.org', 'the certificate after a key' );
is( $combined->{chain},       2,                    'chain counted' );
$put_in->( '/x/key.pem', $fake_key );
is( $C->read_certificate( $root . '/x/key.pem' )->{error},  'no certificate in it', 'a key alone' );
is( $C->read_certificate( $root . '/x/nope.pem' )->{error}, 'not found',            'missing' );
is( $C->read_certificate( $root . '/x' )->{error},          'not a file',           'a dir' );

# collect, Linux
$put_in->( '/etc/letsencrypt/live/www.example.org/cert.pem',           $pem{leaf} );
$put_in->( '/etc/letsencrypt/live/www.example.org/fullchain.pem',      $pem{leaf} . $pem{ca} );
$put_in->( '/etc/letsencrypt/live/www.example.org/privkey.pem',        $fake_key );
$put_in->( '/root/.acme.sh/router.example.org/router.example.org.cer', $pem{ed} );
$put_in->( '/root/.acme.sh/router.example.org/ca.cer',                 $pem{ca} );
$put_in->( '/root/.acme.sh/router.example.org/fullchain.cer',          $pem{ed} . $pem{ca} );
$put_in->(
	'/etc/nginx/sites-available/www',
	"server {\n"
		. "\tssl_certificate /etc/letsencrypt/live/www.example.org/cert.pem;\n"
		. "\tssl_certificate_key /etc/letsencrypt/live/www.example.org/privkey.pem;\n"
		. "\t# ssl_certificate /etc/nginx/commented.pem;\n"
		. "\tssl_certificate /etc/ssl/\$ssl_server_name.pem;\n"
		. "\tssl_certificate \"certs/missing.pem\";\n" . "}\n"
);
$put_in->( '/etc/nginx/empty.conf', '' );
$put_in->(
	'/etc/haproxy/haproxy.cfg',
	"global\n\tcrt-base /etc/haproxy/certs\nfrontend www\n\tbind :443 ssl crt site.pem crt /etc/haproxy/more\n"
);
$put_in->( '/etc/haproxy/certs/site.pem', $fake_key . $pem{ed} );
$put_in->( '/etc/haproxy/more/a.pem',     $pem{ca} );
$put_in->( '/etc/postfix/main.cf',
	"smtpd_tls_cert_file = /etc/ssl/mail.der\nsmtpd_tls_key_file = /etc/ssl/mail.key\n" );
$put_in->( '/etc/ssl/mail.der',   $leaf_der );
$put_in->( '/srv/certs/x.pem',    $pem{ca} );
$put_in->( '/srv/certs/junk.pem', "not a cert\n" );

my $certificates = $C->collect( os => 'linux', paths => [ '/srv/certs/*.pem', '/srv/gone.pem' ] );
my %by_path      = map { $_->{path} => $_ } @{$certificates};
is_deeply(
	[ map { $_->{path} . ' ' . $_->{sources} } @{$certificates} ],
	[
		'/etc/haproxy/certs/site.pem haproxy',
		'/etc/haproxy/more/a.pem haproxy',
		'/etc/letsencrypt/live/www.example.org/cert.pem certbot,nginx',
		'/etc/nginx/certs/missing.pem nginx',
		'/etc/ssl/mail.der postfix',
		'/root/.acme.sh/router.example.org/router.example.org.cer acme.sh',
		'/srv/certs/x.pem paths',
		'/srv/gone.pem paths',
	],
	'found every way, once each, sorted'
);
is( $by_path{'/etc/nginx/certs/missing.pem'}{error}, 'not found', 'a missing file nginx names is reported' );
is( $by_path{'/srv/gone.pem'}{error},                'not found', 'as is one paths names' );
ok( !exists( $by_path{'/srv/certs/junk.pem'} ), 'a glob match that is not a certificate is left out' );
is( $by_path{'/etc/ssl/mail.der'}{sha256},                $leaf->{sha256},      'postfix DER' );
is( $by_path{'/etc/haproxy/certs/site.pem'}{common_name}, 'router.example.org', 'haproxy crt-base' );

{
	local $System::InvAndConf::TLS::Inventory::Certificates::MAX = 2;
	is( scalar( @{ $C->collect( os => 'linux' ) } ), 2, 'capped' );
}

# Linux, the other tools and services
my $more_root = tempdir( CLEANUP => 1 );
$System::InvAndConf::Util::ROOT = $more_root;
$root                           = $more_root;
# tools' own places
$put_in->( '/var/lib/caddy/.local/share/caddy/certificates/acme-v02/www.example.org/www.example.org.crt', $pem{leaf} );
$put_in->( '/root/.lego/certificates/www.example.org.crt',                                                $pem{leaf} );
$put_in->( '/root/.lego/certificates/www.example.org.issuer.crt',                                         $pem{ca} );
$put_in->( '/etc/kubernetes/pki/apiserver.crt',                                                           $pem{leaf} );
$put_in->( '/etc/kubernetes/pki/etcd/server.crt',                                                         $pem{leaf} );
$put_in->( '/etc/pve/local/pve-ssl.pem',                                                                  $pem{leaf} );
$put_in->( '/etc/freeradius/3.0/certs/server.pem',                                                        $pem{leaf} );
# PostgreSQL, relative to data_directory
$put_in->(
	'/etc/postgresql/17/main/postgresql.conf',
	"data_directory = '/var/lib/postgresql/17/main'\nssl = on\nssl_cert_file = 'server.crt'\n"
);
$put_in->( '/var/lib/postgresql/17/main/server.crt', $pem{leaf} );
# RHEL keeps the config in the data dir
$put_in->( '/var/lib/pgsql/data/postgresql.conf', "ssl_cert_file = 'server.crt'\n" );
$put_in->( '/var/lib/pgsql/data/server.crt',      $pem{ed} );
$put_in->( '/var/lib/pgsql/data/base/1/1259',     "ssl_cert_file = '/not/walked.pem'\n" );
# OpenVPN, relative to the config's own dir, and inline
$put_in->( '/etc/openvpn/server/server.conf', "port 1194\ncert server.crt\nkey server.key\n" );
$put_in->( '/etc/openvpn/server/server.crt',  $pem{leaf} );
$put_in->( '/etc/openvpn/client/office.conf',
	"client\n<ca>\n" . $pem{ca} . "</ca>\n<cert>\n" . $pem{ed} . "</cert>\n" );
# exim's macro, and FreeRADIUS's variables, are left out
$put_in->( '/etc/exim4/exim4.conf.template',         "tls_certificate = MAIN_TLS_CERTIFICATE\n" );
$put_in->( '/etc/freeradius/3.0/mods-available/eap', "\tcertificate_file = \${certdir}/server.pem\n" );
# the rest, a line each
$put_in->( '/etc/mysql/mariadb.conf.d/50-server.cnf', "[mysqld]\nssl-cert = /etc/mysql/server.pem\n" );
$put_in->( '/etc/mysql/server.pem',                   $pem{leaf} );
$put_in->( '/etc/redis/redis.conf',                   "tls-cert-file /etc/redis/tls.crt\n" );
$put_in->( '/etc/redis/tls.crt',                      $pem{leaf} );
$put_in->( '/etc/docker/daemon.json',          qq({\n  "tls": true,\n  "tlscert": "/etc/docker/server.pem"\n}\n) );
$put_in->( '/etc/docker/server.pem',           $pem{leaf} );
$put_in->( '/etc/rsyslog.d/tls.conf',          qq(global(DefaultNetstreamDriverCertFile="/etc/rsyslog.d/cert.pem")\n) );
$put_in->( '/etc/rsyslog.d/cert.pem',          $pem{leaf} );
$put_in->( '/etc/ldap/slapd.d/cn=config.ldif', "olcTLSCertificateFile: /etc/ldap/slapd.pem\n" );
$put_in->( '/etc/ldap/slapd.pem',              $pem{leaf} );
$put_in->( '/etc/vault.d/vault.hcl',           qq(listener "tcp" {\n  tls_cert_file = "/etc/vault.d/tls.crt"\n}\n) );
$put_in->( '/etc/vault.d/tls.crt',             $pem{leaf} );
$put_in->( '/etc/squid/squid.conf',            "https_port 3129 tls-cert=/etc/squid/proxy.pem\n" );
$put_in->( '/etc/squid/proxy.pem',             $pem{leaf} );
$put_in->( '/etc/config/uhttpd',               "config uhttpd 'main'\n\toption cert '/etc/uhttpd.crt'\n" );
$put_in->( '/etc/uhttpd.crt',                  $leaf_der );

my %more = map { $_->{path} => $_ } @{ $C->collect( os => 'linux' ) };
is_deeply(
	{ map { $_ => $more{$_}{sources} } keys(%more) },
	{
		'/var/lib/caddy/.local/share/caddy/certificates/acme-v02/www.example.org/www.example.org.crt' => 'caddy',
		'/root/.lego/certificates/www.example.org.crt'                                                => 'lego',
		'/etc/kubernetes/pki/apiserver.crt'                                                           => 'kubernetes',
		'/etc/kubernetes/pki/etcd/server.crt'                                                         => 'kubernetes',
		'/etc/pve/local/pve-ssl.pem'                                                                  => 'proxmox',
		'/etc/freeradius/3.0/certs/server.pem'                                                        => 'freeradius',
		'/var/lib/postgresql/17/main/server.crt'                                                      => 'postgresql',
		'/var/lib/pgsql/data/server.crt'                                                              => 'postgresql',
		'/etc/openvpn/server/server.crt'                                                              => 'openvpn',
		'/etc/openvpn/client/office.conf'                                                             => 'openvpn',
		'/etc/mysql/server.pem'                                                                       => 'mysql',
		'/etc/redis/tls.crt'                                                                          => 'redis',
		'/etc/docker/server.pem'                                                                      => 'docker',
		'/etc/rsyslog.d/cert.pem'                                                                     => 'rsyslog',
		'/etc/ldap/slapd.pem'                                                                         => 'openldap',
		'/etc/vault.d/tls.crt'                                                                        => 'vault',
		'/etc/squid/proxy.pem'                                                                        => 'squid',
		'/etc/uhttpd.crt'                                                                             => 'uhttpd',
	},
	'each tool and service found, lego issuer, macros, variables, and the PostgreSQL data dir left out'
);
is( $more{'/etc/openvpn/client/office.conf'}{common_name}, 'router.example.org', 'inline OpenVPN cert, not its CA' );
is( $more{'/var/lib/pgsql/data/server.crt'}{key_type},     'ed25519',            'PostgreSQL config in its data dir' );

# FreeBSD
my $freebsd_root = tempdir( CLEANUP => 1 );
$System::InvAndConf::Util::ROOT = $freebsd_root;
$root                           = $freebsd_root;
$put_in->( '/usr/local/etc/letsencrypt/live/www.example.org/cert.pem', $pem{leaf} );
$put_in->( '/usr/local/etc/haproxy.conf', "frontend www\n\tbind :443 ssl crt /usr/local/etc/ssl/www.pem\n" );
$put_in->( '/usr/local/etc/ssl/www.pem',  $pem{leaf} );
is_deeply(
	[ map { $_->{path} . ' ' . $_->{sources} } @{ $C->collect( os => 'freebsd' ) } ],
	[ '/usr/local/etc/letsencrypt/live/www.example.org/cert.pem certbot', '/usr/local/etc/ssl/www.pem haproxy' ],
	'FreeBSD, certbot under /usr/local/etc'
);

# the area
my $tls = System::InvAndConf::TLS->collect( os => 'freebsd' );
is( scalar( @{ $tls->{certificates} } ), 2, 'tls.certificates' );

# a jail's symlinks are followed inside it, never out to the host
{
	my $jail = tempdir( CLEANUP => 1 );
	local $System::InvAndConf::Util::ROOT = $jail;
	$root = $jail;
	my $host_file = File::Spec->rel2abs( $data . '/tls-leaf.pem' );
	$put_in->( '/srv/archive/cert1.pem', $pem{leaf} );
	make_path( $jail . '/srv/live' );
	symlink( '/srv/archive/cert1.pem',             $jail . '/srv/live/absolute.pem' );
	symlink( '../archive/cert1.pem',               $jail . '/srv/live/relative.pem' );
	symlink( $host_file,                           $jail . '/srv/live/host.pem' );
	symlink( '../../../../../../../' . $host_file, $jail . '/srv/live/dotdot.pem' );
	symlink( 'loop.pem',                           $jail . '/srv/live/loop.pem' );
	my %found = map { $_->{path} => $_->{error} // 'read' } @{
		$C->collect(
			os    => 'none',
			paths => [ map { '/srv/live/' . $_ . '.pem' } qw(absolute relative host dotdot loop) ]
		)
	};
	is_deeply(
		\%found,
		{
			'/srv/live/absolute.pem' => 'read',
			'/srv/live/relative.pem' => 'read',
			'/srv/live/host.pem'     => 'not found',
			'/srv/live/dotdot.pem'   => 'not found',
			'/srv/live/loop.pem'     => 'outside the root',
		},
		'symlinks in a root followed within it'
	);
}

done_testing();
