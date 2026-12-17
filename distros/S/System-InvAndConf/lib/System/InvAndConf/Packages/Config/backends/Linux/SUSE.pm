package System::InvAndConf::Packages::Config::backends::Linux::SUSE;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use parent 'System::InvAndConf::Packages::Config::backends::Linux';

=head1 NAME

System::InvAndConf::Packages::Config::backends::Linux::SUSE - SUSE and openSUSE package management

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# zypper exits that are not a failure: 102 a reboot is needed, 103 zypper
# updated itself, 106 some repos were skipped, and 107 a rpm script
# failed, though the packages are in.
our @OK_EXITS = ( 0, 102, 103, 106, 107 );

=head1 DESCRIPTION

zypper. See L<System::InvAndConf::Packages::Config/Per Family>.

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

=head2 steps

Returns the steps. A full upgrade of a rolling release, going by the
os-release C<ID> in the facts, is C<zypper dup>. Each takes the exits in
C<@OK_EXITS> as done, such as 102, a reboot needed.

    System::InvAndConf::Packages::Config::backends::Linux::SUSE->steps( action => 'upgrade', full => 1, packages => [],
        facts => { release => { ID => 'opensuse-tumbleweed' } } );
    # ( { name => 'upgrade', env => {}, command => [ 'zypper', '-n', '--no-refresh', 'dup', '--auto-agree-with-licenses' ],
    #     ok_exits => [ 0, 102, 103, 106, 107 ] } )

=cut

sub steps {
	my ( $class, %opts ) = @_;

	my $rolling    = 0;
	my $release    = $opts{facts}{release} // {};
	my $release_id = $release->{ID}        // '';
	if ( $release_id =~ /tumbleweed|slowroll/ ) {
		$rolling = 1;
	}
	my @zypper = ( 'zypper', '-n' );
	if ( !( $opts{refresh} && !$opts{dry_run} ) ) {
		push( @zypper, '--no-refresh' );
	}
	my @names;
	if ( !$opts{full} ) {
		@names = @{ $opts{packages} };
	}
	my @dry;
	if ( $opts{dry_run} ) {
		@dry = ('--dry-run');
	}
	my $upgrade_verb = 'update';
	if ( $opts{full} && $rolling ) {
		$upgrade_verb = 'dup';
	}
	my @steps;
	if ( $opts{refresh} ) {
		push( @steps,
			{ name => 'refresh', env => {}, command => [ 'zypper', '-n', 'refresh' ], ok_exits => [@OK_EXITS] } );
	}
	my %commands = (
		install => [ @zypper,  'install',     @dry,         '--auto-agree-with-licenses', @names ],
		remove  => [ @zypper,  'remove',      @dry,         @names ],
		upgrade => [ @zypper,  $upgrade_verb, @dry,         '--auto-agree-with-licenses', @names ],
		hold    => [ 'zypper', '-n',          'addlock',    @names ],
		unhold  => [ 'zypper', '-n',          'removelock', @names ],
	);

	if ( defined( $commands{ $opts{action} } ) ) {
		push( @steps,
			{ name => $opts{action}, env => {}, command => $commands{ $opts{action} }, ok_exits => [@OK_EXITS] } );
	}

	return @steps;
} ## end sub steps

1;
