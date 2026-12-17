package Monitoring::Sneck::DangerNoodle::Schema::Result::Group;

use strict;
use warnings;
use English qw(-no_match_vars);
use base 'Monitoring::Sneck::DangerNoodle::Schema::ResultBase';

=head1 NAME

Monitoring::Sneck::DangerNoodle::Schema::Result::Group - DBIx::Class result class for a group

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 DESCRIPTION

Maps the C<groups> table. See L<Monitoring::Sneck::DangerNoodle> for
what it holds.

=head1 COLUMNS

- id

- name

- description

- ctime

- mtime

=cut

__PACKAGE__->table('groups');

__PACKAGE__->add_columns(
	id          => { data_type => 'bigint',                   is_auto_increment => 1, is_nullable => 0 },
	name        => { data_type => 'text',                     is_nullable       => 0 },
	description => { data_type => 'text',                     is_nullable       => 1 },
	ctime       => { data_type => 'timestamp with time zone', is_nullable       => 0, default_value => \'now()' },
	mtime       => { data_type => 'timestamp with time zone', is_nullable       => 0, default_value => \'now()' },
);

__PACKAGE__->set_primary_key('id');

__PACKAGE__->add_unique_constraint( groups_name => ['name'] );

__PACKAGE__->has_many( instances => 'Monitoring::Sneck::DangerNoodle::Schema::Result::Instance', 'group_id' );

1;
