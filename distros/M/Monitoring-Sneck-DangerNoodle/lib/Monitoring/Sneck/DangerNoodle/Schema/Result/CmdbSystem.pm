package Monitoring::Sneck::DangerNoodle::Schema::Result::CmdbSystem;

use strict;
use warnings;
use English qw(-no_match_vars);
use base 'Monitoring::Sneck::DangerNoodle::Schema::ResultBase';

=head1 NAME

Monitoring::Sneck::DangerNoodle::Schema::Result::CmdbSystem - DBIx::Class result class for a system from the CMDB

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 DESCRIPTION

Maps the C<cmdb_systems> table. See L<Monitoring::Sneck::DangerNoodle::CMDB>
for what it holds.

=head1 COLUMNS

- id

- full_name :: C<$slug:$group:$instance>, from its vars.

- instance_id :: The instance with that full name, or null if none.

- match_note :: Why it is unmatched.

- vars

- json, yaml, toml, shell :: The files the generator made, the bytes it
wrote, handed out as is. bytea.

- revision :: The SHA256 of C<json>, as hex, set at sync, or null if it
has no JSON. See L<Monitoring::Sneck::DangerNoodle::CMDB/CMDB PUSH>.

- ctime

- mtime

=cut

__PACKAGE__->table('cmdb_systems');

__PACKAGE__->add_columns(
	id          => { data_type => 'bigint', is_auto_increment => 1, is_nullable => 0 },
	full_name   => { data_type => 'text',   is_nullable       => 0 },
	instance_id => { data_type => 'bigint', is_nullable       => 1 },
	match_note  => { data_type => 'text',   is_nullable       => 1 },
	vars        => { data_type => 'jsonb',  is_nullable       => 0, default_value => \"'{}'" },
	json        => { data_type => 'bytea',  is_nullable       => 1 },
	yaml        => { data_type => 'bytea',  is_nullable       => 1 },
	toml        => { data_type => 'bytea',  is_nullable       => 1 },
	shell       => { data_type => 'bytea',  is_nullable       => 1 },
	revision    => { data_type => 'text',   is_nullable       => 1 },
	ctime      => { data_type => 'timestamp with time zone', is_nullable => 0, default_value => \'now()' },
	mtime       => { data_type => 'timestamp with time zone', is_nullable => 0, default_value => \'now()' },
);

__PACKAGE__->set_primary_key('id');

__PACKAGE__->add_unique_constraint( cmdb_systems_full_name_key   => ['full_name'] );
__PACKAGE__->add_unique_constraint( cmdb_systems_instance_id_key => ['instance_id'] );

__PACKAGE__->json_columns('vars');

__PACKAGE__->belongs_to(
	instance => 'Monitoring::Sneck::DangerNoodle::Schema::Result::Instance',
	'instance_id', { join_type => 'left' }
);

1;
