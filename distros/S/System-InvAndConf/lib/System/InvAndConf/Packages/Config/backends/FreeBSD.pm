package System::InvAndConf::Packages::Config::backends::FreeBSD;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);

=head1 NAME

System::InvAndConf::Packages::Config::backends::FreeBSD - FreeBSD package management

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 DESCRIPTION

pkg, with C<pkg -j> for a jail. See L<System::InvAndConf::Packages::Config/Per Family>.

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

Returns an empty hash ref.

=cut

sub facts {
	return {};
}

=head2 check

Does nothing.

=cut

sub check {
	return;
}

=head2 full_only

Returns 0.

=cut

sub full_only {
	return 0;
}

=head2 steps

Returns the steps.

    System::InvAndConf::Packages::Config::backends::FreeBSD->steps( action => 'install', packages => ['nginx'],
        target => { jail => 'www' } );
    # ( { name => 'install', env => { ASSUME_ALWAYS_YES => 'yes' },
    #     command => [ 'pkg', '-j', 'www', 'install', '-y', '-U', 'nginx' ] } )

=cut

sub steps {
	my ( $class, %opts ) = @_;

	my @pkg = ('pkg');
	if ( defined( $opts{target}{jail} ) ) {
		push( @pkg, '-j', $opts{target}{jail} );
	}
	my %env = ( ASSUME_ALWAYS_YES => 'yes' );
	my @names;
	if ( !$opts{full} ) {
		@names = @{ $opts{packages} };
	}
	# A dry run's refresh is not run, so it must not refresh on its own.
	my @fixed = ('-U');
	if ( $opts{refresh} && !$opts{dry_run} ) {
		@fixed = ();
	}
	my @mode = ('-y');
	if ( $opts{dry_run} ) {
		@mode = ('-n');
	}

	my @steps;
	if ( $opts{refresh} ) {
		push( @steps, { name => 'refresh', env => \%env, command => [ @pkg, 'update' ] } );
	}
	my %commands = (
		install => [ @pkg, 'install', @mode, @fixed, @names ],
		remove  => [ @pkg, 'delete',  @mode, @names ],
		upgrade => [ @pkg, 'upgrade', @mode, @fixed, @names ],
		hold    => [ @pkg, 'lock',    '-y',  @names ],
		unhold  => [ @pkg, 'unlock',  '-y',  @names ],
	);
	if ( defined( $commands{ $opts{action} } ) ) {
		my %step = (
			name    => $opts{action},
			env     => \%env,
			command => $commands{ $opts{action} },
		);
		# pkg -n exits 1 when it would change something, and on an error,
		# told apart by pkg: starting an error line, though not a warning.
		if ( $opts{dry_run} && $opts{action} !~ /hold\z/ ) {
			$step{ok_exits}     = [ 0, 1 ];
			$step{fail_pattern} = qr/^pkg: (?!Warning)/m;
		}
		push( @steps, \%step );
	} ## end if ( defined( $commands{ $opts{action} } ))

	return @steps;
} ## end sub steps

1;
