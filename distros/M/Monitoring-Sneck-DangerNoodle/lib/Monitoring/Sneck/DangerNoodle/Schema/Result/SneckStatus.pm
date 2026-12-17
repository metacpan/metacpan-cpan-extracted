package Monitoring::Sneck::DangerNoodle::Schema::Result::SneckStatus;

use strict;
use warnings;
use English qw(-no_match_vars);
use base 'Monitoring::Sneck::DangerNoodle::Schema::ResultBase';

=head1 NAME

Monitoring::Sneck::DangerNoodle::Schema::Result::SneckStatus - DBIx::Class result class for the sneck status of an instance

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 DESCRIPTION

Maps the C<sneck_status> table. See L<Monitoring::Sneck::DangerNoodle::Sneck> for
what it holds.

=head1 COLUMNS

- id

- instance_id

- ok

- warning

- critical

- unknown

- errored

- alert

- compliance_ok

- compliance_warning

- compliance_critical

- compliance_unknown

- compliance_errored

- compliance_waived

- compliance_alert

- compliance_score

- received_at

- ctime

- mtime

=cut

__PACKAGE__->table('sneck_status');

__PACKAGE__->add_columns(
	id                  => { data_type => 'bigint',  is_auto_increment => 1, is_nullable => 0 },
	instance_id         => { data_type => 'bigint',  is_nullable       => 0 },
	ok                  => { data_type => 'integer', is_nullable       => 0,            default_value => 0 },
	warning             => { data_type => 'integer', is_nullable       => 0,            default_value => 0 },
	critical            => { data_type => 'integer', is_nullable       => 0,            default_value => 0 },
	unknown             => { data_type => 'integer', is_nullable       => 0,            default_value => 0 },
	errored             => { data_type => 'integer', is_nullable       => 0,            default_value => 0 },
	alert               => { data_type => 'boolean', is_nullable       => 0,            default_value => \'false' },
	compliance_ok       => { data_type => 'integer', is_nullable       => 0,            default_value => 0 },
	compliance_warning  => { data_type => 'integer', is_nullable       => 0,            default_value => 0 },
	compliance_critical => { data_type => 'integer', is_nullable       => 0,            default_value => 0 },
	compliance_unknown  => { data_type => 'integer', is_nullable       => 0,            default_value => 0 },
	compliance_errored  => { data_type => 'integer', is_nullable       => 0,            default_value => 0 },
	compliance_waived   => { data_type => 'integer', is_nullable       => 0,            default_value => 0 },
	compliance_alert    => { data_type => 'boolean', is_nullable       => 0,            default_value => \'false' },
	compliance_score    => { data_type => 'numeric', size              => [ 5, 2 ],     is_nullable   => 1 },
	received_at         => { data_type => 'timestamp with time zone', is_nullable => 0, default_value => \'now()' },
	ctime               => { data_type => 'timestamp with time zone', is_nullable => 0, default_value => \'now()' },
	mtime               => { data_type => 'timestamp with time zone', is_nullable => 0, default_value => \'now()' },
);

__PACKAGE__->set_primary_key('id');

__PACKAGE__->add_unique_constraint( sneck_status_instance_id => ['instance_id'] );

__PACKAGE__->belongs_to( instance => 'Monitoring::Sneck::DangerNoodle::Schema::Result::Instance', 'instance_id' );

1;
