package Monitoring::Sneck::DangerNoodle::Agent::Inventory::ManagedFiles;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English     qw(-no_match_vars);
use Digest::SHA qw();
use File::Find  ();
use Fcntl       qw(O_RDONLY O_NONBLOCK O_NOFOLLOW S_ISREG);
use System::Tasks::Type::files_deploy;

=head1 NAME

Monitoring::Sneck::DangerNoodle::Agent::Inventory::ManagedFiles - the files under the agent's file_paths

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# The most files reported, as the server takes no more.
our $MAX_FILES = 50000;

# Dirs a glob is not walked into, as what is in them is made up by the
# kernel, some blocking or near endless, and never deployed.
our @NOT_WALKED = qw(/proc /sys);

=head1 SYNOPSIS

    use Monitoring::Sneck::DangerNoodle::Agent::Inventory::ManagedFiles;

    Monitoring::Sneck::DangerNoodle::Agent::Inventory::ManagedFiles::add( $report, file_paths => ['/etc/motd'] );

=head1 DESCRIPTION

Reports the plain files matching the agent's C<file_paths>, the paths
files_deploy tasks may change, so the server can tell which declared
files differ from what is there via C<cmdb drift>.

Each is a hash ref of C<path>, C<sha256>, C<size>, C<mode>, as octal
such as C<0644>, C<owner>, and C<owner_group>, the last two names, or
the numbers if they have none.

Symlinks are not followed or reported, and a glob is only walked from
its first part with a wildcard, so C</usr/local/etc/nginx/**> walks
C</usr/local/etc/nginx>. C</proc> and C</sys> are not walked into, as
the kernel makes up what is there. A file is opened without blocking
and checked to be a plain file once open, so a FIFO or a file that
would block on reading, such as C</proc/kmsg>, is left out rather than
hanging the inventory.

No more than 50000 files are reported. If more match, C<managed_files>
is put in C<skipped> with why in C<system.raw.errors.managed_files>,
so the server keeps what it had rather than taking the files left out
as missing.

=head1 FUNCTIONS

=head2 add

Adds C<managed_files> to a report. With no C<file_paths>, it is listed
in C<skipped> instead, as there is nothing managed to report.

- file_paths :: Array ref of the globs.

    add( $report, file_paths => [ '/usr/local/etc/nginx/**', '/etc/motd' ] );

=cut

sub add {
	my ( $report, %opts ) = @_;

	my $globs = $opts{file_paths} // [];
	if ( !defined( $globs->[0] ) ) {
		push( @{ $report->{skipped} }, 'managed_files' );
		return;
	}

	my $allowed    = System::Tasks::Type::files_deploy::paths_regex($globs);
	my $root       = $System::Tasks::Type::files_deploy::ROOT;
	my %not_walked = map { $root . $_ => 1 } @NOT_WALKED;
	my %found;
	foreach my $glob ( @{$globs} ) {
		# Walk from the last dir before the first wildcard.
		my @parts = split( m{/}, substr( $glob, 1 ) );
		my @fixed;
		foreach my $part (@parts) {
			last if $part =~ /[*?]/;
			push( @fixed, $part );
		}
		my $start = $root . '/' . join( '/', @fixed );
		if ( scalar(@fixed) == scalar(@parts) ) {
			_add_file( \%found, $root, $start, $allowed );
			last if scalar( keys(%found) ) > $MAX_FILES;
			next;
		}
		next if !-d $start;
		next if -l $start;
		File::Find::find(
			{
				no_chdir => 1,
				wanted   => sub {
					# Past the most there is no point going on.
					if ( $not_walked{$File::Find::name} || scalar( keys(%found) ) > $MAX_FILES ) {
						$File::Find::prune = 1;
						return;
					}
					_add_file( \%found, $root, $File::Find::name, $allowed );
				},
			},
			$start
		);
		last if scalar( keys(%found) ) > $MAX_FILES;
	} ## end foreach my $glob ( @{$globs} )

	# Files named without a wildcard count too, so it is the count that says.
	if ( scalar( keys(%found) ) > $MAX_FILES ) {
		push( @{ $report->{skipped} }, 'managed_files' );
		$report->{system}{raw}{errors}{managed_files}
			= 'more than ' . $MAX_FILES . ' files match file_paths, the most reported, so narrow them';
		return;
	}

	my @managed_files;
	foreach my $path ( sort( keys(%found) ) ) {
		push( @managed_files, $found{$path} );
	}
	$report->{managed_files} = \@managed_files;

	return;
} ## end sub add

# _add_file
#
# Adds a file to those found, if it is a plain file matching file_paths.
# It is opened without blocking or following a symlink, and checked to be
# a plain file once open, as the path may have changed since it was
# looked at, such as to a FIFO, which would block. One that can not be
# read without blocking, such as /proc/kmsg, is left out.
#
# Args...
#   - found :: Hash ref of paths to items, changed in place.
#   - root :: What is in front of every path, for tests.
#   - full :: The path on disk.
#   - allowed :: The regexp from paths_regex.
#
# Returns nothing.
#
# Example...
#   _add_file( \%found, '', '/etc/motd', $allowed );
sub _add_file {
	my ( $found, $root, $full, $allowed ) = @_;

	return if -l $full;
	return if !-f $full;
	my $path = substr( $full, length($root) );
	return if $path !~ $allowed;
	return if exists( $found->{$path} );

	my $fh;
	return if !sysopen( $fh, $full, O_RDONLY | O_NONBLOCK | O_NOFOLLOW );
	my @stat = stat($fh);
	if ( !@stat || !S_ISREG( $stat[2] ) ) {
		close($fh);
		return;
	}
	my $file_mode = $stat[2];
	my $file_uid  = $stat[4];
	my $file_gid  = $stat[5];
	my $file_size = $stat[7];
	binmode($fh);
	my $sha       = Digest::SHA->new(256);
	my $hashed_ok = eval { $sha->addfile($fh); 1 };
	close($fh);
	return if !$hashed_ok;

	# Falls back to the numeric ID if there is no name for it.
	my $owner = getpwuid($file_uid);
	if ( !defined($owner) ) {
		$owner = $file_uid;
	}
	my $group = getgrgid($file_gid);
	if ( !defined($group) ) {
		$group = $file_gid;
	}
	$found->{$path} = {
		path   => $path,
		sha256 => $sha->hexdigest,
		size   => $file_size,
		mode   => sprintf( '%04o', $file_mode & oct('0777') ),
		# Forced to strings so a numeric ID fallback is still a JSON string.
		owner       => '' . $owner,
		owner_group => '' . $group,
	};

	return;
} ## end sub _add_file

1;
