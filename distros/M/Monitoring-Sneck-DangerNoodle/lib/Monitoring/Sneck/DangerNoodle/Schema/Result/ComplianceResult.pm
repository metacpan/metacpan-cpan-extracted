package Monitoring::Sneck::DangerNoodle::Schema::Result::ComplianceResult;

use strict;
use warnings;
use English qw(-no_match_vars);
use base 'Monitoring::Sneck::DangerNoodle::Schema::ResultBase';

=head1 NAME

Monitoring::Sneck::DangerNoodle::Schema::Result::ComplianceResult - DBIx::Class result class for a compliance check result

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 DESCRIPTION

Maps the C<compliance_results> table. See L<Monitoring::Sneck::DangerNoodle::Sneck> for
what it holds.

=head1 COLUMNS

- id

- instance_id

- name

- control

- framework

- severity

- state

- exit

- output

- error

- command

- run_time

- last_ran

- cached

- sneck_waived

- waived_until

- waiver

- waived_by

- waiver_id

- present

- removed_at

- first_seen

- last_seen

- ctime

- mtime

=cut

__PACKAGE__->table('compliance_results');

__PACKAGE__->add_columns(
	id           => { data_type => 'bigint',                   is_auto_increment => 1, is_nullable => 0 },
	instance_id  => { data_type => 'bigint',                   is_nullable       => 0 },
	name         => { data_type => 'text',                     is_nullable       => 0 },
	control      => { data_type => 'text',                     is_nullable       => 1 },
	framework    => { data_type => 'text',                     is_nullable       => 1 },
	severity     => { data_type => 'text',                     is_nullable       => 1 },
	state        => { data_type => 'check_state',              is_nullable       => 0 },
	exit         => { data_type => 'integer',                  is_nullable       => 1 },
	output       => { data_type => 'text',                     is_nullable       => 1 },
	error        => { data_type => 'text',                     is_nullable       => 1 },
	command      => { data_type => 'text',                     is_nullable       => 1 },
	run_time     => { data_type => 'double precision',         is_nullable       => 1 },
	last_ran     => { data_type => 'timestamp with time zone', is_nullable       => 1 },
	cached       => { data_type => 'boolean',                  is_nullable       => 0, default_value => \'false' },
	sneck_waived => { data_type => 'boolean',                  is_nullable       => 0, default_value => \'false' },
	waived_until => { data_type => 'date',                     is_nullable       => 1 },
	waiver       => { data_type => 'text',                     is_nullable       => 1 },
	waived_by    => { data_type => 'text',                     is_nullable       => 1 },
	waiver_id    => { data_type => 'bigint',                   is_nullable       => 1 },
	present      => { data_type => 'boolean',                  is_nullable       => 0, default_value => \'true' },
	removed_at   => { data_type => 'timestamp with time zone', is_nullable       => 1 },
	first_seen   => { data_type => 'timestamp with time zone', is_nullable       => 0, default_value => \'now()' },
	last_seen    => { data_type => 'timestamp with time zone', is_nullable       => 0, default_value => \'now()' },
	ctime        => { data_type => 'timestamp with time zone', is_nullable       => 0, default_value => \'now()' },
	mtime        => { data_type => 'timestamp with time zone', is_nullable       => 0, default_value => \'now()' },
);

__PACKAGE__->set_primary_key('id');

__PACKAGE__->add_unique_constraint( compliance_results_instance_id_name => [ 'instance_id', 'name' ] );

__PACKAGE__->belongs_to( instance => 'Monitoring::Sneck::DangerNoodle::Schema::Result::Instance', 'instance_id' );
__PACKAGE__->belongs_to(
	central_waiver => 'Monitoring::Sneck::DangerNoodle::Schema::Result::ComplianceWaiver',
	'waiver_id', { join_type => 'left' }
);

1;
