package Monitoring::Sneck::DangerNoodle::Schema::Result::InventoryAreaRow;

use strict;
use warnings;
use English qw(-no_match_vars);
use base 'Monitoring::Sneck::DangerNoodle::Schema::ResultBase';

=head1 NAME

Monitoring::Sneck::DangerNoodle::Schema::Result::InventoryAreaRow - DBIx::Class result class for the inventory rows of areas from other distros

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 DESCRIPTION

Maps the C<inventory_area_rows> table. See L<Monitoring::Sneck::DangerNoodle::Inventory> for
what it holds.

One row per row of a inventory section of a System::InvAndConf area
from another distro, held whole as JSON in C<data>.

C<data> is inflated from JSON to a hash ref.

=head1 COLUMNS

- id

- instance_id

- key

- area

- section

- data

- present

- removed_at

- first_seen

- last_seen

- ctime

- mtime

=cut

__PACKAGE__->table('inventory_area_rows');

__PACKAGE__->add_columns(
	id          => { data_type => 'bigint',  is_auto_increment => 1, is_nullable => 0 },
	instance_id => { data_type => 'bigint',  is_nullable       => 0 },
	key         => { data_type => 'text',    is_nullable       => 0 },
	area        => { data_type => 'text',    is_nullable       => 0 },
	section     => { data_type => 'text',    is_nullable       => 0 },
	data        => { data_type => 'jsonb',   is_nullable       => 0 },
	present     => { data_type => 'boolean', is_nullable       => 0, default_value => \'true' },
	removed_at  => { data_type => 'timestamp with time zone', is_nullable => 1 },
	first_seen  => {
		data_type     => 'timestamp with time zone',
		is_nullable   => 0,
		default_value => \'now()'
	},
	last_seen => {
		data_type     => 'timestamp with time zone',
		is_nullable   => 0,
		default_value => \'now()'
	},
	ctime => {
		data_type     => 'timestamp with time zone',
		is_nullable   => 0,
		default_value => \'now()'
	},
	mtime => {
		data_type     => 'timestamp with time zone',
		is_nullable   => 0,
		default_value => \'now()'
	},
);

__PACKAGE__->set_primary_key('id');

__PACKAGE__->add_unique_constraint( inventory_area_rows_instance_id_key => [ 'instance_id', 'key' ] );

__PACKAGE__->json_columns('data');

__PACKAGE__->belongs_to(
	instance => 'Monitoring::Sneck::DangerNoodle::Schema::Result::Instance',
	'instance_id'
);

1;
