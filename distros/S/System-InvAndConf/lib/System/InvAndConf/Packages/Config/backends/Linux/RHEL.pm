package System::InvAndConf::Packages::Config::backends::Linux::RHEL;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use parent 'System::InvAndConf::Packages::Config::backends::Linux';
use System::InvAndConf::Util qw();

=head1 NAME

System::InvAndConf::Packages::Config::backends::Linux::RHEL - RHEL and derivatives package management

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# Where the versionlock plugin's config is, if installed, for dnf4 and
# yum. dnf5 has versionlock built in.
our @VERSIONLOCK_CONFS = ( '/etc/dnf/plugins/versionlock.conf', '/etc/yum/pluginconf.d/versionlock.conf' );

=head1 DESCRIPTION

dnf, or yum without it. dnf may still refresh metadata that has expired
by its own settings. See L<System::InvAndConf::Packages::Config/Per Family>.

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

Returns a hash ref of C<dnf>, 1 if dnf is installed, and C<versionlock>,
1 if dnf5 is, or the versionlock plugin's config is there.

=cut

sub facts {
	my %facts = ( dnf => 0, versionlock => 0 );
	if ( defined( System::InvAndConf::Util::find_in_path('dnf') ) ) {
		$facts{dnf} = 1;
	}
	# dnf5 has versionlock built in, others need the plugin's config
	if ( defined( System::InvAndConf::Util::find_in_path('dnf5') ) ) {
		$facts{versionlock} = 1;
	}
	foreach my $versionlock_conf (@VERSIONLOCK_CONFS) {
		if ( -e $versionlock_conf ) {
			$facts{versionlock} = 1;
		}
	}

	return \%facts;
} ## end sub facts

=head2 check

Dies for hold and unhold without versionlock.

=cut

sub check {
	my ( $class, $facts, $action ) = @_;

	if ( ( $action // '' ) =~ /\A(?:un)?hold\z/ && !$facts->{versionlock} ) {
		die(      'holding needs the versionlock plugin, install python3-dnf-plugin-versionlock, '
				. "or yum-plugin-versionlock for yum\n" );
	}

	return;
} ## end sub check

=head2 steps

Returns the steps.

    System::InvAndConf::Packages::Config::backends::Linux::RHEL->steps( action => 'install', packages => ['tmux'],
        facts => { dnf => 1 } );
    # ( { name => 'install', env => {}, command => [ 'dnf', '-y', 'install', 'tmux' ] } )

=cut

sub steps {
	my ( $class, %opts ) = @_;

	my $tool         = 'yum';
	my $upgrade_verb = 'update';
	if ( $opts{facts}{dnf} ) {
		$tool         = 'dnf';
		$upgrade_verb = 'upgrade';
	}
	my @names;
	if ( !$opts{full} ) {
		@names = @{ $opts{packages} };
	}
	my $answer = '-y';
	if ( $opts{dry_run} ) {
		$answer = '--assumeno';
	}
	my @steps;
	if ( $opts{refresh} ) {
		push( @steps, { name => 'refresh', env => {}, command => [ $tool, '-y', 'makecache' ] } );
	}
	my %commands = (
		install => [ $tool, $answer, 'install',     @names ],
		remove  => [ $tool, $answer, 'remove',      @names ],
		upgrade => [ $tool, $answer, $upgrade_verb, @names ],
		hold    => [ $tool, '-y',    'versionlock', 'add',    @names ],
		unhold  => [ $tool, '-y',    'versionlock', 'delete', @names ],
	);
	if ( defined( $commands{ $opts{action} } ) ) {
		my %step = (
			name    => $opts{action},
			env     => {},
			command => $commands{ $opts{action} },
		);
		# --assumeno exits 1 when it would change something, and on an error,
		# told apart by what dnf 4 and 5 say on one.
		if ( $opts{dry_run} && $opts{action} !~ /hold\z/ ) {
			$step{ok_exits}     = [ 0, 1 ];
			$step{fail_pattern} = qr/^(?:Error:|No match for argument|Failed to resolve)/m;
		}
		push( @steps, \%step );
	} ## end if ( defined( $commands{ $opts{action} } ))

	return @steps;
} ## end sub steps

1;
