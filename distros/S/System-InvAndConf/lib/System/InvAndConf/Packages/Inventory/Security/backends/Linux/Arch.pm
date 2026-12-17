package System::InvAndConf::Packages::Inventory::Security::backends::Linux::Arch;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use parent 'System::InvAndConf::Packages::Inventory::Security::backends::Linux';
use System::InvAndConf::Util   qw();
use System::InvAndConf::Target qw();

=head1 NAME

System::InvAndConf::Packages::Inventory::Security::backends::Linux::Arch - Arch and derivatives vulnerabilities via arch-audit

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 DESCRIPTION

C<arch-audit>, if installed, for the host. Only those an update fixes
are reported unless C<unfixed> is set.

=head1 METHODS

=head2 collect

Returns a hash ref of C<items> and C<source>, C<arch-audit>, or undef
for other targets, if arch-audit is not installed, or if it fails.

=cut

sub collect {
	my ( $class, %opts ) = @_;

	return undef if !System::InvAndConf::Target::is_host( $opts{target} // {} );
	return undef if !defined( System::InvAndConf::Util::find_in_path('arch-audit') );
	my @audit_args;
	if ( !$opts{unfixed} ) {
		@audit_args = ('--upgradable');
	}
	my $output = System::InvAndConf::Util::run_command( 'arch-audit', @audit_args );
	return undef if !defined($output);

	return { items => parse_arch_audit( $output, $class->installed_versions(%opts) ), source => 'arch-audit' };
} ## end sub collect

=head2 parse_arch_audit

Parses the output of C<arch-audit>, lines such as
C<Package curl is affected by CVE-2023-38545, CVE-2023-38546. High risk!>.
Takes the output and a hash ref of installed package names to versions.
Returns an array ref of vulnerabilities, one per ID.

    my $vulns = parse_arch_audit( "Package curl is affected by CVE-2023-38545, CVE-2023-38546. High risk!\n",
        { curl => '8.3.0-1' } );
    # [ { package => 'curl', version => '8.3.0-1', vuln_id => 'CVE-2023-38545', cves => 'CVE-2023-38545',
    #     summary => 'High risk!', url => 'https://security.archlinux.org/CVE-2023-38545' },
    #   { package => 'curl', version => '8.3.0-1', vuln_id => 'CVE-2023-38546', ... } ]

=cut

sub parse_arch_audit {
	my ( $output, $installed ) = @_;

	my @vulns;
	foreach my $line ( split( /\n/, $output // '' ) ) {
		next if $line !~ /\APackage\s+(\S+)\s+is affected by\s+(.+?)\.\s*(.*?)\s*\z/;
		my $package = $1;
		my $ids     = $2;
		my $summary = $3;
		foreach my $id ( split( /\s*,\s*/, $ids ) ) {
			my %vuln = (
				package => $package,
				version => $installed->{$package},
				vuln_id => $id,
				cves    => undef,
				summary => $summary,
				url     => undef,
			);
			if ( $id =~ /\ACVE-/ ) {
				$vuln{cves} = $id;
			}
			if ( $summary eq '' ) {
				$vuln{summary} = undef;
			}
			if ( $id =~ /\A(?:CVE|AVG)-/ ) {
				$vuln{url} = 'https://security.archlinux.org/' . $id;
			}
			push( @vulns, \%vuln );
		} ## end foreach my $id ( split( /\s*,\s*/, $ids ) )
	} ## end foreach my $line ( split( /\n/, $output // '' ))

	return \@vulns;
} ## end sub parse_arch_audit

1;
