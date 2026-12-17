package Monitoring::Sneck::DangerNoodle::Units;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English      qw(-no_match_vars);
use Scalar::Util qw(blessed);

=head1 NAME

Monitoring::Sneck::DangerNoodle::Units - config units of System::InvAndConf areas from other distros, as agents report them

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# Names that can not be a unit from another distro, as the server's own
# CMDB vars, see Monitoring::Sneck::DangerNoodle::CMDB, use them.
our %TAKEN_NAMES = map { $_ => 1 } qw(services packages users kernel repos mounts zfs time network boot shares
	logging dhcp_server locale bmc files cabling areas);

=head1 SYNOPSIS

    use Monitoring::Sneck::DangerNoodle::Units;

    my $units = Monitoring::Sneck::DangerNoodle::Units::reported($schema);
    # { poudriere => 'poudriere_config' }

    Monitoring::Sneck::DangerNoodle::Units::unit_of('poudriere_config');    # 'poudriere'

=head1 DESCRIPTION

Agents can set up the config units of System::InvAndConf areas from
other distros, such as a System-InvAndConf-Poudriere, and say which they
have in the C<config_units> of their inventory, see
L<Monitoring::Sneck::DangerNoodle::Inventory/CONFIG UNITS>. Such a unit,
C<KEY>, has the job type C<KEY_config>, and is set up from the C<KEY> var
of a instance's CMDB system, handed out as the file C<config.json>.

The server does not have those distros, so it does not check the var
beyond it being a hash, leaving that to the agent, which checks it with
the unit's own C<check_config> before anything is changed. Jobs of one
are refused unless some agent has reported it, need
C<job.create.unit_config>, or C<job.create.unit_config.force> with
C<force> or a C<allow_*> flag, never come from a signed cron or
template, and take C<dry_run>, C<force>, and C<allow_*> flags.

Its drift is what its agent would change, from a dry run of the unit's
plan against the var as the agent last got it, sent in the inventory as
C<unit_drift>, with the hash of that var in C<config_units>. It only
counts while that hash is of the var the system has now, so a CMDB
change is unknown until a C<cmdb_push> hands it out. With that, its
tasks are verified and C<--drifted> targets it, as for the vars the
server knows.
=head1 FUNCTIONS

=head2 unit_of

Returns the unit a job type would be for a unit from another distro,
C<KEY> of C<KEY_config>, or undef if it can not be one: a job type the
server already has, such as C<kernel_config>, or one whose C<KEY> is a
CMDB var of its own, or not lowercase letters, digits, and C<_>
starting with a letter. Whether a agent has reported it is not checked,
see L</reported>.

    unit_of('poudriere_config');    # 'poudriere'
    unit_of('kernel_config');       # undef
    unit_of('shell');               # undef

=cut

sub unit_of {
	my ($job_type) = @_;

	return undef if !defined($job_type) || ref($job_type);
	return undef if $job_type !~ /\A([a-z][a-z0-9_]{0,40})_config\z/;
	my $unit = $1;
	require Monitoring::Sneck::DangerNoodle::Jobs;
	return undef if $Monitoring::Sneck::DangerNoodle::Jobs::JOB_TYPES{$job_type};
	return undef if $TAKEN_NAMES{$unit};

	return $unit;
} ## end sub unit_of

=head2 reported

Returns a hash ref of the units from other distros some agent has in its
inventory now, to their job types, those whose job type L</unit_of>
takes.

- schema :: A connected L<Monitoring::Sneck::DangerNoodle::Schema>. Empty without one, as
when checking job details with no database.

    my $units = reported($schema);    # { poudriere => 'poudriere_config' }

=cut

sub reported {
	my ($schema) = @_;

	return {} if !blessed($schema) || !$schema->can('resultset');
	my $rows = $schema->resultset('InvAreaConfigUnits')
		->search( { present => 1 }, { columns => [qw(unit job_type)], distinct => 1 } );
	my %units;
	while ( my $row = $rows->next ) {
		my $unit = unit_of( $row->job_type );
		next if !defined($unit) || $unit ne ( $row->unit // '' );
		$units{$unit} = $row->job_type;
	}

	return \%units;
} ## end sub reported

=head2 permission

Returns the permission creating a job of a unit from another distro
needs, C<job.create.unit_config.force> if its details have C<force> or
a C<allow_*> flag true, else C<job.create.unit_config>.

- details :: The job details.

    permission( { allow_rebuild => JSON::true } );    # 'job.create.unit_config.force'

=cut

sub permission {
	my ($details) = @_;

	if ( ref($details) eq 'HASH' ) {
		foreach my $key ( keys( %{$details} ) ) {
			next                                  if $key ne 'force' && $key !~ /\Aallow_[a-z0-9_]+\z/;
			return 'job.create.unit_config.force' if $details->{$key};
		}
	}

	return 'job.create.unit_config';
} ## end sub permission

1;
