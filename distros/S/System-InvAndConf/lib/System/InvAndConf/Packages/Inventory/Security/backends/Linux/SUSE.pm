package System::InvAndConf::Packages::Inventory::Security::backends::Linux::SUSE;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use parent 'System::InvAndConf::Packages::Inventory::Security::backends::Linux';
use System::InvAndConf::Util   qw();
use System::InvAndConf::Target qw();

=head1 NAME

System::InvAndConf::Packages::Inventory::Security::backends::Linux::SUSE - SUSE and openSUSE vulnerabilities via zypper

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# Where zypper keeps the repo metadata, for how fresh it is.
our $ZYPP_RAW = '/var/cache/zypp/raw';

=head1 DESCRIPTION

C<zypper --xmlout list-patches --category security>, the security
patches still needed, for the host, without refreshing the repos, which
the system's own timer does.

=head1 METHODS

=head2 collect

Returns a hash ref of C<items>, C<source>, C<zypper>, and C<db_time>,
when the repo metadata was last refreshed, or undef for other targets,
if zypper is not installed, or if it fails.

=cut

sub collect {
	my ( $class, %opts ) = @_;

	return undef if !System::InvAndConf::Target::is_host( $opts{target} // {} );
	return undef if !defined( System::InvAndConf::Util::find_in_path('zypper') );
	my ( $output, $exit )
		= System::InvAndConf::Util::run_command_status( 'zypper', '--non-interactive', '--no-refresh', '--xmlout',
			'list-patches', '--category', 'security' );
	return undef if !defined($output);
	# 100 and 101 mean patches or security patches are needed
	if ( $exit != 0 && $exit != 100 && $exit != 101 ) {
		return undef;
	}

	return { items => parse_zypper_patches($output), source => 'zypper', db_time => $class->newest_mtime($ZYPP_RAW) };
} ## end sub collect

=head2 parse_zypper_patches

Parses C<zypper --xmlout list-patches --category security>, keeping the
patches still needed. Returns an array ref of vulnerabilities, the
package being what the patch updates when its summary says.

    my $vulns = parse_zypper_patches($xml);
    # for a needed patch with the summary "Security update for openssl-3" and one CVE
    # [ { package => 'openssl-3', vuln_id => 'openSUSE-SLE-15.6-2024-1234', cves => 'CVE-2024-2511',
    #     summary => 'Security update for openssl-3, important' } ]

=cut

sub parse_zypper_patches {
	my ($xml) = @_;

	my @vulns;
	return \@vulns if !defined($xml);
	while ( $xml =~ /<update\s([^>]*)>(.*?)<\/update>/gs ) {
		my $attribute_text = $1;
		my $body           = $2;
		my %attributes;
		while ( $attribute_text =~ /(\w+)="([^"]*)"/g ) {
			my $attribute_name  = $1;
			my $attribute_value = $2;
			$attributes{$attribute_name} = $attribute_value;
		}
		next if !defined( $attributes{kind} );
		next if $attributes{kind} ne 'patch';
		if ( defined( $attributes{status} ) ) {
			next if $attributes{status} !~ /\A(?:needed|applicable)\z/;
		}

		my $summary;
		if ( $body =~ /<summary>(.*?)<\/summary>/s ) {
			$summary = $1;
		}
		$summary = _xml_text($summary);

		# the issue's attribute order varies, so look for type before id, then id before type
		my @found_cves;
		while ( $body =~ /<issue\b[^>]*\btype="cve"[^>]*\bid="([^"]+)"/g ) {
			push( @found_cves, $1 );
		}
		while ( $body =~ /<issue\b[^>]*\bid="([^"]+)"[^>]*\btype="cve"/g ) {
			push( @found_cves, $1 );
		}
		my %seen;
		my @cves;
		foreach my $cve (@found_cves) {
			next if $seen{$cve};
			$seen{$cve} = 1;
			push( @cves, $cve );
		}
		my $cves_joined;
		if ( defined( $cves[0] ) ) {
			$cves_joined = join( ',', @cves );
		}

		my $package = $attributes{name};
		if ( defined($summary) && $summary =~ /\ASecurity update for (\S+)/i ) {
			$package = $1;
		}

		my @summary_parts;
		if ( defined($summary) && $summary ne '' ) {
			push( @summary_parts, $summary );
		}
		if ( defined( $attributes{severity} ) && $attributes{severity} ne '' ) {
			push( @summary_parts, $attributes{severity} );
		}

		push(
			@vulns,
			{
				package => $package,
				vuln_id => $attributes{name},
				cves    => $cves_joined,
				summary => join( ', ', @summary_parts ),
			}
		);
	} ## end while ( $xml =~ /<update\s([^>]*)>(.*?)<\/update>/gs)

	return \@vulns;
} ## end sub parse_zypper_patches

# _xml_text
#
# Undoes the XML escapes in text from zypper.
#
# Args...
#   - text :: The text, or undef.
#
# Returns the text, trimmed, or undef.
#
# Example...
#   _xml_text('Security update for openssl &amp; friends');    # 'Security update for openssl & friends'
sub _xml_text {
	my ($text) = @_;

	return undef if !defined($text);
	my %entities = ( amp => '&', lt => '<', gt => '>', quot => '"', apos => "'" );
	$text =~ s/&(amp|lt|gt|quot|apos);/$entities{$1}/g;
	$text =~ s/\A\s+|\s+\z//g;

	return $text;
} ## end sub _xml_text

1;
