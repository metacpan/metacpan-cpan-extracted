package Monitoring::Sneck::DangerNoodle::Schema::Result::InventoryTable;

use strict;
use warnings;
use English qw(-no_match_vars);
use base 'Monitoring::Sneck::DangerNoodle::Schema::ResultBase';

=head1 NAME

Monitoring::Sneck::DangerNoodle::Schema::Result::InventoryTable - DBIx::Class result class for the area sections with a table of their own

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 DESCRIPTION

Maps the C<inventory_tables> table. See
L<Monitoring::Sneck::DangerNoodle::Inventory/AREAS>.

One row per area section given a table of its own by C<inventory
tables --create>, with the definition it was made or last updated from,
which every process builds the section's result classes from. It has no
history.

C<definition> is inflated from JSON to a hash ref.

=head1 COLUMNS

- id

- section

- area

- table_name

- definition

- definition_sha256

- area_version

- created

- updated

=cut

__PACKAGE__->table('inventory_tables');

__PACKAGE__->add_columns(
	id                => { data_type => 'bigint', is_auto_increment => 1, is_nullable => 0 },
	section           => { data_type => 'text',   is_nullable       => 0 },
	area              => { data_type => 'text',   is_nullable       => 0 },
	table_name        => { data_type => 'text',   is_nullable       => 0 },
	definition        => { data_type => 'jsonb',  is_nullable       => 0 },
	definition_sha256 => { data_type => 'text',   is_nullable       => 0 },
	area_version      => { data_type => 'text',   is_nullable       => 1 },
	created           => { data_type => 'timestamp with time zone', is_nullable => 0, default_value => \'now()' },
	updated           => { data_type => 'timestamp with time zone', is_nullable => 0, default_value => \'now()' },
);

__PACKAGE__->set_primary_key('id');

__PACKAGE__->add_unique_constraint( inventory_tables_section_key    => ['section'] );
__PACKAGE__->add_unique_constraint( inventory_tables_table_name_key => ['table_name'] );

__PACKAGE__->json_columns('definition');

1;
