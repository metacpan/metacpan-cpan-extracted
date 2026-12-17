package System::InvAndConf::Packages::Inventory::Installed::backends::Linux::Arch;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use parent 'System::InvAndConf::Packages::Inventory::Installed::backends::Linux';
use System::InvAndConf::Util qw();

=head1 NAME

System::InvAndConf::Packages::Inventory::Installed::backends::Linux::Arch - Arch and derivatives installed packages

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 DESCRIPTION

C<pacman -Q>, with C<--dbpath> under a root.

Then, with the same C<--dbpath>, C<pacman -Qdq>, the packages installed
as dependencies, and C<pacman -Sl>, what the sync repos hold, to say
which repo has each installed name and version. One no sync repo has at
that version, such as one from the AUR or built locally, has no repo.

=head1 METHODS

=head2 collect

Returns an array ref of packages, or undef if pacman fails.

=cut

sub collect {
	my ( $class, %opts ) = @_;

	my $target = $opts{target} // {};
	my $root   = $target->{root};

	my @command = ('pacman');
	if ( defined($root) ) {
		push( @command, '--dbpath', $root . '/var/lib/pacman' );
	}

	my $packages = parse_pacman_query( System::InvAndConf::Util::run_command( @command, '-Q' ) );
	return undef if !defined($packages);

	# -Qdq exits 1 with nothing printed when no package was installed as a
	# dependency, and -Sl lists what it can when a sync database is
	# missing, so what they print is taken whatever the exit code.
	my ($dependency_output) = System::InvAndConf::Util::run_command_status( @command, '-Qdq' );
	my ($sync_output)       = System::InvAndConf::Util::run_command_status( @command, '-Sl' );
	add_details( $packages, parse_name_list($dependency_output), parse_sync_list($sync_output) );

	return $packages;
} ## end sub collect

=head2 parse_pacman_query

Parses C<pacman -Q>, a name and version a line. C<repo> and
C<automatic> are undef until L</add_details> fills them in. C<arch> and
C<origin> are undef, as C<pacman -Q> does not give them. Returns an
array ref of packages, or undef if given undef.

    parse_pacman_query("openssl 3.3.1-1\n");
    # [ { name => 'openssl', version => '3.3.1-1', arch => undef, origin => undef, manager => 'pacman', repo => undef,
    #     automatic => undef } ]

=cut

sub parse_pacman_query {
	my ($output) = @_;

	return undef if !defined($output);

	my @packages;
	foreach my $line ( split( /\n/, $output ) ) {
		if ( $line =~ /\A(\S+)\s+(\S+)/ ) {
			my $name    = $1;
			my $version = $2;
			push(
				@packages,
				{
					name      => $name,
					version   => $version,
					arch      => undef,
					origin    => undef,
					manager   => 'pacman',
					repo      => undef,
					automatic => undef
				}
			);
		} ## end if ( $line =~ /\A(\S+)\s+(\S+)/ )
	} ## end foreach my $line ( split( /\n/, $output ) )

	return \@packages;
} ## end sub parse_pacman_query

=head2 parse_name_list

Parses C<pacman -Qdq>, a package name a line. Returns a hash ref of the
names to 1, or undef if given undef.

    parse_name_list("glibc\nzlib\n");    # { glibc => 1, zlib => 1 }

=cut

sub parse_name_list {
	my ($output) = @_;

	return undef if !defined($output);

	my %names;
	foreach my $line ( split( /\n/, $output ) ) {
		next if $line !~ /\A(\S+)\s*\z/;
		$names{$1} = 1;
	}

	return \%names;
} ## end sub parse_name_list

=head2 parse_sync_list

Parses C<pacman -Sl>, lines of C<REPO NAME VERSION>, with
C<[installed]> or C<[installed: VERSION]> after those installed. Returns
a hash ref of C<name\tversion> to the first repo listing it, or undef if
given undef.

    parse_sync_list("core openssl 3.3.1-1 [installed]\nextra curl 8.9.0-1\n");
    # { "openssl\t3.3.1-1" => 'core', "curl\t8.9.0-1" => 'extra' }

=cut

sub parse_sync_list {
	my ($output) = @_;

	return undef if !defined($output);

	my %repos;
	foreach my $line ( split( /\n/, $output ) ) {
		next if $line !~ /\A(\S+) (\S+) (\S+)/;
		my $repo    = $1;
		my $name    = $2;
		my $version = $3;
		$repos{ $name . "\t" . $version } //= $repo;
	}

	return \%repos;
} ## end sub parse_sync_list

=head2 add_details

Sets C<automatic> and C<repo> on each of an array ref of packages, from
a hash ref as from L</parse_name_list> and one as from
L</parse_sync_list>, matched by name and version. Either may be undef,
leaving its field undef. Returns nothing.

    add_details( $packages, { zlib => 1 }, { "zlib\t1:1.3.1-2" => 'core' } );

=cut

sub add_details {
	my ( $packages, $dependency_names, $sync_repos ) = @_;

	foreach my $package ( @{$packages} ) {
		$package->{automatic} = undef;
		if ( defined($dependency_names) ) {
			$package->{automatic} = $dependency_names->{ $package->{name} } ? 1 : 0;
		}
		$package->{repo} = undef;
		if ( defined($sync_repos) ) {
			$package->{repo} = $sync_repos->{ $package->{name} . "\t" . ( $package->{version} // '' ) };
		}
	} ## end foreach my $package ( @{$packages} )

	return;
} ## end sub add_details

1;
