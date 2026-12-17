package Monitoring::Sneck::DangerNoodle::Schema::Result::InventoryAreaSection;

use strict;
use warnings;
use English qw(-no_match_vars);
use base 'Monitoring::Sneck::DangerNoodle::Schema::ResultBase';

=head1 NAME

Monitoring::Sneck::DangerNoodle::Schema::Result::InventoryAreaSection - DBIx::Class result class for the inventory sections of areas from other distros

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 DESCRIPTION

Maps the C<inventory_area_sections> table. See L<Monitoring::Sneck::DangerNoodle::Inventory> for
what it holds.

One row per inventory section of a System::InvAndConf area from another
distro, saying which of its row fields tell rows apart and which
C<inventory find> searches, as the last agent to send it said. It is not
per instance and has no history.

C<key> and C<find> are inflated from JSON to array refs.

=head1 COLUMNS

- id

- section

- area

- key

- find

- first_seen

- last_seen

=cut

__PACKAGE__->table('inventory_area_sections');

__PACKAGE__->add_columns(
	id         => { data_type => 'bigint', is_auto_increment => 1, is_nullable => 0 },
	section    => { data_type => 'text',   is_nullable       => 0 },
	area       => { data_type => 'text',   is_nullable       => 0 },
	key        => { data_type => 'jsonb',  is_nullable       => 0 },
	find       => { data_type => 'jsonb',  is_nullable       => 0, default_value => \q{'[]'} },
	first_seen => {
		data_type     => 'timestamp with time zone',
		is_nullable   => 0,
		default_value => \'now()'
	},
	last_seen => {
		data_type     => 'timestamp with time zone',
		is_nullable   => 0,
		default_value => \'now()'
	},
);

__PACKAGE__->set_primary_key('id');

__PACKAGE__->add_unique_constraint( inventory_area_sections_section_key => ['section'] );

__PACKAGE__->json_columns(qw(key find));

1;
