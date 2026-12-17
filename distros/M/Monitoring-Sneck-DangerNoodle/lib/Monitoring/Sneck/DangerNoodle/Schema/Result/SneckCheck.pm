package Monitoring::Sneck::DangerNoodle::Schema::Result::SneckCheck;

use strict;
use warnings;
use English qw(-no_match_vars);
use base 'Monitoring::Sneck::DangerNoodle::Schema::ResultBase';

=head1 NAME

Monitoring::Sneck::DangerNoodle::Schema::Result::SneckCheck - DBIx::Class result class for a sneck check result

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 DESCRIPTION

Maps the C<sneck_checks> table. See L<Monitoring::Sneck::DangerNoodle::Sneck> for
what it holds.

=head1 COLUMNS

- id

- instance_id

- name

- state

- exit

- output

- error

- command

- run_time

- present

- removed_at

- first_seen

- last_seen

- ctime

- mtime

=cut

__PACKAGE__->table('sneck_checks');

__PACKAGE__->add_columns(
	id          => { data_type => 'bigint',                   is_auto_increment => 1, is_nullable => 0 },
	instance_id => { data_type => 'bigint',                   is_nullable       => 0 },
	name        => { data_type => 'text',                     is_nullable       => 0 },
	state       => { data_type => 'check_state',              is_nullable       => 0 },
	exit        => { data_type => 'integer',                  is_nullable       => 1 },
	output      => { data_type => 'text',                     is_nullable       => 1 },
	error       => { data_type => 'text',                     is_nullable       => 1 },
	command     => { data_type => 'text',                     is_nullable       => 1 },
	run_time    => { data_type => 'double precision',         is_nullable       => 1 },
	present     => { data_type => 'boolean',                  is_nullable       => 0, default_value => \'true' },
	removed_at  => { data_type => 'timestamp with time zone', is_nullable       => 1 },
	first_seen  => { data_type => 'timestamp with time zone', is_nullable       => 0, default_value => \'now()' },
	last_seen   => { data_type => 'timestamp with time zone', is_nullable       => 0, default_value => \'now()' },
	ctime       => { data_type => 'timestamp with time zone', is_nullable       => 0, default_value => \'now()' },
	mtime       => { data_type => 'timestamp with time zone', is_nullable       => 0, default_value => \'now()' },
);

__PACKAGE__->set_primary_key('id');

__PACKAGE__->add_unique_constraint( sneck_checks_instance_id_name => [ 'instance_id', 'name' ] );

__PACKAGE__->belongs_to( instance => 'Monitoring::Sneck::DangerNoodle::Schema::Result::Instance', 'instance_id' );

1;
