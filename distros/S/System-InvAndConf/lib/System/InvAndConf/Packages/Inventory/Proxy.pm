package System::InvAndConf::Packages::Inventory::Proxy;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use System::InvAndConf::Util   qw();
use System::InvAndConf::Target qw();

=head1 NAME

System::InvAndConf::Packages::Inventory::Proxy - the proxies the package tools use

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# The proxy variables of an environment, lower cased, and their schemes.
our %ENV_SCHEMES = (
	http_proxy  => 'http',
	https_proxy => 'https',
	ftp_proxy   => 'ftp',
	no_proxy    => 'no',
);

=head1 SYNOPSIS

    use System::InvAndConf::Packages::Inventory::Proxy;

    my $proxies = System::InvAndConf::Packages::Inventory::Proxy->collect;
    # [ { tool => 'apt', scheme => 'http', applies_to => undef, proxy => 'http://proxy.example.org:3128/', file => undef } ]

=head1 DESCRIPTION

Reads the proxies each package tool is set to use, for telling hosts
that can not fetch updates apart from those that are only told the
wrong way out. Credentials in a proxy URL are stripped.

Every source is read where it is there, so one host may list several.

- apt :: C<Acquire::http::Proxy> and the like from C<apt-config dump>,
including those for one host, such as C<Acquire::http::Proxy::deb.example.org>.

- dnf, yum :: C<proxy> in C<[main]> of C</etc/dnf/dnf.conf> and
C</etc/yum.conf>, and in each repo of C</etc/yum.repos.d/*.repo>, as
dnf if C</etc/dnf/dnf.conf> is there, else yum.

- zypper :: C<HTTP_PROXY>, C<HTTPS_PROXY>, C<FTP_PROXY>, and
C<NO_PROXY> of C</etc/sysconfig/proxy>, unless C<PROXY_ENABLED> is C<no>.

- pkg :: C<http_proxy> and the like in C<PKG_ENV> of
C</usr/local/etc/pkg.conf>.

- environment :: C<http_proxy> and the like, any case, in C</etc/environment>.

=head1 METHODS

=head2 collect

Returns an array ref of hash refs, sorted by C<tool>, C<applies_to>, and
C<scheme>, empty if none are set, or undef for a target other than the
host, of...

- tool :: C<apt>, C<dnf>, C<yum>, C<zypper>, C<pkg>, or C<environment>.

- scheme :: C<http>, C<https>, C<ftp>, or C<no>, the hosts not to go
through a proxy for. For dnf and yum, that of the proxy URL, so also
C<socks5> and the like, or C<http> if it has none.

- applies_to :: The repo or host it is only used for, or undef.

- proxy :: The proxy, as set, but without any C<user:password@>. Values
such as C<DIRECT> are kept as is. For C<no>, the list as given.

- file :: The file it was read from, undef for apt.

Takes C<target>, see L<System::InvAndConf::Packages::Target>.

    my $proxies = System::InvAndConf::Packages::Inventory::Proxy->collect;

=cut

sub collect {
	my ( $class, %opts ) = @_;

	my $target = System::InvAndConf::Target::normalize( $opts{target}, qw(root jail) );
	return undef if !System::InvAndConf::Target::is_host($target);

	my @proxies;
	# Adds a proxy found, if it has a value, with credentials stripped.
	my $add = sub {
		my ( $tool, $scheme, $applies_to, $proxy, $file ) = @_;
		return if !defined($proxy) || $proxy eq '';
		$proxy = System::InvAndConf::Util::strip_url_credentials($proxy);
		# one without a scheme, such as user:pass@proxy:3128, all to the last
		# @ before a / or space, as with one
		if ( $scheme ne 'no' && $proxy !~ m{://} ) {
			$proxy =~ s{\A[^/\s]*@}{};
		}
		push(
			@proxies,
			{
				tool       => $tool,
				scheme     => $scheme,
				applies_to => $applies_to,
				proxy      => $proxy,
				file       => $file,
			}
		);
	}; ## end $add = sub

	# apt, as apt-config dump gives every file merged, such as
	# Acquire::http::Proxy "http://proxy:3128/"; or
	# Acquire::http::Proxy::deb.example.org "DIRECT";
	if ( defined( System::InvAndConf::Util::find_in_path('apt-config') ) && $System::InvAndConf::Util::ROOT eq '' ) {
		my $dump = System::InvAndConf::Util::run_command( 'apt-config', 'dump' ) // '';
		foreach my $line ( split( /\n/, $dump ) ) {
			next if $line !~ /\AAcquire::(https?|ftp)::Proxy(?:::(\S+))?\s+"(.*)";\s*\z/i;
			$add->( 'apt', lc($1), $2, $3, undef );
		}
	}

	# dnf and yum
	my $rpm_tool = 'yum';
	if ( -e System::InvAndConf::Util::root_path('/etc/dnf/dnf.conf') ) {
		$rpm_tool = 'dnf';
	}
	my @ini_files = ( [ dnf => '/etc/dnf/dnf.conf' ], [ yum => '/etc/yum.conf' ] );
	foreach my $repo_file ( sort( glob( System::InvAndConf::Util::root_path('/etc/yum.repos.d/*.repo') ) ) ) {
		my $root_length = length($System::InvAndConf::Util::ROOT);
		push( @ini_files, [ $rpm_tool => substr( $repo_file, $root_length ) ] );
	}
	foreach my $ini_file (@ini_files) {
		my ( $tool, $file ) = @{$ini_file};
		my $text = System::InvAndConf::Util::read_root($file) // next;
		my $section;
		foreach my $line ( split( /\n/, $text ) ) {
			if ( $line =~ /\A\s*\[\s*([^\]]+?)\s*\]/ ) {
				$section = $1;
				next;
			}
			next if !defined($section) || $line !~ /\A\s*proxy\s*=\s*(.*?)\s*\z/;
			my $proxy = $1;
			next if $proxy eq '_none_';
			my $scheme = 'http';
			if ( $proxy =~ /\A(https?|ftp|socks[0-9a-z]*):\/\//i ) {
				$scheme = lc($1);
			}
			my $applies_to;
			if ( $section ne 'main' ) {
				$applies_to = $section;
			}
			$add->( $tool, $scheme, $applies_to, $proxy, $file );
		} ## end foreach my $line ( split( /\n/, $text ) )
	} ## end foreach my $ini_file (@ini_files)

	# zypper, via /etc/sysconfig/proxy, shell style KEY="value" lines.
	my $sysconfig_text = System::InvAndConf::Util::read_root('/etc/sysconfig/proxy');
	if ( defined($sysconfig_text) ) {
		my %vars = _key_values( $sysconfig_text, qr/=/ );
		if ( lc( $vars{proxy_enabled} // 'yes' ) ne 'no' ) {
			foreach my $var ( sort( keys(%ENV_SCHEMES) ) ) {
				$add->( 'zypper', $ENV_SCHEMES{$var}, undef, $vars{$var}, '/etc/sysconfig/proxy' );
			}
		}
	}

	# pkg, the PKG_ENV block of pkg.conf, such as
	# PKG_ENV { http_proxy: "http://proxy:3128/" }
	my $pkg_text = System::InvAndConf::Util::read_root('/usr/local/etc/pkg.conf');
	if ( defined($pkg_text) && $pkg_text =~ /^\s*PKG_ENV\s*[:=]?\s*\{(.*?)\}/ms ) {
		my %vars = _key_values( $1, qr/[:=]/ );
		foreach my $var ( sort( keys(%ENV_SCHEMES) ) ) {
			$add->( 'pkg', $ENV_SCHEMES{$var}, undef, $vars{$var}, '/usr/local/etc/pkg.conf' );
		}
	}

	# /etc/environment, KEY=value lines.
	my $environment_text = System::InvAndConf::Util::read_root('/etc/environment');
	if ( defined($environment_text) ) {
		my %vars = _key_values( $environment_text, qr/=/ );
		foreach my $var ( sort( keys(%ENV_SCHEMES) ) ) {
			$add->( 'environment', $ENV_SCHEMES{$var}, undef, $vars{$var}, '/etc/environment' );
		}
	}

	@proxies = sort {
			   $a->{tool} cmp $b->{tool}
			|| ( $a->{applies_to} // '' ) cmp( $b->{applies_to} // '' )
			|| $a->{scheme} cmp $b->{scheme}
	} @proxies;

	return \@proxies;
} ## end sub collect

# _key_values
#
# Reads lines of a key, a separator, and a value, optionally quoted, as
# in /etc/environment, /etc/sysconfig/proxy, or a UCL block, one per
# line. Comments, a leading export, and a comma or semicolon after the
# value are ignored. Keys
# are lower cased, so HTTP_PROXY and http_proxy are the same, the last
# one winning.
#
# Args...
#   - text :: The text to read.
#   - separator :: A regexp of the separator, such as qr/=/ or qr/[:=]/.
#
# Returns a hash of lower cased keys to values, quotes removed.
#
# Example...
#   _key_values( qq{export HTTP_PROXY="http://proxy:3128/"\n}, qr/=/ );
#   # ( http_proxy => 'http://proxy:3128/' )
sub _key_values {
	my ( $text, $separator ) = @_;

	my %values;
	foreach my $line ( split( /\n/, $text ) ) {
		next if $line =~ /\A\s*#/;
		# the value quoted, or everything up to a trailing , or ;
		next if $line !~ /\A\s*(?:export\s+)?([A-Za-z_][A-Za-z0-9_]*)\s*$separator\s*(".*"|'.*'|.*?)\s*[,;]?\s*\z/;
		my $key   = lc($1);
		my $value = $2;
		$value =~ s/\A(["'])(.*)\1\z/$2/;
		$values{$key} = $value;
	}

	return %values;
} ## end sub _key_values

1;
