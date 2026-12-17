package System::InvAndConf::Packages::Inventory::Security::backends::Linux::Gentoo;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use parent 'System::InvAndConf::Packages::Inventory::Security::backends::Linux';
use System::InvAndConf::Util   qw();
use System::InvAndConf::Target qw();

=head1 NAME

System::InvAndConf::Packages::Inventory::Security::backends::Linux::Gentoo - Gentoo vulnerabilities via glsa-check

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# Where the GLSAs of the synced repo may be, for how fresh they are.
our @GLSA_DIRS = qw(/var/db/repos/gentoo/metadata/glsa /usr/portage/metadata/glsa);

=head1 DESCRIPTION

C<glsa-check -l affected>, from gentoolkit, if installed, for the host,
against the GLSAs in the synced repo. GLSAs are not CVEs, so they can
not be merged with scanner findings.

=head1 METHODS

=head2 collect

Returns a hash ref of C<items>, C<source>, C<glsa-check>, and
C<db_time>, when the GLSAs were last synced, or undef for other
targets, if glsa-check is not installed, or if it fails.

=cut

sub collect {
	my ( $class, %opts ) = @_;

	return undef if !System::InvAndConf::Target::is_host( $opts{target} // {} );
	return undef if !defined( System::InvAndConf::Util::find_in_path('glsa-check') );
	my ( $output, $exit ) = System::InvAndConf::Util::run_command_status( 'glsa-check', '-n', '-l', 'affected' );
	return undef if !defined($output);
	# 6 means affected GLSAs were found
	if ( $exit != 0 && $exit != 6 ) {
		return undef;
	}
	my $glsa_dir;
	foreach my $possible_dir (@GLSA_DIRS) {
		if ( -d $possible_dir ) {
			$glsa_dir = $possible_dir;
			last;
		}
	}

	return {
		items   => parse_glsa_check( $output, $class->installed_versions(%opts) ),
		source  => 'glsa-check',
		db_time => $class->newest_mtime($glsa_dir),
	};
} ## end sub collect

=head2 parse_glsa_check

Parses C<glsa-check -l affected>, lines such as
C<202401-01 [N] OpenSSL: Multiple Vulnerabilities ( dev-libs/openssl )>.
Takes the output and a hash ref of installed C<category/name> to
versions. Returns an array ref of vulnerabilities, one per package each
advisory names.

    my $vulns = parse_glsa_check( "202401-01 [N] OpenSSL: Multiple Vulnerabilities ( dev-libs/openssl )\n",
        { 'dev-libs/openssl' => '3.0.13' } );
    # [ { package => 'dev-libs/openssl', version => '3.0.13', vuln_id => 'GLSA-202401-01',
    #     summary => 'OpenSSL: Multiple Vulnerabilities', url => 'https://security.gentoo.org/glsa/202401-01' } ]

=cut

sub parse_glsa_check {
	my ( $output, $installed ) = @_;

	my @vulns;
	foreach my $line ( split( /\n/, $output // '' ) ) {
		next if $line !~ /\A([0-9]{6}-[0-9]+)\s+\[[^\]]*\]\s+(.*?)\s+\(\s*(.*?)\s*\)\s*\z/;
		my $id       = $1;
		my $title    = $2;
		my $packages = $3;
		foreach my $package ( split( /\s+/, $packages ) ) {
			push(
				@vulns,
				{
					package => $package,
					version => $installed->{$package},
					vuln_id => 'GLSA-' . $id,
					summary => $title,
					url     => 'https://security.gentoo.org/glsa/' . $id,
				}
			);
		} ## end foreach my $package ( split( /\s+/, $packages ))
	} ## end foreach my $line ( split( /\n/, $output // '' ))

	return \@vulns;
} ## end sub parse_glsa_check

1;
