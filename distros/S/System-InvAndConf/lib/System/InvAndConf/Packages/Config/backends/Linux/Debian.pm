package System::InvAndConf::Packages::Config::backends::Linux::Debian;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use parent 'System::InvAndConf::Packages::Config::backends::Linux';

=head1 NAME

System::InvAndConf::Packages::Config::backends::Linux::Debian - Debian and derivatives package management

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# Where dpkg leaves files when a run was interrupted.
our $DPKG_UPDATES = '/var/lib/dpkg/updates';

# Options apt-get is given for changes.
our @APT_OPTIONS = (
	'-y', '-q',                              '-o', 'Dpkg::Options::=--force-confdef',
	'-o', 'Dpkg::Options::=--force-confold', '-o', 'DPkg::Lock::Timeout=300',
);

# The env apt-get is run with, so nothing prompts.
our %APT_ENV = (
	DEBIAN_FRONTEND          => 'noninteractive',
	APT_LISTCHANGES_FRONTEND => 'none',
	APT_LISTBUGS_FRONTEND    => 'none',
	NEEDRESTART_MODE         => 'l',
	UCF_FORCE_CONFOLD        => '1',
);

=head1 DESCRIPTION

apt-get. See L<System::InvAndConf::Packages::Config/Per Family>.

- DEBIAN_FRONTEND=noninteractive :: No debconf prompts.

- APT_LISTCHANGES_FRONTEND=none, APT_LISTBUGS_FRONTEND=none :: No
changelogs or bug reports.

- NEEDRESTART_MODE=l :: needrestart only lists what needs restarting.

- UCF_FORCE_CONFOLD=1, and dpkg told to keep old configs :: Changed
config files keep the local version.

=head1 METHODS

See L<System::InvAndConf::Packages::Config::backends::Linux> for what each is for.

=head2 can_manage

Returns 1.

=cut

sub can_manage {
	return 1;
}

=head2 can_hold

Returns 1.

=cut

sub can_hold {
	return 1;
}

=head2 facts

Returns a hash ref of C<dpkg_interrupted>, 1 if a dpkg run was
interrupted, as from L</dpkg_interrupted>.

=cut

sub facts {
	return { dpkg_interrupted => dpkg_interrupted($DPKG_UPDATES) };
}

=head2 check

Dies if dpkg was interrupted, rather than finishing someone else's half
done run.

=cut

sub check {
	my ( $class, $facts ) = @_;

	die("dpkg was interrupted, run dpkg --configure -a by hand first\n") if $facts->{dpkg_interrupted};

	return;
}

=head2 steps

Returns the steps.

    System::InvAndConf::Packages::Config::backends::Linux::Debian->steps( action => 'upgrade', packages => ['openssl'] );
    # ( { name => 'upgrade', env => { DEBIAN_FRONTEND => 'noninteractive', ... },
    #     command => [ 'apt-get', 'install', '--only-upgrade', '-y', '-q', ..., 'openssl' ] } )

=cut

sub steps {
	my ( $class, %opts ) = @_;

	my @names = @{ $opts{packages} };
	my @apt   = @APT_OPTIONS;
	if ( $opts{dry_run} ) {
		push( @apt, '-s' );
	}
	# Ubuntu holds phased updates back unless told otherwise. Removing has
	# nothing to do with them.
	my @phased;
	if ( $opts{include_phased} ) {
		@phased = ( '-o', 'APT::Get::Always-Include-Phased-Updates=true' );
	}
	my @steps;
	if ( $opts{refresh} ) {
		push( @steps, { name => 'refresh', env => \%APT_ENV, command => [ 'apt-get', 'update', '-q' ] } );
	}
	my %commands = (
		install => [ 'apt-get',  'install', @apt, @phased, @names ],
		remove  => [ 'apt-get',  'remove',  @apt, @names ],
		upgrade => [ 'apt-get',  'install', '--only-upgrade', @apt, @phased, @names ],
		hold    => [ 'apt-mark', 'hold',    @names ],
		unhold  => [ 'apt-mark', 'unhold',  @names ],
	);
	if ( $opts{full} ) {
		$commands{upgrade} = [ 'apt-get', 'dist-upgrade', @apt, @phased ];
	}
	if ( defined( $commands{ $opts{action} } ) ) {
		push( @steps, { name => $opts{action}, env => \%APT_ENV, command => $commands{ $opts{action} } } );
	}

	return @steps;
} ## end sub steps

=head2 dpkg_interrupted

Returns 1 if dpkg was interrupted, as it left files in its updates dir,
otherwise 0. apt refuses to do anything until C<dpkg --configure -a> has
been run.

    dpkg_interrupted('/var/lib/dpkg/updates');    # 0

=cut

sub dpkg_interrupted {
	my ($dir) = @_;

	my $dir_handle;
	if ( !opendir( $dir_handle, $dir ) ) {
		return 0;
	}
	my @pending_updates;
	foreach my $entry ( readdir($dir_handle) ) {
		next if $entry eq '.';
		next if $entry eq '..';
		push( @pending_updates, $entry );
	}
	closedir($dir_handle);

	return 1 if defined( $pending_updates[0] );
	return 0;
} ## end sub dpkg_interrupted

1;
