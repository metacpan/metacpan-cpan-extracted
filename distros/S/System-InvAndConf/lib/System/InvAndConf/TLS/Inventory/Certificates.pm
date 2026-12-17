package System::InvAndConf::TLS::Inventory::Certificates;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English                  qw(-no_match_vars);
use File::Basename           qw(basename dirname);
use File::Find               qw();
use File::Glob               qw(bsd_glob);
use File::Slurp              qw(read_file);
use Socket                   qw(AF_INET6 inet_ntop);
use System::InvAndConf::Util qw();

=head1 NAME

System::InvAndConf::TLS::Inventory::Certificates - the TLS certificates ACME clients keep and services use

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# The most certificates reported.
our $MAX = 1024;

# Config files bigger than this are not read for certificate paths.
our $MAX_CONFIG_SIZE = 1024 * 1024;

# Certificates found where ACME clients and other tools keep them, per
# OS, each an array ref of the glob, the source it is reported as, and a
# regexp of file names to leave out, if any.
our %FILES = (
	linux => [
		[ '/etc/letsencrypt/live/*/cert.pem',                         'certbot' ],
		[ '/etc/dehydrated/certs/*/cert.pem',                         'dehydrated' ],
		[ '/root/.acme.sh/*/*.cer',                                   'acme.sh', qr/\A(?:ca|fullchain)\.cer\z/ ],
		[ '/root/.lego/certificates/*.crt',                           'lego',    qr/\.issuer\.crt\z/ ],
		[ '/etc/ssl/uacme/*/cert.pem',                                'uacme' ],
		[ '/var/lib/caddy/.local/share/caddy/certificates/*/*/*.crt', 'caddy' ],
		[ '/etc/uhttpd.crt',                                          'uhttpd' ],
		[ '/etc/pve/local/pve-ssl.pem',                               'proxmox' ],
		[ '/etc/pve/local/pveproxy-ssl.pem',                          'proxmox' ],
		[ '/etc/cockpit/ws-certs.d/*.cert',                           'cockpit' ],
		[ '/etc/cockpit/ws-certs.d/*.crt',                            'cockpit' ],
		[ '/etc/kubernetes/pki/*.crt',                                'kubernetes' ],
		[ '/etc/kubernetes/pki/etcd/*.crt',                           'kubernetes' ],
		[ '/var/lib/kubelet/pki/*.crt',                               'kubernetes' ],
		[ '/var/lib/kubelet/pki/kubelet-client-current.pem',          'kubernetes' ],
		[ '/etc/swanctl/x509/*',                                      'strongswan' ],
		[ '/etc/ipsec.d/certs/*',                                     'strongswan' ],
		[ '/etc/webmin/miniserv.pem',                                 'webmin' ],
		[ '/etc/freeradius/*/certs/server.pem',                       'freeradius' ],
		[ '/etc/raddb/certs/server.pem',                              'freeradius' ],
	],
	freebsd => [
		[ '/usr/local/etc/letsencrypt/live/*/cert.pem', 'certbot' ],
		[ '/usr/local/etc/dehydrated/certs/*/cert.pem', 'dehydrated' ],
		[ '/root/.acme.sh/*/*.cer',                          'acme.sh', qr/\A(?:ca|fullchain)\.cer\z/ ],
		[ '/root/.lego/certificates/*.crt',                  'lego',    qr/\.issuer\.crt\z/ ],
		[ '/usr/local/etc/ssl/uacme/*/cert.pem',             'uacme' ],
		[ '/var/db/caddy/data/caddy/certificates/*/*/*.crt', 'caddy' ],
		[ '/usr/local/etc/swanctl/x509/*',                   'strongswan' ],
		[ '/usr/local/etc/ipsec.d/certs/*',                  'strongswan' ],
		[ '/usr/local/etc/webmin/miniserv.pem',              'webmin' ],
		[ '/usr/local/etc/raddb/certs/server.pem',           'freeradius' ],
	],
);

# The configs of services read for the certificates they use, per OS,
# each service to the globs of the dirs walked or files read. A relative
# path is taken as under the dir, or the dir of the file, except as
# %RELATIVE_TO_FILE and %BASE_DIRECTIVES say.
our %CONFIGS = (
	linux => {
		nginx      => ['/etc/nginx'],
		apache     => [ '/etc/apache2', '/etc/httpd' ],
		haproxy    => ['/etc/haproxy'],
		lighttpd   => ['/etc/lighttpd'],
		stunnel    => ['/etc/stunnel'],
		hitch      => ['/etc/hitch'],
		squid      => ['/etc/squid'],
		uhttpd     => ['/etc/config/uhttpd'],
		postfix    => ['/etc/postfix/main.cf'],
		dovecot    => ['/etc/dovecot'],
		exim       => [ '/etc/exim4',           '/etc/exim' ],
		opensmtpd  => [ '/etc/smtpd.conf',      '/etc/opensmtpd' ],
		openldap   => [ '/etc/ldap/slapd.conf', '/etc/ldap/slapd.d', '/etc/openldap' ],
		freeradius => [ '/etc/freeradius',      '/etc/raddb' ],
		postgresql =>
			[ '/etc/postgresql', '/var/lib/pgsql/data/postgresql*.conf', '/var/lib/pgsql/*/data/postgresql*.conf' ],
		mysql       => [ '/etc/mysql', '/etc/my.cnf', '/etc/my.cnf.d' ],
		redis       => [ '/etc/redis', '/etc/redis.conf' ],
		mosquitto   => ['/etc/mosquitto'],
		openvpn     => ['/etc/openvpn'],
		grafana     => ['/etc/grafana/grafana.ini'],
		vault       => ['/etc/vault.d'],
		consul      => ['/etc/consul.d'],
		nomad       => ['/etc/nomad.d'],
		zabbix      => ['/etc/zabbix'],
		docker      => ['/etc/docker/daemon.json'],
		rsyslog     => [ '/etc/rsyslog.conf', '/etc/rsyslog.d' ],
		'syslog-ng' => ['/etc/syslog-ng'],
		unbound     => ['/etc/unbound'],
	},
	freebsd => {
		nginx       => ['/usr/local/etc/nginx'],
		apache      => ['/usr/local/etc/apache24'],
		haproxy     => ['/usr/local/etc/haproxy.conf'],
		lighttpd    => ['/usr/local/etc/lighttpd'],
		stunnel     => ['/usr/local/etc/stunnel'],
		hitch       => ['/usr/local/etc/hitch.conf'],
		squid       => ['/usr/local/etc/squid'],
		postfix     => ['/usr/local/etc/postfix/main.cf'],
		dovecot     => ['/usr/local/etc/dovecot'],
		exim        => ['/usr/local/etc/exim'],
		opensmtpd   => ['/usr/local/etc/mail/smtpd.conf'],
		openldap    => ['/usr/local/etc/openldap'],
		freeradius  => ['/usr/local/etc/raddb'],
		postgresql  => ['/var/db/postgres/data*/postgresql*.conf'],
		mysql       => [ '/usr/local/etc/mysql', '/usr/local/etc/my.cnf' ],
		redis       => ['/usr/local/etc/redis.conf'],
		mosquitto   => ['/usr/local/etc/mosquitto'],
		openvpn     => ['/usr/local/etc/openvpn'],
		grafana     => [ '/usr/local/etc/grafana',   '/usr/local/etc/grafana.ini' ],
		vault       => [ '/usr/local/etc/vault.hcl', '/usr/local/etc/vault.d' ],
		consul      => ['/usr/local/etc/consul.d'],
		nomad       => ['/usr/local/etc/nomad'],
		zabbix      => ['/usr/local/etc/zabbix*'],
		rsyslog     => [ '/usr/local/etc/rsyslog.conf',   '/usr/local/etc/rsyslog.d' ],
		'syslog-ng' => [ '/usr/local/etc/syslog-ng.conf', '/usr/local/etc/syslog-ng' ],
		unbound     => [ '/usr/local/etc/unbound',        '/var/unbound' ],
	},
);

# How each service names its certificate, the path in $1. A line may
# have several for haproxy, one per crt on a bind line.
our %DIRECTIVES = (
	nginx       => qr/^\s*ssl_certificate\s+["']?([^"';\s]+)/,
	apache      => qr/^\s*SSLCertificateFile\s+["']?([^"'\s]+)/i,
	haproxy     => qr/\bcrt\s+["']?([^"'\s]+)/,
	lighttpd    => qr/^\s*ssl\.pemfile\s*=\s*"([^"]+)"/,
	stunnel     => qr/^\s*cert\s*=\s*(\S+)/,
	hitch       => qr/^\s*(?:pem-file|cert)\s*=\s*"([^"]+)"/,
	squid       => qr/^\s*https?_port\b.*?\b(?:tls-)?cert=(\S+)/,
	uhttpd      => qr/^\s*option\s+cert\s+["']?([^"'\s]+)/,
	postfix     => qr/^\s*smtpd?_tls_cert_file\s*=\s*(\S+)/,
	dovecot     => qr/^\s*ssl_cert\s*=\s*<\s*(\S+)/,
	exim        => qr/^\s*tls_certificate\s*=\s*(\S+)/,
	opensmtpd   => qr/^\s*pki\s+\S+\s+cert\s+"?([^"\s]+)/,
	openldap    => qr/^\s*(?:olc)?TLSCertificateFile:?\s+(\S+)/i,
	freeradius  => qr/^\s*certificate_file\s*=\s*["']?([^"'\s]+)/,
	postgresql  => qr/^\s*ssl_cert_file\s*=\s*'([^']+)'/,
	mysql       => qr/^\s*ssl[-_]cert\s*=\s*["']?([^"'\s]+)/,
	redis       => qr/^\s*tls-cert-file\s+["']?([^"'\s]+)/,
	mosquitto   => qr/^\s*certfile\s+(\S+)/,
	openvpn     => qr/^\s*cert\s+["']?([^"'\s]+)/,
	grafana     => qr/^\s*cert_file\s*=\s*["']?([^"'\s]+)/,
	vault       => qr/^\s*tls_cert_file\s*=\s*"([^"]+)"/,
	consul      => qr/^\s*cert_file\s*=\s*"([^"]+)"/,
	nomad       => qr/^\s*cert_file\s*=\s*"([^"]+)"/,
	zabbix      => qr/^\s*TLSCertFile\s*=\s*(\S+)/,
	docker      => qr/"tlscert"\s*:\s*"([^"]+)"/,
	rsyslog     => qr/DefaultNetstreamDriverCertFile\s*=?\s*["']?([^"'\s)]+)/i,
	'syslog-ng' => qr/\bcert[-_]file\s*\(\s*["']([^"']+)["']/,
	unbound     => qr/^\s*tls-service-pem\s*:\s*["']?([^"'\s]+)/,
);

# Services whose relative paths are under the dir of the config file
# naming them, as OpenVPN's under /etc/openvpn/server, rather than their
# config dir.
our %RELATIVE_TO_FILE = ( openvpn => 1, postgresql => 1 );

# Lines setting the dir a service's relative paths are under, the dir in
# $1, for the lines after it in that file.
our %BASE_DIRECTIVES = (
	haproxy    => qr/^\s*crt-base\s+(\S+)/,
	postgresql => qr/^\s*data_directory\s*=\s*'([^']+)'/,
);

# Short names for the public key types, by OpenSSL's short name.
our %KEY_TYPES = (
	rsaEncryption    => 'rsa',
	'id-ecPublicKey' => 'ec',
	ED25519          => 'ed25519',
	ED448            => 'ed448',
	dsaEncryption    => 'dsa',
);

=head1 SYNOPSIS

    use System::InvAndConf::TLS::Inventory::Certificates;

    my $certificates = System::InvAndConf::TLS::Inventory::Certificates->collect;

=head1 DESCRIPTION

Collects the TLS certificates on the host that something serves or
renews, not the CA certificates of the trust store. They are found in
three ways...

- Where tools keep them :: The globs in C<%FILES>. The ACME clients
certbot, C<live/*/cert.pem> under C</etc/letsencrypt>, or
C</usr/local/etc/letsencrypt> on FreeBSD, dehydrated, acme.sh, minus its
C<ca.cer> and C<fullchain.cer>, lego, minus its issuer certificates,
uacme, and Caddy's own. Also Proxmox's, Cockpit's, Kubernetes' PKI and
kubelet certificates, strongSwan's, Webmin's, FreeRADIUS's default
C<certs/server.pem>, and OpenWrt's C</etc/uhttpd.crt>.

- What services are set up to use :: The lines in C<%DIRECTIVES> naming
a certificate, in the configs C<%CONFIGS> lists, such as nginx's
C<ssl_certificate>, haproxy's C<crt>, with C<crt-base>, and a dir given
to it read for its files, postfix's C<smtpd_tls_cert_file>, and
PostgreSQL's C<ssl_cert_file>, relative to its C<data_directory>. Also
lighttpd, stunnel, hitch, Squid, uhttpd, dovecot, exim, OpenSMTPD,
OpenLDAP, both C<slapd.conf> and C<cn=config>, FreeRADIUS, MySQL and
MariaDB, Redis, Mosquitto, OpenVPN, Grafana, Vault, Consul, Nomad,
Zabbix, Docker, rsyslog, syslog-ng, and Unbound. Config dirs, such as
C</etc/nginx>, are walked, each file read for those lines, so a site in
C<sites-available> counts even if not enabled. Paths with variables or
macros in them, such as nginx's C<$ssl_server_name> or exim's
C<MAIN_TLS_CERTIFICATE>, are left out. An OpenVPN config with the
certificate inline, in a C<< <cert> >> block, is reported as the config
file.

- C<paths> :: Globs of more, see L</collect>.

Only the first certificate in each file is reported, the server's own in
a full chain, with C<chain> saying how many the file has. PEM and DER are
read. A file can be found several ways, as certbot's and nginx's, so is
reported once with every source. Private keys are never read, a file
holding a key and certificate, as haproxy takes, having its certificate
read past the key.

Needs L<Net::SSLeay>, which IO::Socket::SSL already needs.

=head1 METHODS

=head2 collect

Returns an array ref of hash refs sorted by path, at most 1024, each as
from L</read_certificate> plus...

- path :: The file.

- sources :: The ways it was found, sorted and comma separated, the
sources of C<%FILES>, the services of C<%CONFIGS>, and C<paths>, such as
C<certbot,nginx>.

A file a service config or C<paths> names without a wildcard is reported
even if not there or not a certificate, with C<error> saying so, as that
is a service set up to use what is not there. Those a glob turns up
that are not certificates are left out.

Under C<$ROOT> of L<System::InvAndConf::Util>, such as a jail's, files
are found as L<System::InvAndConf::Util/resolve_in_root> does, so a
symlink there can not lead to the host's files. One that can not be
followed has C<error> C<outside the root>.

Takes...

- os :: The OS, as C<$OSNAME>, for where to look. Default :: C<$OSNAME>.
On any other OS, only C<paths> are read.

- paths :: Array ref of globs of more certificates, such as
C</srv/certs/*.pem>. Default :: none

Dies if L<Net::SSLeay> can not be loaded.

    my $certificates = System::InvAndConf::TLS::Inventory::Certificates->collect( paths => ['/srv/certs/*.pem'] );
    # [ { path => '/etc/letsencrypt/live/www.example.org/cert.pem', sources => 'certbot,nginx', error => undef,
    #     common_name => 'www.example.org', sans => 'www.example.org,example.org',
    #     not_after => '2027-02-03T11:22:33Z', ... } ]

=cut

sub collect {
	my ( $class, %opts ) = @_;

	require Net::SSLeay;
	my $os   = lc( $opts{os} // $OSNAME );
	my $root = $System::InvAndConf::Util::ROOT;

	# path => { source => 1 }
	my %sources_of;
	# paths that must be there, as something names them
	my %named;
	# OpenVPN config path => the PEM of its inline certificate
	my %inline;

	foreach my $file_entry ( @{ $FILES{$os} // [] } ) {
		my ( $glob, $source, $skip_names ) = @{$file_entry};
		foreach my $full ( bsd_glob( $root . $glob ) ) {
			next if !-f $full;
			next if defined($skip_names) && basename($full) =~ $skip_names;
			$sources_of{ substr( $full, length($root) ) }{$source} = 1;
		}
	}

	my $configs = $CONFIGS{$os} // {};
	foreach my $service ( sort( keys( %{$configs} ) ) ) {
		# Each config file, its path on disk, to the dir relative paths in it
		# are under, the config dir, or for %RELATIVE_TO_FILE, its own dir.
		my %base_dir_of;
		foreach my $location_glob ( @{ $configs->{$service} } ) {
			foreach my $full_location ( bsd_glob( $root . $location_glob ) ) {
				my $location = substr( $full_location, length($root) );
				if ( -f $full_location ) {
					$base_dir_of{$full_location} = dirname($location);
					next;
				}
				next if !-d $full_location;
				File::Find::find(
					{
						no_chdir => 1,
						wanted   => sub {
							return if !-f $File::Find::name;
							$base_dir_of{$File::Find::name} = $location;
							if ( $RELATIVE_TO_FILE{$service} ) {
								$base_dir_of{$File::Find::name}
									= dirname( substr( $File::Find::name, length($root) ) );
							}
						},
					},
					$full_location
				);
			} ## end foreach my $full_location ( bsd_glob( $root . $location_glob...))
		} ## end foreach my $location_glob ( @{ $configs->{$service...}})

		foreach my $config_file ( sort( keys(%base_dir_of) ) ) {
			# where it really is, a symlink in the root not leading out of it
			my $config_disk = System::InvAndConf::Util::resolve_in_root( substr( $config_file, length($root) ) );
			next if !defined($config_disk) || ( -s $config_disk // 0 ) > $MAX_CONFIG_SIZE;
			my $content  = read_file( $config_disk, err_mode => 'quiet' ) // '';
			my $base_dir = $base_dir_of{$config_file};

			if (   $service eq 'openvpn'
				&& $content =~ /<cert>\s*(-----BEGIN CERTIFICATE-----.*?-----END CERTIFICATE-----)\s*<\/cert>/s )
			{
				my $config_path = substr( $config_file, length($root) );
				$inline{$config_path}               = $1 . "\n";
				$sources_of{$config_path}{$service} = 1;
				$named{$config_path}                = 1;
			}

			foreach my $line ( split( /\n/, $content ) ) {
				next if $line =~ /^\s*[#;]/;
				if ( defined( $BASE_DIRECTIVES{$service} ) && $line =~ $BASE_DIRECTIVES{$service} ) {
					$base_dir = $1;
					next;
				}
				my @found_paths = ( $line =~ /$DIRECTIVES{$service}/g );
				foreach my $found_path (@found_paths) {
					# variables, and macros such as exim's MAIN_TLS_CERTIFICATE
					next if $found_path =~ /[\$%]/;
					next if $found_path =~ m{\A[A-Z_][A-Z0-9_]*(?:/|\z)};
					if ( $found_path !~ m{\A/} ) {
						$found_path = $base_dir . '/' . $found_path;
					}
					# haproxy loads every file in a dir given as crt.
					my $found_disk = System::InvAndConf::Util::resolve_in_root($found_path);
					if ( defined($found_disk) && -d $found_disk ) {
						foreach my $full ( bsd_glob( $found_disk . '/*' ) ) {
							next if !-f $full;
							$sources_of{ $found_path . '/' . basename($full) }{$service} = 1;
						}
						next;
					}
					$sources_of{$found_path}{$service} = 1;
					$named{$found_path} = 1;
				} ## end foreach my $found_path (@found_paths)
			} ## end foreach my $line ( split( /\n/, $content ) )
		} ## end foreach my $config_file ( sort( keys(%base_dir_of...)))
	} ## end foreach my $service ( sort( keys( %{$configs} )...))

	foreach my $glob ( @{ $opts{paths} // [] } ) {
		if ( $glob !~ /[*?\[{]/ ) {
			$sources_of{$glob}{paths} = 1;
			$named{$glob} = 1;
			next;
		}
		foreach my $full ( bsd_glob( $root . $glob ) ) {
			next if !-f $full;
			$sources_of{ substr( $full, length($root) ) }{paths} = 1;
		}
	} ## end foreach my $glob ( @{ $opts{paths} // [] } )

	my @certificates;
	foreach my $path ( sort( keys(%sources_of) ) ) {
		last if scalar(@certificates) >= $MAX;
		my $disk_path   = System::InvAndConf::Util::resolve_in_root($path) // '';
		my $certificate = $class->read_certificate( $disk_path, content => $inline{$path} );
		# a path that can not be followed under the root, such as a symlink loop
		$certificate->{error} = 'outside the root' if $disk_path eq '' && !defined( $inline{$path} );
		next if defined( $certificate->{error} ) && !$named{$path};
		push(
			@certificates,
			{
				path    => $path,
				sources => join( ',', sort( keys( %{ $sources_of{$path} } ) ) ),
				%{$certificate},
			}
		);
	} ## end foreach my $path ( sort( keys(%sources_of) ) )

	return \@certificates;
} ## end sub collect

=head2 read_certificate

Reads the first certificate of a PEM or DER file, or of C<content>, PEM
text, if given, such as an OpenVPN config's inline C<< <cert> >>, the
path then only being where it is from. Returns a hash ref of...

- error :: Undef, or why there is nothing else, C<not found>, C<not a
file>, C<could not be read>, or C<no certificate in it>, the rest then
being undef.

- subject, issuer :: In RFC 2253 form, such as
C<CN=www.example.org,O=Example>.

- common_name :: The subject's CN, or undef.

- sans :: The subject alt names, comma separated, DNS names and IPs as
is, emails as C<email:...>, and URIs as C<uri:...>. Undef if none.

- serial :: In uppercase hex.

- not_before, not_after :: In UTC, such as C<2027-02-03T11:22:33Z>.

- key_type :: C<rsa>, C<ec>, C<ed25519>, C<ed448>, C<dsa>, or OpenSSL's
short name for another.

- key_bits :: The key's size in bits.

- signature_algorithm :: Such as C<sha256WithRSAEncryption>.

- sha256 :: The certificate's SHA256 fingerprint, lowercase hex.

- self_signed :: 1 if its subject is its issuer, else 0.

- ca :: 1 if its basic constraints say it is a CA, else 0.

- chain :: How many certificates the file has, the first included.

Needs L<Net::SSLeay> loaded.

    my $certificate = System::InvAndConf::TLS::Inventory::Certificates->read_certificate('/etc/uhttpd.crt');
    # { error => undef, common_name => 'OpenWrt', key_type => 'ec', key_bits => 256, chain => 1, ... }
    $certificate = System::InvAndConf::TLS::Inventory::Certificates->read_certificate(
        '/etc/openvpn/client.conf', content => $pem );

=cut

sub read_certificate {
	my ( $class, $path, %opts ) = @_;

	my %certificate = (
		error               => undef,
		subject             => undef,
		common_name         => undef,
		sans                => undef,
		issuer              => undef,
		serial              => undef,
		not_before          => undef,
		not_after           => undef,
		key_type            => undef,
		key_bits            => undef,
		signature_algorithm => undef,
		sha256              => undef,
		self_signed         => undef,
		ca                  => undef,
		chain               => undef,
	);
	my $bio;
	if ( defined( $opts{content} ) ) {
		$bio = Net::SSLeay::BIO_new( Net::SSLeay::BIO_s_mem() );
		Net::SSLeay::BIO_write( $bio, $opts{content} );
	} else {
		if ( !-e $path ) {
			$certificate{error} = 'not found';
			return \%certificate;
		}
		if ( !-f $path ) {
			$certificate{error} = 'not a file';
			return \%certificate;
		}
		$bio = Net::SSLeay::BIO_new_file( $path, 'rb' );
		if ( !$bio ) {
			Net::SSLeay::ERR_clear_error();
			$certificate{error} = 'could not be read';
			return \%certificate;
		}
	} ## end else [ if ( defined( $opts{content} ) ) ]

	# The first PEM certificate, counting the rest.
	my $x509  = Net::SSLeay::PEM_read_bio_X509($bio);
	my $chain = 0;
	if ($x509) {
		$chain = 1;
		while ( my $next_x509 = Net::SSLeay::PEM_read_bio_X509($bio) ) {
			$chain++;
			Net::SSLeay::X509_free($next_x509);
		}
	}
	Net::SSLeay::BIO_free($bio);
	# Not PEM, so maybe DER, for a file.
	if ( !$x509 && !defined( $opts{content} ) ) {
		$bio  = Net::SSLeay::BIO_new_file( $path, 'rb' );
		$x509 = Net::SSLeay::d2i_X509_bio($bio);
		Net::SSLeay::BIO_free($bio);
		if ($x509) {
			$chain = 1;
		}
	}
	Net::SSLeay::ERR_clear_error();
	if ( !$x509 ) {
		$certificate{error} = 'no certificate in it';
		return \%certificate;
	}

	my $subject_name = Net::SSLeay::X509_get_subject_name($x509);
	$certificate{subject}     = Net::SSLeay::X509_NAME_print_ex($subject_name);
	$certificate{issuer}      = Net::SSLeay::X509_NAME_print_ex( Net::SSLeay::X509_get_issuer_name($x509) );
	$certificate{common_name} = Net::SSLeay::X509_NAME_get_text_by_NID( $subject_name, Net::SSLeay::NID_commonName() );
	if ( defined( $certificate{common_name} ) && $certificate{common_name} eq '' ) {
		$certificate{common_name} = undef;
	}

	# Pairs of the type, by GEN_* number, and the value, IPs as their
	# packed bytes.
	my @alt_names = Net::SSLeay::X509_get_subjectAltNames($x509);
	my @sans;
	while (@alt_names) {
		my $type  = shift(@alt_names);
		my $value = shift(@alt_names);
		if ( $type == 2 ) {
			push( @sans, $value );
		} elsif ( $type == 7 && length($value) == 4 ) {
			push( @sans, join( '.', unpack( 'C4', $value ) ) );
		} elsif ( $type == 7 && length($value) == 16 ) {
			push( @sans, inet_ntop( AF_INET6, $value ) );
		} elsif ( $type == 1 ) {
			push( @sans, 'email:' . $value );
		} elsif ( $type == 6 ) {
			push( @sans, 'uri:' . $value );
		}
	} ## end while (@alt_names)
	if ( defined( $sans[0] ) ) {
		$certificate{sans} = join( ',', @sans );
	}

	$certificate{serial}     = Net::SSLeay::P_ASN1_INTEGER_get_hex( Net::SSLeay::X509_get_serialNumber($x509) );
	$certificate{not_before} = Net::SSLeay::P_ASN1_TIME_get_isotime( Net::SSLeay::X509_get_notBefore($x509) );
	$certificate{not_after}  = Net::SSLeay::P_ASN1_TIME_get_isotime( Net::SSLeay::X509_get_notAfter($x509) );

	my $public_key = Net::SSLeay::X509_get_pubkey($x509);
	if ($public_key) {
		my $key_name = Net::SSLeay::OBJ_nid2sn( Net::SSLeay::EVP_PKEY_id($public_key) );
		$certificate{key_type} = $KEY_TYPES{$key_name} // lc($key_name);
		$certificate{key_bits} = Net::SSLeay::EVP_PKEY_bits($public_key);
		Net::SSLeay::EVP_PKEY_free($public_key);
	}
	$certificate{signature_algorithm} = Net::SSLeay::OBJ_obj2txt( Net::SSLeay::P_X509_get_signature_alg($x509) );

	my $fingerprint = lc( Net::SSLeay::X509_get_fingerprint( $x509, 'sha256' ) );
	$fingerprint =~ s/://g;
	$certificate{sha256} = $fingerprint;

	$certificate{self_signed} = 0;
	if ( $certificate{subject} eq $certificate{issuer} ) {
		$certificate{self_signed} = 1;
	}
	$certificate{ca} = 0;
	my $constraints_index = Net::SSLeay::X509_get_ext_by_NID( $x509, Net::SSLeay::NID_basic_constraints(), -1 );
	if ( $constraints_index >= 0 ) {
		my $constraints = Net::SSLeay::X509V3_EXT_print( Net::SSLeay::X509_get_ext( $x509, $constraints_index ) );
		if ( $constraints =~ /CA:TRUE/ ) {
			$certificate{ca} = 1;
		}
	}
	$certificate{chain} = $chain;

	Net::SSLeay::X509_free($x509);

	return \%certificate;
} ## end sub read_certificate

1;
