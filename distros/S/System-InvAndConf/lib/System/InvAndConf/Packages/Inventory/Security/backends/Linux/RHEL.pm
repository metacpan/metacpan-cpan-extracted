package System::InvAndConf::Packages::Inventory::Security::backends::Linux::RHEL;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use parent 'System::InvAndConf::Packages::Inventory::Security::backends::Linux';
use System::InvAndConf::Util   qw();
use System::InvAndConf::Target qw();

=head1 NAME

System::InvAndConf::Packages::Inventory::Security::backends::Linux::RHEL - RHEL and derivatives vulnerabilities via dnf

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 DESCRIPTION

C<dnf updateinfo list --security>, the security advisories with updates
not yet applied, for the host. Advisories are not CVEs, so they can not
be merged with scanner findings.

=head1 METHODS

=head2 collect

Returns a hash ref of C<items> and C<source>, C<dnf>, or undef for
other targets, if dnf is not installed, or if it fails. Takes
C<installed>, the packages, for the installed versions.

=cut

sub collect {
	my ( $class, %opts ) = @_;

	return undef if !System::InvAndConf::Target::is_host( $opts{target} // {} );
	return undef if !defined( System::InvAndConf::Util::find_in_path('dnf') );
	my $output = System::InvAndConf::Util::run_command( 'dnf', '-q', 'updateinfo', 'list', '--security' );
	return undef if !defined($output);

	return { items => parse_dnf_updateinfo( $output, $opts{installed} ), source => 'dnf' };
} ## end sub collect

=head2 parse_dnf_updateinfo

Parses C<dnf updateinfo list --security>, lines of advisory, severity,
and the package with the fix, or as dnf5 gives it, advisory, type,
severity, package, and when issued. Takes the output and optionally the
installed packages, an array ref of hash refs of C<name> and C<version>.
Returns an array ref of vulnerabilities, C<version> the installed one,
comma separated if more than one is, as for kernels, or undef if not
known, and C<fixed_version> the one with the fix.

    parse_dnf_updateinfo( "RHSA-2024:1234 Important/Sec. openssl-1:3.0.7-27.el9.x86_64\n",
        [ { name => 'openssl', version => '1:3.0.7-25.el9' } ] );
    # [ { package => 'openssl', version => '1:3.0.7-25.el9', fixed_version => '1:3.0.7-27.el9',
    #     vuln_id => 'RHSA-2024:1234', severity => 'Important', summary => 'Important/Sec., fixed in 1:3.0.7-27.el9' } ]

=cut

sub parse_dnf_updateinfo {
	my ( $output, $installed ) = @_;

	my %installed_versions;
	foreach my $package ( @{ $installed // [] } ) {
		push( @{ $installed_versions{ $package->{name} } }, $package->{version} ) if defined( $package->{version} );
	}

	my @vulns;
	foreach my $line ( split( /\n/, $output // '' ) ) {
		my ( $advisory, @rest ) = split( ' ', $line );
		next if !defined($advisory);
		# The package is the first field that is a
		# name-[epoch:]version-release.arch, what is between it and the
		# advisory the severity, and on dnf5 the type before it.
		my ( @between, $package, $fixed_version );
		foreach my $field (@rest) {
			if ( $field =~ /\A(.+)-((?:[0-9]+:)?[^-]+-[^-]+)\.[^.]+\z/ ) {
				( $package, $fixed_version ) = ( $1, $2 );
				last;
			}
			push( @between, $field );
		}
		next if !defined($package);
		my $said = join( ' ', grep { lc($_) ne 'security' } @between );
		( my $severity = $said ) =~ s{/Sec\.\z}{};
		my $versions = $installed_versions{$package};
		push(
			@vulns,
			{
				package       => $package,
				version       => ( defined($versions) ? join( ',', @{$versions} ) : undef ),
				fixed_version => $fixed_version,
				vuln_id       => $advisory,
				severity      => ( $severity ne '' ? $severity    : undef ),
				summary       => ( $said ne ''     ? $said . ', ' : '' ) . 'fixed in ' . $fixed_version
			}
		);
	} ## end foreach my $line ( split( /\n/, $output // '' ))

	return \@vulns;
} ## end sub parse_dnf_updateinfo

1;
