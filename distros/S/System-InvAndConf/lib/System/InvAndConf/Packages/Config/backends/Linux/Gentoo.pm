package System::InvAndConf::Packages::Config::backends::Linux::Gentoo;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use parent 'System::InvAndConf::Packages::Config::backends::Linux';

=head1 NAME

System::InvAndConf::Packages::Config::backends::Linux::Gentoo - Gentoo package management

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 DESCRIPTION

emerge, with C<--ask=n> and C<--quiet-build>. Installed packages are
added to @world, upgraded ones are not, via C<--oneshot>, and removal is
C<--depclean>, which leaves anything still needed. See
L<System::InvAndConf::Packages::Config/Per Family>.

=head1 METHODS

See L<System::InvAndConf::Packages::Config::backends::Linux> for what each is for.

=head2 can_manage

Returns 1.

=cut

sub can_manage {
	return 1;
}

=head2 steps

Returns the steps.

    System::InvAndConf::Packages::Config::backends::Linux::Gentoo->steps( action => 'upgrade', full => 1, packages => [] );
    # ( { name => 'upgrade', env => {},
    #     command => [ 'emerge', '--update', '--deep', '--newuse', '--ask=n', '--quiet-build', '@world' ] } )

=cut

sub steps {
	my ( $class, %opts ) = @_;

	my @names = @{ $opts{packages} };
	my @pretend;
	if ( $opts{dry_run} ) {
		@pretend = ('--pretend');
	}
	my @common = ( '--ask=n', '--quiet-build', @pretend );
	my @steps;
	if ( $opts{refresh} ) {
		push( @steps, { name => 'refresh', env => {}, command => [ 'emaint', 'sync', '-a' ] } );
	}
	my %commands = (
		install => [ 'emerge', @common,      @names ],
		remove  => [ 'emerge', '--depclean', '--ask=n',  @pretend, @names ],
		upgrade => [ 'emerge', '--oneshot',  '--update', @common,  @names ],
	);
	if ( $opts{full} ) {
		$commands{upgrade} = [ 'emerge', '--update', '--deep', '--newuse', @common, '@world' ];
	}
	if ( defined( $commands{ $opts{action} } ) ) {
		push( @steps, { name => $opts{action}, env => {}, command => $commands{ $opts{action} } } );
	}

	return @steps;
} ## end sub steps

1;
