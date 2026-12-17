package System::Tasks::Type::ensure;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English                    qw(-no_match_vars);
use System::Tasks::UnitConfig  ();
use System::Tasks::Type::multi ();

=head1 NAME

System::Tasks::Type::ensure - setting a host up from all of its configs in one task

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# The config vars a ensure task sets up that are not a config unit's, to
# the job type doing it. Each config unit's var is its key, set up by its
# job type, see System::Tasks::UnitConfig.
our %TYPES = (
	repos    => 'repo_config',
	packages => 'package_config',
	files    => 'files_deploy',
);

# Config units a ensure task does not set up, as network_config needs a
# confirm window of its own.
our %NOT_ENSURED = ( network => 1 );

# The order used if the task gives none, the config units not in it
# after, in the order they are applied.
our @ORDER = qw(repos kernel zfs mounts packages locale users files services logging shares dhcp_server time boot bmc);

=head1 SYNOPSIS

    my $tasks  = System::Tasks->new( tmp_dir => '/var/db/tasks/tmp' );
    my $result = $tasks->run(
        task => {
            id          => 4,
            job_type    => 'ensure',
            job_details => {
                configs => { packages => { %{$packages_config}, allow_remove => 1 }, services => $services_config },
            },
        },
        output_dir => '/var/db/tasks/out/4',
    );

=head1 DESCRIPTION

Sets a host up from every config it is given, in one task: its repos,
packages, users, files, services, and the rest. Each config is done by
the job type for it, as a step of a multi task, see
L<System::Tasks::Type::multi>. Each config var and the job type doing
it, in the default order, are...

- repos :: repo_config

- kernel :: kernel_config

- zfs :: zfs_config

- mounts :: mount_config

- packages :: package_config

- locale :: locale_config

- users :: user_config

- files :: files_deploy

- services :: service_config

- logging :: logging_config

- shares :: share_config

- dhcp_server :: dhcp_server_config

- time :: time_config

- boot :: boot_config

- bmc :: bmc_config

- any other config unit's key :: its job type, see
L<System::Tasks::UnitConfig/units>, after those
above unless the order says. Not network, as network_config needs a
confirm window of its own.

Only the configs of the vars the system has are expected to be given,
so a var without one is skipped, saying so. Flags such as
C<allow_remove> or C<update_db> go in the config they are for, and
C<on_failure> is the task's, as for a multi task.

The job details are...

- configs :: Hash ref of config var names to their configs, each the
C<config> of that var's job type, its flags included, such as
C<packages> to that of package_config.

- order :: Array ref of the config vars to do, in order. Default :: the
order above

- on_failure :: As for a multi task. Default :: stop

- dry_run :: Handed to each step.

=head1 METHODS

=head2 run

Runs the task, see L<System::Tasks/TASK TYPES>.
Returns what
L<System::Tasks::Type::multi/run> does.

=cut

sub run {
	my ( $class, $tasks, $task, $out, $opts ) = @_;

	my $details = $task->{job_details} // {};
	my %multi   = ( steps => steps($details) );
	foreach my $key (qw(on_failure dry_run)) {
		$multi{$key} = $details->{$key} if defined( $details->{$key} );
	}

	return System::Tasks::Type::multi->run( $tasks, { %{$task}, job_details => \%multi }, $out, $opts );
} ## end sub run

=head1 FUNCTIONS

These are what L</run> is made of, for planning or reporting a task
without running it.

=head2 types

Returns the job types of a ensure task's order, in order.

    my @types = types( { order => [ 'packages', 'services' ] } );    # ( 'package_config', 'service_config' )

=cut

sub types {
	my ($details) = @_;

	my $types_of = var_types();
	my @types;
	foreach my $name ( @{ order($details) } ) {
		next if !defined($name);
		next if !defined( $types_of->{$name} );
		push( @types, $types_of->{$name} );
	}

	return @types;
} ## end sub types

=head2 order

Returns a ensure task's order, a array ref of config var names, or the
default if it has none, C<@ORDER> then the other config units.

    my $order = order( {} );    # [ 'repos', 'kernel', 'zfs', 'mounts', 'packages', 'locale', 'users', 'files', 'services', ... ]

=cut

sub order {
	my ($details) = @_;

	if ( ref($details) eq 'HASH' && ref( $details->{order} ) eq 'ARRAY' ) {
		return $details->{order};
	}
	my %listed = map  { $_ => 1 } @ORDER;
	my @others = grep { !$listed{$_} && !$NOT_ENSURED{$_} }
		map { $_->{unit} } @{ System::Tasks::UnitConfig::units() };

	return [ @ORDER, @others ];
} ## end sub order

=head2 steps

Returns the steps of a ensure task, as the C<steps> of a multi task, a
array ref of hash refs of C<name>, the config var, C<job_type>, and
C<details>, its config and the task's C<dry_run>, plus C<skip>, why it is
skipped, for a var the system does not have. Unknown names are left out.

    my $steps = steps( { order => ['packages'], dry_run => 1, configs => { packages => $packages_config } } );
    # [ { name => 'packages', job_type => 'package_config',
    #     details => { dry_run => 1, config => $packages_config } } ]

=cut

sub steps {
	my ($details) = @_;

	$details = {} if ref($details) ne 'HASH';
	my $configs = {};
	if ( ref( $details->{configs} ) eq 'HASH' ) {
		$configs = $details->{configs};
	}

	my $types_of = var_types();
	my @steps;
	foreach my $name ( @{ order($details) } ) {
		next if !defined($name);
		my $type = $types_of->{$name};
		next if !defined($type);
		my %step = ( name => $name, job_type => $type, details => {} );
		if ( !defined( $configs->{$name} ) ) {
			$step{skip} = 'no ' . $name . ' given';
			push( @steps, \%step );
			next;
		}
		$step{details}{dry_run} = $details->{dry_run} if defined( $details->{dry_run} );
		$step{details}{config}  = $configs->{$name};
		push( @steps, \%step );
	} ## end foreach my $name ( @{ order($details) } )

	return \@steps;
} ## end sub steps

=head2 var_types

Returns what job type sets up each config var a ensure task can, those
of C<%TYPES> and each config unit's but network, as a hash ref of var
names to job types.

    var_types()->{kernel};    # 'kernel_config'
    var_types()->{files};     # 'files_deploy'

=cut

sub var_types {
	my %types = %TYPES;
	foreach my $unit ( @{ System::Tasks::UnitConfig::units() } ) {
		next if $NOT_ENSURED{ $unit->{unit} };
		$types{ $unit->{unit} } = $unit->{job_type};
	}

	return \%types;
}

1;
