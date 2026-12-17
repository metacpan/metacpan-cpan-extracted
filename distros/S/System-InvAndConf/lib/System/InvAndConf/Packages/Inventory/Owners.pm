package System::InvAndConf::Packages::Inventory::Owners;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use parent 'System::InvAndConf::Packages::Type';
use System::InvAndConf::Target qw();

=head1 NAME

System::InvAndConf::Packages::Inventory::Owners - which package installed each of a list of files

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# The most bytes of paths handed to one run of a lookup tool, well under
# the argument limits of Linux and FreeBSD.
our $MAX_BATCH_BYTES = 65536;

# Dirs that are the same as another on a merged /usr, so a file mapped
# from one may be known to the package database by the other.
our @MERGED_DIRS
	= ( [ '/usr/bin', '/bin' ], [ '/usr/sbin', '/sbin' ], [ '/usr/lib64', '/lib64' ], [ '/usr/lib', '/lib' ] );

=head1 SYNOPSIS

    use System::InvAndConf::Packages::Inventory::Owners;

    my $owners = System::InvAndConf::Packages::Inventory::Owners->collect(
        paths => [ '/usr/sbin/nginx', '/usr/lib/x86_64-linux-gnu/libssl.so.3' ] );
    # { '/usr/sbin/nginx' => 'nginx', '/usr/lib/x86_64-linux-gnu/libssl.so.3' => 'libssl3t64' }

    # inside a container, its paths as it sees them
    my $owners = System::InvAndConf::Packages::Inventory::Owners->collect(
        paths  => ['/usr/sbin/nginx'],
        target => { root => '/proc/4242/root' }
    );

=head1 DESCRIPTION

Asks the package database who installed each file, as the package names
other package types use, without versions or architectures.

On a merged C</usr>, a file not found is tried again by the other name
of its dir, such as C</lib/x86_64-linux-gnu/libc.so.6> for
C</usr/lib/x86_64-linux-gnu/libc.so.6>, as older packages ship it there.

=head2 Backends

- FreeBSD :: L<System::InvAndConf::Packages::Inventory::Owners::backends::FreeBSD>,
C<pkg which>, also for a C<root> or C<jail>.

- Debian :: L<System::InvAndConf::Packages::Inventory::Owners::backends::Linux::Debian>,
C<dpkg-query -S>.

- RHEL and SUSE :: L<System::InvAndConf::Packages::Inventory::Owners::backends::Linux::RHEL>
and L<System::InvAndConf::Packages::Inventory::Owners::backends::Linux::SUSE>, C<rpm -qf>.

- Arch :: L<System::InvAndConf::Packages::Inventory::Owners::backends::Linux::Arch>,
C<pacman -Qo>.

- Alpine :: L<System::InvAndConf::Packages::Inventory::Owners::backends::Linux::Alpine>,
C<apk info -W>.

- OpenWrt :: L<System::InvAndConf::Packages::Inventory::Owners::backends::Linux::OpenWrt>,
C<apk info -W>, allowing for OpenWrt versions.

- Other Linux :: L<System::InvAndConf::Packages::Inventory::Owners::backends::Linux>, none,
such as Gentoo.

=head1 METHODS

=head2 collect

Returns a hash ref of each path found to its package. Paths no package
has are left out, as are relative paths, and with none left it returns
C<{}> without looking for a backend. Returns undef if it can not be told,
such as with no way known for the family or the tool failing.

- paths :: Array ref of absolute paths, as the target sees them.

- target :: See L<System::InvAndConf::Packages::Target>. Default :: the host

=cut

sub collect {
	my ( $class, %opts ) = @_;

	$opts{target} = System::InvAndConf::Target::normalize( $opts{target}, qw(root jail) );
	my @paths = grep { defined($_) && m{\A/} } @{ $opts{paths} // [] };
	return {} if !@paths;
	$opts{paths} = \@paths;

	return $class->SUPER::collect(%opts);
} ## end sub collect

=head1 FUNCTIONS

=head2 lookup

Runs a lookup over paths in batches, then the other names on a merged
C</usr> of those not found, giving the results under the names asked
for. Used by the backends.

- paths :: Array ref of paths.

- query :: Code ref taking an array ref of paths and returning a hash ref
of those found to their packages, or undef if the tool failed.

Returns the hash ref of L</collect>, or undef if any batch failed.

    lookup( [ '/usr/lib/libc.so.6' ], sub { return { '/lib/libc.so.6' => 'libc6' } } );
    # { '/usr/lib/libc.so.6' => 'libc6' }

=cut

sub lookup {
	my ( $paths, $query ) = @_;

	my %unique = map { $_ => 1 } @{$paths};
	my $found  = _query_batches( [ sort( keys(%unique) ) ], $query );
	return undef if !defined($found);

	my %asked_as;
	foreach my $path ( sort( keys(%unique) ) ) {
		next if exists( $found->{$path} );
		foreach my $other ( alternates($path) ) {
			push( @{ $asked_as{$other} }, $path );
		}
	}
	if (%asked_as) {
		my $again = _query_batches( [ sort( keys(%asked_as) ) ], $query );
		return undef if !defined($again);
		foreach my $other ( keys( %{$again} ) ) {
			foreach my $path ( @{ $asked_as{$other} // [] } ) {
				$found->{$path} //= $again->{$other};
			}
		}
	}

	my %owners;
	foreach my $path ( keys(%unique) ) {
		$owners{$path} = $found->{$path} if defined( $found->{$path} );
	}

	return \%owners;
} ## end sub lookup

=head2 alternates

Returns the other names a path has on a merged C</usr>.

    alternates('/usr/lib/x86_64-linux-gnu/libc.so.6');    # ( '/lib/x86_64-linux-gnu/libc.so.6' )
    alternates('/sbin/sshd');                            # ( '/usr/sbin/sshd' )

=cut

sub alternates {
	my ($path) = @_;

	foreach my $pair (@MERGED_DIRS) {
		my ( $usr, $root ) = @{$pair};
		return ( $root . substr( $path, length($usr) ) ) if index( $path, $usr . '/' ) == 0;
		return ( $usr . substr( $path, length($root) ) ) if index( $path, $root . '/' ) == 0;
	}

	return ();
} ## end sub alternates

# _query_batches
#
# Runs a lookup over paths, at most $MAX_BATCH_BYTES of them at a time.
#
# Args...
#   - paths :: Array ref of paths.
#   - query :: Code ref, as lookup takes.
#
# Returns a hash ref of the paths found to their packages, merged over
# every batch, or undef if any batch failed.
#
# Example...
#   _query_batches( [ '/usr/sbin/nginx' ], $query );    # { '/usr/sbin/nginx' => 'nginx' }
sub _query_batches {
	my ( $paths, $query ) = @_;

	my %found;
	my @batch;
	my $bytes = 0;
	foreach my $path ( @{$paths}, undef ) {
		if ( @batch && ( !defined($path) || $bytes + length($path) + 1 > $MAX_BATCH_BYTES ) ) {
			my $batch_found = $query->( [@batch] );
			return undef if !defined($batch_found);
			%found = ( %found, %{$batch_found} );
			@batch = ();
			$bytes = 0;
		}
		last if !defined($path);
		push( @batch, $path );
		$bytes += length($path) + 1;
	} ## end foreach my $path ( @{$paths}, undef )

	return \%found;
} ## end sub _query_batches

1;
