package System::InvAndConf::Packages::Inventory::Security::backends::FreeBSD;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use JSON;
use System::InvAndConf::Util                           qw();
use System::InvAndConf::Target                         qw();
use System::InvAndConf::Packages::Inventory::Installed qw();

=head1 NAME

System::InvAndConf::Packages::Inventory::Security::backends::FreeBSD - FreeBSD vulnerabilities via pkg audit

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# The vulnerability database pkg audit uses, for the host and its jails.
our $VULN_XML = '/var/db/pkg/vuln.xml';

=head1 DESCRIPTION

C<pkg audit> against the host's vulnerability database,
C</var/db/pkg/vuln.xml>, which the daily security run keeps up to date.

For a C<root> or C<jail>, its packages, as from
L<System::InvAndConf::Packages::Inventory::Installed>, are checked by the host's C<pkg audit>
as C<name-version>, the same way the ports framework checks a package,
so every jail is checked against the same database and needs no pkg of
its own.

=head1 METHODS

=head2 collect

Returns a hash ref of C<items>, C<source>, C<pkg audit>, and
C<db_time>, the database's mtime, or undef without the database, if the
target's packages can not be listed, or if pkg audit fails.

=cut

sub collect {
	my ( $class, %opts ) = @_;

	return undef if !-f $VULN_XML;
	my @vuln_xml_stat = stat($VULN_XML);
	# stat field 9 is the mtime
	my $db_time = $vuln_xml_stat[9];

	my @names;
	my $target = $opts{target} // {};
	if ( !System::InvAndConf::Target::is_host($target) ) {
		my $installed = $opts{installed}
			// System::InvAndConf::Packages::Inventory::Installed->collect( target => $target );
		return undef if !defined($installed);
		if ( !defined( $installed->[0] ) ) {
			return { items => [], source => 'pkg audit', db_time => $db_time };
		}
		@names = map { $_->{name} . '-' . $_->{version} } @{$installed};
	}

	my ( $output, $exit )
		= System::InvAndConf::Util::run_command_status( 'pkg', 'audit', '-q', '--raw=json-compact', @names );
	my $items;
	if ( defined($output) && ( $exit == 0 || $exit == 1 ) ) {
		$items = parse_pkg_audit_json($output);
	}
	if ( !defined($items) ) {
		( $output, $exit ) = System::InvAndConf::Util::run_command_status( 'pkg', 'audit', @names );
		return undef if !defined($output);
		# 1 means vulnerable packages were found
		if ( $exit != 0 && $exit != 1 ) {
			return undef;
		}
		$items = parse_pkg_audit_text($output);
	}

	return { items => $items, source => 'pkg audit', db_time => $db_time };
} ## end sub collect

=head2 parse_pkg_audit_json

Parses C<pkg audit --raw=json-compact>. Returns an array ref of
vulnerabilities, or undef if it is not that JSON.

    my $vulns = parse_pkg_audit_json($output);
    # [ { package => 'curl', version => '8.4.0', vuln_id => '1f4d1a0b-...', cves => 'CVE-2023-46218,CVE-2023-46219', ... } ]

=cut

sub parse_pkg_audit_json {
	my ($output) = @_;

	my $data = eval { JSON->new->decode( $output // '' ) };
	return undef if ref($data) ne 'HASH';

	my @vulns;
	my $packages = {};
	if ( ref( $data->{packages} ) eq 'HASH' ) {
		$packages = $data->{packages};
	}
	foreach my $name ( sort( keys( %{$packages} ) ) ) {
		my $package = $packages->{$name};
		next if ref($package) ne 'HASH';
		my $issues = [];
		if ( ref( $package->{issues} ) eq 'ARRAY' ) {
			$issues = $package->{issues};
		}
		foreach my $issue ( @{$issues} ) {
			next if ref($issue) ne 'HASH';
			my $url      = $issue->{url};
			my $vuxml_id = _vuxml_id_from_url($url) // $issue->{description};
			my $cves     = [];
			if ( ref( $issue->{cve} ) eq 'ARRAY' ) {
				$cves = $issue->{cve};
			}
			my $cves_joined;
			my $cve_text = join( ',', @{$cves} );
			if ( $cve_text ne '' ) {
				$cves_joined = $cve_text;
			}
			push(
				@vulns,
				{
					package => $name,
					version => $package->{version},
					vuln_id => $vuxml_id,
					cves    => $cves_joined,
					summary => $issue->{description},
					url     => $url,
				}
			);
		} ## end foreach my $issue ( @{$issues} )
	} ## end foreach my $name ( sort( keys( %{$packages} ) ))

	return \@vulns;
} ## end sub parse_pkg_audit_json

=head2 parse_pkg_audit_text

Parses the plain output of C<pkg audit>, for pkg versions without
C<--raw>. Returns an array ref of vulnerabilities.

    my $vulns = parse_pkg_audit_text( "curl-8.4.0 is vulnerable:\n"
            . "  curl -- multiple vulnerabilities\n"
            . "  CVE: CVE-2023-46219\n"
            . "  CVE: CVE-2023-46218\n"
            . "  WWW: https://vuxml.FreeBSD.org/freebsd/1f4d1a0b-9e01-11ee-a6fb-6cc21735f730.html\n" );
    # [ { package => 'curl', version => '8.4.0', vuln_id => '1f4d1a0b-9e01-11ee-a6fb-6cc21735f730',
    #     cves => 'CVE-2023-46219,CVE-2023-46218', summary => 'curl -- multiple vulnerabilities',
    #     url => 'https://vuxml.FreeBSD.org/freebsd/1f4d1a0b-9e01-11ee-a6fb-6cc21735f730.html' } ]

=cut

sub parse_pkg_audit_text {
	my ($output) = @_;

	my @vulns;
	my $name;
	my $version;
	my $current;
	foreach my $line ( split( /\n/, $output // '' ) ) {
		# a package header starts a new package
		if ( $line =~ /\A(\S+)-([^-\s]+) is vulnerable:/ ) {
			$name    = $1;
			$version = $2;
			$current = undef;
			next;
		}
		next if !defined($name);
		# indented lines are a vuln's summary, then its CVE and WWW lines
		next if $line !~ /\A\s+(\S.*?)\s*\z/;
		my $text = $1;
		if ( $text =~ /\ACVE:\s+(\S+)/ ) {
			my $cve = $1;
			if ( defined($current) ) {
				push( @{ $current->{cve_list} }, $cve );
			}
		} elsif ( $text =~ /\AWWW:\s+(\S+)/ ) {
			my $url = $1;
			if ( defined($current) ) {
				$current->{url} = $url;
			}
		} else {
			$current = { package => $name, version => $version, summary => $text };
			push( @vulns, $current );
		}
	} ## end foreach my $line ( split( /\n/, $output // '' ))

	foreach my $vuln (@vulns) {
		my $cve_list = delete( $vuln->{cve_list} ) // [];
		$vuln->{cves} = undef;
		if ( defined( $cve_list->[0] ) ) {
			$vuln->{cves} = join( ',', @{$cve_list} );
		}
		$vuln->{vuln_id} = _vuxml_id_from_url( $vuln->{url} ) // $vuln->{summary};
	}

	return \@vulns;
} ## end sub parse_pkg_audit_text

# _vuxml_id_from_url
#
# Pulls the VuXML ID, a UUID, out of a vuxml.org URL.
#
# Args...
#   - url :: The URL, as given by pkg audit. May be undef.
#
# Returns...
#   The UUID string, or undef if the URL is undef or holds none.
#
# Example...
#   my $vuxml_id = _vuxml_id_from_url('https://vuxml.freebsd.org/freebsd/0b3e5f2a-1c2d-11ef-9a6b-a8a1599412c6.html');
#   # '0b3e5f2a-1c2d-11ef-9a6b-a8a1599412c6'
sub _vuxml_id_from_url {
	my ($url) = @_;

	return undef if !defined($url);
	if ( $url =~ /([0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12})/i ) {
		my $vuxml_id = $1;
		return $vuxml_id;
	}

	return undef;
} ## end sub _vuxml_id_from_url

1;
