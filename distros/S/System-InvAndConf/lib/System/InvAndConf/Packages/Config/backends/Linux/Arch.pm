package System::InvAndConf::Packages::Config::backends::Linux::Arch;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use parent 'System::InvAndConf::Packages::Config::backends::Linux';

=head1 NAME

System::InvAndConf::Packages::Config::backends::Linux::Arch - Arch and derivatives package management

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 DESCRIPTION

pacman. Arch does not support upgrading only some packages, so that is
only done as a full upgrade, C<pacman -Syu>. Refreshing is C<pacman
--noprogressbar -Sy>. Installing after a refresh without upgrading is a
partial upgrade, which Arch does not support, so upgrade first where
that matters. So installing with a refresh is done as one
C<pacman -Syu --needed NAMES>, which needs C<allow_full>. See
L<System::InvAndConf::Packages::Config/Per Family>.

=head1 METHODS

See L<System::InvAndConf::Packages::Config::backends::Linux> for what each is for.

=head2 can_manage

Returns 1.

=cut

sub can_manage {
	return 1;
}

=head2 full_only

Returns 1 for upgrade, and for install with a refresh, as that without
upgrading is a partial upgrade.

=cut

sub full_only {
	my ( $class, $action, $refresh ) = @_;

	return 1 if $action eq 'upgrade';
	return 1 if $action eq 'install' && $refresh;
	return 0;
}

=head2 steps

Returns the steps.

    System::InvAndConf::Packages::Config::backends::Linux::Arch->steps( action => 'install', packages => ['tmux'] );
    # ( { name => 'install', env => {}, command => [ 'pacman', '-S', '--noconfirm', '--needed', 'tmux' ] } )

=cut

sub steps {
	my ( $class, %opts ) = @_;

	my @names = @{ $opts{packages} };
	my @steps;
	# -Syu refreshes on its own, an install with a refresh being one too
	my $install_upgrading = $opts{action} eq 'install' && $opts{refresh};
	if ( $opts{refresh} && $opts{action} ne 'upgrade' && !$install_upgrading ) {
		push( @steps, { name => 'refresh', env => {}, command => [ 'pacman', '--noprogressbar', '-Sy' ] } );
	}
	# A dry run prints what would be done, against the sync database as it
	# is, as refreshing it is a change.
	my %commands;
	if ( $opts{dry_run} ) {
		%commands = (
			install => [ 'pacman', '-S',  '--print', '--needed', @names ],
			remove  => [ 'pacman', '-R',  '--print', @names ],
			upgrade => [ 'pacman', '-Su', '--print' ],
		);
	} else {
		%commands = (
			install => [ 'pacman', '-S',   '--noconfirm', '--needed', @names ],
			remove  => [ 'pacman', '-R',   '--noconfirm', @names ],
			upgrade => [ 'pacman', '-Syu', '--noconfirm' ],
		);
	}
	if ($install_upgrading) {
		$commands{install}
			= $opts{dry_run}
			? [ 'pacman', '-Su', '--print', '--needed', @names ]
			: [ 'pacman', '-Syu', '--noconfirm', '--needed', @names ];
	}
	if ( defined( $commands{ $opts{action} } ) ) {
		push( @steps, { name => $opts{action}, env => {}, command => $commands{ $opts{action} } } );
	}

	return @steps;
} ## end sub steps

1;
