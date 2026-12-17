package System::InvAndConf::Packages::Inventory::Installed::backends::Linux::Debian;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use parent 'System::InvAndConf::Packages::Inventory::Installed::backends::Linux';
use File::Slurp              qw(read_file);
use System::InvAndConf::Util qw();

=head1 NAME

System::InvAndConf::Packages::Inventory::Installed::backends::Linux::Debian - Debian and derivatives installed packages

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# Names given to one apt-cache policy run, so the command line stays a
# sane size on a system with thousands of packages.
our $APT_CACHE_BATCH = 500;

=head1 DESCRIPTION

C<dpkg-query -W>, with C<--admindir> under a root.

Then C</var/lib/apt/extended_states> says which were only installed as
dependencies, and C<apt-cache policy>, given every name at once in
batches of C<$APT_CACHE_BATCH>, says which repo holds the installed
version of each. A version only in the dpkg status file, such as one
installed from a .deb or no longer in its repo, has no repo. Under a root
both are read from it, apt-cache with C<-o Dir=ROOT> and its cache files
turned off, so nothing is written there.

=head1 METHODS

=head2 collect

Returns an array ref of packages, or undef if dpkg-query fails.

=cut

sub collect {
	my ( $class, %opts ) = @_;

	my $target = $opts{target} // {};
	my $root   = $target->{root};

	my @command = ('dpkg-query');
	if ( defined($root) ) {
		push( @command, '--admindir=' . $root . '/var/lib/dpkg' );
	}
	push( @command, '-W', '-f=${db:Status-Abbrev}\t${Package}\t${Version}\t${Architecture}\t${source:Package}\n' );

	my $packages = parse_dpkg_query( System::InvAndConf::Util::run_command(@command) );
	return undef if !defined($packages);

	add_details( $packages, auto_installed($root), apt_cache_policy( $root, $packages ) );

	return $packages;
} ## end sub collect

=head2 parse_dpkg_query

Parses C<dpkg-query -W> with the status, package, version, architecture,
and source package, tab separated, keeping only those installed. C<repo>
and C<automatic> are undef until L</add_details> fills them in.
Installed covers every state with its files there, installed, half
installed, unpacked, half configured, and awaiting or pending triggers,
the second letter C<i>, C<H>, C<U>, C<F>, C<W>, or C<t>, whatever is
wanted of it, so held, C<hi>, and marked for removal, C<ri>, are kept.
Not installed, C<n>, and only its config files left, C<c>, are not. Returns an array ref of packages, or undef if given undef.

    parse_dpkg_query("ii \topenssl\t3.5.1-1\tamd64\topenssl\n");
    # [ { name => 'openssl', version => '3.5.1-1', arch => 'amd64', origin => 'openssl', manager => 'dpkg',
    #     repo => undef, automatic => undef } ]

=cut

sub parse_dpkg_query {
	my ($output) = @_;

	return undef if !defined($output);

	my @packages;
	foreach my $line ( split( /\n/, $output ) ) {
		my ( $status, $name, $version, $arch, $source ) = split( /\t/, $line );
		next if !defined($version);
		# the first letter is what is wanted, install, hold, remove, purge, or
		# unknown, the second what it is, installed, half installed, unpacked,
		# half configured, or awaiting or pending triggers
		next if $status !~ /\A[uihrp][iHUFWt]/;
		push(
			@packages,
			{
				name      => $name,
				version   => $version,
				arch      => $arch,
				origin    => $source,
				manager   => 'dpkg',
				repo      => undef,
				automatic => undef,
			}
		);
	} ## end foreach my $line ( split( /\n/, $output ) )

	return \@packages;
} ## end sub parse_dpkg_query

=head2 auto_installed

Reads C<var/lib/apt/extended_states> under a root, or the host's when
given undef. Returns a hash ref as from L</parse_extended_states>, empty
if there is no such file, as apt then has nothing marked, or undef if it
is there but can not be read.

    my $auto_installed = auto_installed('/proc/1234/root');

=cut

sub auto_installed {
	my ($root) = @_;

	my $path = ( $root // '' ) . '/var/lib/apt/extended_states';
	return {} if !-e $path;

	return parse_extended_states( scalar( read_file( $path, err_mode => 'quiet' ) ) );
}

=head2 parse_extended_states

Parses apt's C<extended_states>, stanzas of C<Package>, C<Architecture>,
and C<Auto-Installed>. Returns a hash ref of C<name:arch>, or C<name>
for a stanza without an architecture, to 1 for those with
C<Auto-Installed: 1>, or undef if given undef.

    parse_extended_states("Package: libssl3t64\nArchitecture: amd64\nAuto-Installed: 1\n");
    # { 'libssl3t64:amd64' => 1 }

=cut

sub parse_extended_states {
	my ($text) = @_;

	return undef if !defined($text);

	my %auto_installed;
	foreach my $stanza ( split( /\n\s*\n/, $text ) ) {
		next if $stanza !~ /^Auto-Installed:\s*1\s*$/m;
		next if $stanza !~ /^Package:\s*(\S+)/m;
		my $key = $1;
		if ( $stanza =~ /^Architecture:\s*(\S+)/m ) {
			$key = $key . ':' . $1;
		}
		$auto_installed{$key} = 1;
	}

	return \%auto_installed;
} ## end sub parse_extended_states

=head2 apt_cache_policy

Runs C<apt-cache policy> for an array ref of packages, as C<name:arch>,
or just the name for those of arch C<all>, in batches of
C<$APT_CACHE_BATCH> names, under a root if given one. Returns a hash ref
as from L</parse_apt_cache_policy> of all the batches, or undef if no
batch could be run.

    my $repos = apt_cache_policy( undef, $packages );    # { openssl => 'deb.debian.org/debian trixie/main', ... }

=cut

sub apt_cache_policy {
	my ( $root, $packages ) = @_;

	my @command = ('apt-cache');
	if ( defined($root) ) {
		# the root's lists, sources, and status file, without writing its
		# cache files there
		push( @command, '-o', 'Dir=' . $root, '-o', 'Dir::Cache::pkgcache=', '-o', 'Dir::Cache::srcpkgcache=' );
	}
	push( @command, 'policy' );

	my %seen;
	my @names;
	foreach my $package ( @{$packages} ) {
		my $name = $package->{name};
		if ( defined( $package->{arch} ) && $package->{arch} ne 'all' ) {
			$name = $name . ':' . $package->{arch};
		}
		next if $seen{$name};
		$seen{$name} = 1;
		push( @names, $name );
	}

	my %repos;
	my $batches_run = 0;
	while (@names) {
		my @batch  = splice( @names, 0, $APT_CACHE_BATCH );
		my $policy = parse_apt_cache_policy( System::InvAndConf::Util::run_command( @command, @batch ) );
		next if !defined($policy);
		$batches_run++;
		foreach my $name ( keys( %{$policy} ) ) {
			$repos{$name} = $policy->{$name};
		}
	}
	return undef if !$batches_run;

	return \%repos;
} ## end sub apt_cache_policy

=head2 parse_apt_cache_policy

Parses C<apt-cache policy> with package names, a block per package with
the installed version marked C<***> in its version table and the
sources of that version under it. Returns a hash ref of the names as
apt prints them, C<name> or C<name:arch>, to the first source of the
installed version as C<SITE SUITE/COMPONENT>, without the URL's scheme,
or undef when that is the dpkg status file. Packages apt has no
installed version for are left out. Returns undef if given undef.

    parse_apt_cache_policy(
        "perl-base:\n  Installed: 5.40.1-6\n  Candidate: 5.40.1-6\n  Version table:\n"
            . " *** 5.40.1-6 500\n        500 http://deb.debian.org/debian trixie/main amd64 Packages\n"
            . "        100 /var/lib/dpkg/status\n" );
    # { 'perl-base' => 'deb.debian.org/debian trixie/main' }

=cut

sub parse_apt_cache_policy {
	my ($output) = @_;

	return undef if !defined($output);

	my %repos;
	my $name;
	my $installed_version_next;
	foreach my $line ( split( /\n/, $output ) ) {
		if ( $line =~ /\A(\S+):\z/ ) {
			$name                   = $1;
			$installed_version_next = 0;
			next;
		}
		next if !defined($name);
		if ( $line =~ /\A \*\*\* \S+ / ) {
			$installed_version_next = 1;
			next;
		}
		next if !$installed_version_next;
		next if $line !~ /\A\s+\d+\s+(.+)\z/;
		my $source = $1;
		$installed_version_next = 0;
		# SITE SUITE/COMPONENT ARCH Packages is a repo, anything else is the
		# status file
		if ( $source =~ /\A(.+?)\s+(\S+)\s+\S+\s+Packages\z/ ) {
			my $site  = $1;
			my $suite = $2;
			$site =~ s{\A(?:[a-z][a-z0-9+.-]*://|file:)}{}i;
			$site =~ s{\A[^/]*@}{};
			$repos{$name} = $site . ' ' . $suite;
		} else {
			$repos{$name} = undef;
		}
	} ## end foreach my $line ( split( /\n/, $output ) )

	return \%repos;
} ## end sub parse_apt_cache_policy

=head2 add_details

Sets C<automatic> and C<repo> on each of an array ref of packages, from a
hash ref as from L</parse_extended_states> and one as from
L</parse_apt_cache_policy>, looking each package up as C<name:arch>,
then C<name>. One of arch C<all> is also automatic if C<name:ARCH> of
any arch is, as apt marks those under the native arch. Either hash ref may be undef, leaving its field undef.
Returns nothing.

    add_details( $packages, { 'libssl3t64:amd64' => 1 }, { libssl3t64 => 'deb.debian.org/debian trixie/main' } );

=cut

sub add_details {
	my ( $packages, $auto_installed, $repos ) = @_;

	# names marked under any arch, for those of arch all, which apt marks
	# under the native arch
	my %auto_any_arch;
	foreach my $auto_key ( keys( %{ $auto_installed // {} } ) ) {
		$auto_any_arch{$1} = 1 if $auto_key =~ /\A([^:]+):/;
	}
	foreach my $package ( @{$packages} ) {
		my $name      = $package->{name};
		my $name_arch = $name;
		if ( defined( $package->{arch} ) ) {
			$name_arch = $name . ':' . $package->{arch};
		}
		$package->{automatic} = undef;
		$package->{repo}      = undef;
		if ( defined($auto_installed) ) {
			$package->{automatic} = 0;
			if ( $auto_installed->{$name_arch} || $auto_installed->{$name} ) {
				$package->{automatic} = 1;
			} elsif ( ( $package->{arch} // '' ) eq 'all' && $auto_any_arch{$name} ) {
				$package->{automatic} = 1;
			}
		}
		if ( defined($repos) ) {
			if ( exists( $repos->{$name_arch} ) ) {
				$package->{repo} = $repos->{$name_arch};
			} else {
				$package->{repo} = $repos->{$name};
			}
		}
	} ## end foreach my $package ( @{$packages} )

	return;
} ## end sub add_details

1;
