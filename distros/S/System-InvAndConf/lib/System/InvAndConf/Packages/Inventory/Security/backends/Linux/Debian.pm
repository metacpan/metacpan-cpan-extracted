package System::InvAndConf::Packages::Inventory::Security::backends::Linux::Debian;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use parent 'System::InvAndConf::Packages::Inventory::Security::backends::Linux';
use System::InvAndConf::Util      qw();
use System::InvAndConf::Target    qw();
use System::InvAndConf::OSRelease qw();

=head1 NAME

System::InvAndConf::Packages::Inventory::Security::backends::Linux::Debian - Debian and derivatives vulnerabilities via debsecan

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 DESCRIPTION

C<debsecan --format detail>, if installed, for the host. Only those
with a fix out for the release, by C<VERSION_CODENAME> in os-release,
are reported unless C<unfixed> is set.

=head1 METHODS

=head2 collect

Returns a hash ref of C<items> and C<source>, C<debsecan>, or undef for
other targets, if debsecan is not installed, the release is not known,
or it fails.

=cut

sub collect {
	my ( $class, %opts ) = @_;

	return undef if !System::InvAndConf::Target::is_host( $opts{target} // {} );
	return undef if !defined( System::InvAndConf::Util::find_in_path('debsecan') );
	my @args = ( '--format', 'detail' );
	if ( !$opts{unfixed} ) {
		my $os_release = System::InvAndConf::OSRelease::read_os_release();
		return undef if !defined($os_release);
		my $codename = $os_release->{VERSION_CODENAME};
		return undef if !defined($codename);
		push( @args, '--suite', $codename, '--only-fixed' );
	}
	my $output = System::InvAndConf::Util::run_command( 'debsecan', @args );
	return undef if !defined($output);

	return { items => parse_debsecan_detail( $output, $class->installed_versions(%opts) ), source => 'debsecan' };
} ## end sub collect

=head2 parse_debsecan_detail

Parses C<debsecan --format detail>. Takes the output and a hash ref of
installed package names to versions. Returns an array ref of
vulnerabilities.

    my $vulns = parse_debsecan_detail( "CVE-2025-11001 (fixed)\n"
            . "  7-Zip ZIP File Parsing Directory Traversal Remote Code Execution Vulne ...\n"
            . "  installed: 7zip 24.09+dfsg-8\n",
        { '7zip' => '24.09+dfsg-8' } );
    # [ { package => '7zip', version => '24.09+dfsg-8', vuln_id => 'CVE-2025-11001', cves => 'CVE-2025-11001',
    #     summary => '7-Zip ZIP File Parsing Directory Traversal Remote Code Execution Vulne ...',
    #     url => 'https://security-tracker.debian.org/tracker/CVE-2025-11001' } ]

=cut

sub parse_debsecan_detail {
	my ( $output, $installed ) = @_;

	my @vulns;
	my $cve;
	my $summary;
	foreach my $line ( split( /\n/, $output // '' ) ) {
		if ( $line =~ /\A(\S+)(?:\s+\(([^)]*)\))?\s*\z/ ) {
			$cve     = $1;
			$summary = undef;
			next;
		}
		next if !defined($cve);
		if ( $line =~ /\A\s+installed:\s+(\S+)\s+(\S+)/ ) {
			my $package         = $1;
			my $package_version = $2;
			my %vuln            = (
				package => $package,
				version => $installed->{$package} // $package_version,
				vuln_id => $cve,
				cves    => undef,
				summary => $summary,
				url     => undef,
			);
			if ( $cve =~ /\ACVE-/ ) {
				$vuln{cves} = $cve;
				$vuln{url}  = 'https://security-tracker.debian.org/tracker/' . $cve;
			}
			push( @vulns, \%vuln );
		} elsif ( !defined($summary) ) {
			# the first indented line without a "key: value" is the summary
			next if $line =~ /:\s/;
			if ( $line =~ /\A\s+(\S.*?)\s*\z/ ) {
				$summary = $1;
			}
		}
	} ## end foreach my $line ( split( /\n/, $output // '' ))

	return \@vulns;
} ## end sub parse_debsecan_detail

1;
