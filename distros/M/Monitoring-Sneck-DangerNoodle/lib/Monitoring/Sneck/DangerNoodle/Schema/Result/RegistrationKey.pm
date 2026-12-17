package Monitoring::Sneck::DangerNoodle::Schema::Result::RegistrationKey;

use strict;
use warnings;
use English qw(-no_match_vars);
use base 'Monitoring::Sneck::DangerNoodle::Schema::ResultBase';

=head1 NAME

Monitoring::Sneck::DangerNoodle::Schema::Result::RegistrationKey - DBIx::Class result class for a registration key

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 DESCRIPTION

Maps the C<registration_keys> table. See L<Monitoring::Sneck::DangerNoodle> for
what it holds.

=head1 COLUMNS

- id

- key

- description

- slugs

- groups

- instances

- reregister

- remaining

- expire

- ctime

- mtime

=cut

__PACKAGE__->table('registration_keys');

__PACKAGE__->add_columns(
	id          => { data_type => 'bigint',                   is_auto_increment => 1, is_nullable => 0 },
	key         => { data_type => 'text',                     is_nullable       => 0 },
	description => { data_type => 'text',                     is_nullable       => 1 },
	slugs       => { data_type => 'text[]',                   is_nullable       => 0, default_value => \"'{}'" },
	groups      => { data_type => 'text[]',                   is_nullable       => 0, default_value => \"'{}'" },
	instances   => { data_type => 'text[]',                   is_nullable       => 0, default_value => \"'{}'" },
	reregister  => { data_type => 'boolean',                  is_nullable       => 0, default_value => \'false' },
	remaining   => { data_type => 'integer',                  is_nullable       => 1 },
	expire      => { data_type => 'timestamp with time zone', is_nullable       => 1 },
	ctime       => { data_type => 'timestamp with time zone', is_nullable       => 0, default_value => \'now()' },
	mtime       => { data_type => 'timestamp with time zone', is_nullable       => 0, default_value => \'now()' },
);

__PACKAGE__->set_primary_key('id');

__PACKAGE__->add_unique_constraint( registration_keys_key => ['key'] );

1;
