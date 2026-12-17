package System::InvAndConf::Packages::Inventory::Installed::backends::Linux::SUSE;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use parent 'System::InvAndConf::Packages::Inventory::Installed::backends::Linux';
use File::Slurp                       qw(read_file);
use System::InvAndConf::Util          qw();
use System::InvAndConf::Packages::RPM qw();

=head1 NAME

System::InvAndConf::Packages::Inventory::Installed::backends::Linux::SUSE - SUSE and openSUSE installed packages

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 DESCRIPTION

C<rpm -qa>, with C<--root> under a root. See L<System::InvAndConf::Packages::RPM>.

rpm knows neither where a package came from nor why it was installed,
so C<zypper --xmlout search --installed-only --details>, without
refreshing the repos, adds the repo holding each installed version, and
C</var/lib/zypp/AutoInstalled>, the names zypp installed only as
dependencies, says which were automatic. Under a root only the latter is
read, from it, as zypper is not pointed at one, so repos are undef
there.

=head1 METHODS

=head2 collect

Returns an array ref of packages, or undef if rpm fails.

=cut

sub collect {
	my ( $class, %opts ) = @_;

	my $target = $opts{target} // {};
	my $root   = $target->{root};

	my $packages = System::InvAndConf::Packages::RPM::installed($root);
	return undef if !defined($packages);

	my $repos;
	if ( !defined($root) && defined( System::InvAndConf::Util::find_in_path('zypper') ) ) {
		$repos = parse_zypper_search(
			System::InvAndConf::Util::run_command(
				'zypper', '--non-interactive', '--no-refresh', '--xmlout',
				'search', '--installed-only',  '--details',    '--type',
				'package'
			)
		);
	}
	add_details( $packages, $repos, auto_installed($root) );

	return $packages;
} ## end sub collect

=head2 auto_installed

Reads C<var/lib/zypp/AutoInstalled> under a root, or the host's when
given undef. Returns a hash ref as from L</parse_auto_installed>, empty
if there is no such file, as zypp then has nothing marked, or undef if
it is there but can not be read.

    my $auto_installed = auto_installed('/proc/1234/root');

=cut

sub auto_installed {
	my ($root) = @_;

	my $path = ( $root // '' ) . '/var/lib/zypp/AutoInstalled';
	return {} if !-e $path;

	return parse_auto_installed( scalar( read_file( $path, err_mode => 'quiet' ) ) );
}

=head2 parse_auto_installed

Parses zypp's C<AutoInstalled>, a package name a line. Returns a hash
ref of the names to 1, or undef if given undef.

    parse_auto_installed("libopenssl3\nlibzstd1\n");    # { libopenssl3 => 1, libzstd1 => 1 }

=cut

sub parse_auto_installed {
	my ($text) = @_;

	return undef if !defined($text);

	my %names;
	foreach my $line ( split( /\n/, $text ) ) {
		$line =~ s/\A\s+|\s+\z//g;
		next if $line eq '' || $line =~ /\A#/;
		$names{$line} = 1;
	}

	return \%names;
} ## end sub parse_auto_installed

=head2 parse_zypper_search

Parses C<zypper --xmlout search --installed-only --details>, the
C<solvable> elements of kind C<package>. Returns a hash ref of
C<name\tedition\tarch>, an epoch of 0 dropped, to the C<repository>
attribute, leaving out C<(System Packages)> and C<@System>, which only
say it is installed, and keeping the first repo for a package in more
than one. Returns undef if given undef.

    parse_zypper_search('<solvable status="installed" name="bash" kind="package" edition="5.2.26-15.1"'
        . ' arch="x86_64" repository="repo-oss"/>');
    # { "bash\t5.2.26-15.1\tx86_64" => 'repo-oss' }

=cut

sub parse_zypper_search {
	my ($xml) = @_;

	return undef if !defined($xml);

	my %repos;
	while ( $xml =~ /<solvable\s([^>]*)>/g ) {
		my $attribute_text = $1;
		my %attributes;
		while ( $attribute_text =~ /([\w-]+)="([^"]*)"/g ) {
			my $attribute_name  = $1;
			my $attribute_value = $2;
			$attributes{$attribute_name} = $attribute_value;
		}
		next if defined( $attributes{kind} ) && $attributes{kind} ne 'package';
		next if !defined( $attributes{name} ) || !defined( $attributes{edition} );
		my $repo = $attributes{repository};
		next if !defined($repo) || $repo eq '' || $repo eq '(System Packages)' || $repo eq '@System';
		my $edition = $attributes{edition};
		$edition =~ s/\A0://;
		my $key = join( "\t", $attributes{name}, $edition, $attributes{arch} // '' );
		$repos{$key} //= $repo;
	} ## end while ( $xml =~ /<solvable\s([^>]*)>/g )

	return \%repos;
} ## end sub parse_zypper_search

=head2 add_details

Sets C<repo> and C<automatic> on each of an array ref of packages from
L<System::InvAndConf::Packages::RPM/parse_query>, from a hash ref as from
L</parse_zypper_search>, matched by name, version, and arch, and one as
from L</parse_auto_installed>. Either may be undef, leaving its field
undef. Returns nothing.

    add_details( $packages, { "bash\t5.2.26-15.1\tx86_64" => 'repo-oss' }, { libzstd1 => 1 } );

=cut

sub add_details {
	my ( $packages, $repos, $auto_installed ) = @_;

	foreach my $package ( @{$packages} ) {
		my $version = $package->{version} // '';
		$version =~ s/\A0://;
		$package->{repo} = undef;
		if ( defined($repos) ) {
			$package->{repo} = $repos->{ join( "\t", $package->{name}, $version, $package->{arch} // '' ) };
		}
		$package->{automatic} = undef;
		if ( defined($auto_installed) ) {
			$package->{automatic} = $auto_installed->{ $package->{name} } ? 1 : 0;
		}
	} ## end foreach my $package ( @{$packages} )

	return;
} ## end sub add_details

1;
