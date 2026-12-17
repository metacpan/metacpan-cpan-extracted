package System::InvAndConf::Packages::Inventory::Owners::backends::Linux::RHEL;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English                                         qw(-no_match_vars);
use System::InvAndConf::Util                        qw();
use System::InvAndConf::Packages::Inventory::Owners qw();

=head1 NAME

System::InvAndConf::Packages::Inventory::Owners::backends::Linux::RHEL - who installed a file, via rpm

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 DESCRIPTION

Uses C<rpm -qf>, with C<--root> under a root. Each owning package's file
list is printed with its name, so what it says can not be lined up wrong
with the paths asked for, even when some have no owner or are gone.

=head1 METHODS

=head2 collect

See L<System::InvAndConf::Packages::Inventory::Owners/collect>.

=cut

sub collect {
	my ( $class, %opts ) = @_;

	my @command = ('rpm');
	if ( defined( $opts{target}{root} ) ) {
		push( @command, '--root', $opts{target}{root} );
	}

	return System::InvAndConf::Packages::Inventory::Owners::lookup(
		$opts{paths},
		sub {
			my ($batch) = @_;
			my ( $output, $exit )
				= System::InvAndConf::Util::run_command_status( @command, '-qf', '--qf', '[%{FILENAMES}\t%{NAME}\n]',
					@{$batch} );
			# Each path without an owner adds one to the exit code.
			return undef if !defined($output) || $exit < 0;
			my $files = parse_rpm_files($output);
			my %found;
			foreach my $path ( @{$batch} ) {
				$found{$path} = $files->{$path} if defined( $files->{$path} );
			}
			return \%found;
		}
	);
} ## end sub collect

=head2 parse_rpm_files

Parses C<rpm -qf --qf '[%{FILENAMES}\t%{NAME}\n]'> output into a hash
ref of the files listed to their packages, the first winning. Lines
saying a file has no owner are skipped.

    parse_rpm_files("/usr/sbin/nginx\tnginx\nfile /x is not owned by any package\n");    # { '/usr/sbin/nginx' => 'nginx' }

=cut

sub parse_rpm_files {
	my ($output) = @_;

	my %files;
	foreach my $line ( split( /\n/, $output // '' ) ) {
		next if $line !~ /\A(\/[^\t]*)\t(\S+)\z/;
		$files{$1} //= $2;
	}

	return \%files;
} ## end sub parse_rpm_files

1;
