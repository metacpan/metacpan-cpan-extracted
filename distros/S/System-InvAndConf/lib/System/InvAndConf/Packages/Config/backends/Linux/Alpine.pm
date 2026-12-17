package System::InvAndConf::Packages::Config::backends::Linux::Alpine;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use parent 'System::InvAndConf::Packages::Config::backends::Linux';

=head1 NAME

System::InvAndConf::Packages::Config::backends::Linux::Alpine - Alpine package management

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 DESCRIPTION

apk. See L<System::InvAndConf::Packages::Config/Per Family>.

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

    System::InvAndConf::Packages::Config::backends::Linux::Alpine->steps( action => 'remove', packages => ['curl'] );
    # ( { name => 'remove', env => {}, command => [ 'apk', 'del', 'curl' ] } )

=cut

sub steps {
	my ( $class, %opts ) = @_;

	my @names;
	if ( !$opts{full} ) {
		@names = @{ $opts{packages} };
	}
	my @dry;
	if ( $opts{dry_run} ) {
		@dry = ('--simulate');
	}
	my @steps;
	if ( $opts{refresh} ) {
		push( @steps, { name => 'refresh', env => {}, command => [ 'apk', 'update' ] } );
	}
	my %commands = (
		install => [ 'apk', 'add',     @dry, @names ],
		remove  => [ 'apk', 'del',     @dry, @names ],
		upgrade => [ 'apk', 'upgrade', @dry, @names ],
	);
	if ( defined( $commands{ $opts{action} } ) ) {
		push( @steps, { name => $opts{action}, env => {}, command => $commands{ $opts{action} } } );
	}

	return @steps;
} ## end sub steps

1;
