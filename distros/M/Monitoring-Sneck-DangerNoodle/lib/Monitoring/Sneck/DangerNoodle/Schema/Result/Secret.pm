package Monitoring::Sneck::DangerNoodle::Schema::Result::Secret;

use strict;
use warnings;
use English qw(-no_match_vars);
use base 'Monitoring::Sneck::DangerNoodle::Schema::ResultBase';

=head1 NAME

Monitoring::Sneck::DangerNoodle::Schema::Result::Secret - DBIx::Class result class for a secret

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 DESCRIPTION

Maps the C<secrets> table. The value is kept apart in C<secret_values>.
See L<Monitoring::Sneck::DangerNoodle::Secrets> for what it holds.

=head1 COLUMNS

- id

- name

- description

- slugs

- groups

- instances

- value_mtime

- created_by

- ctime

- mtime

=cut

__PACKAGE__->table('secrets');

__PACKAGE__->add_columns(
	id          => { data_type => 'bigint',                   is_auto_increment => 1, is_nullable => 0 },
	name        => { data_type => 'text',                     is_nullable       => 0 },
	description => { data_type => 'text',                     is_nullable       => 1 },
	slugs       => { data_type => 'text[]',                   is_nullable       => 0, default_value => \"'{}'" },
	groups      => { data_type => 'text[]',                   is_nullable       => 0, default_value => \"'{}'" },
	instances   => { data_type => 'text[]',                   is_nullable       => 0, default_value => \"'{}'" },
	value_mtime => { data_type => 'timestamp with time zone', is_nullable       => 0, default_value => \'now()' },
	created_by  => { data_type => 'text',                     is_nullable       => 1 },
	ctime       => { data_type => 'timestamp with time zone', is_nullable       => 0, default_value => \'now()' },
	mtime       => { data_type => 'timestamp with time zone', is_nullable       => 0, default_value => \'now()' },
);

__PACKAGE__->set_primary_key('id');

__PACKAGE__->add_unique_constraint( secrets_name_key => ['name'] );

__PACKAGE__->might_have( secret_value => 'Monitoring::Sneck::DangerNoodle::Schema::Result::SecretValue', 'secret_id' );

1;
