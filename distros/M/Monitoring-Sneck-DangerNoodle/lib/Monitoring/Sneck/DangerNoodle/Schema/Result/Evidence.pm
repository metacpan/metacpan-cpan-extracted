package Monitoring::Sneck::DangerNoodle::Schema::Result::Evidence;

use strict;
use warnings;
use English qw(-no_match_vars);
use base 'Monitoring::Sneck::DangerNoodle::Schema::ResultBase';

=head1 NAME

Monitoring::Sneck::DangerNoodle::Schema::Result::Evidence - DBIx::Class result class for a evidence document

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 DESCRIPTION

Maps the C<evidence> table. See L<Monitoring::Sneck::DangerNoodle::Evidence> for
what it holds.

C<content> is the document gzipped. C<filter> and C<signing> are inflated
from JSON.

=head1 COLUMNS

- id

- format

- label

- sha256

- size

- content

- instance_ids

- instances

- filter

- sections

- since

- signing

- created_by

- ctime

=cut

__PACKAGE__->table('evidence');

__PACKAGE__->add_columns(
	id           => { data_type => 'bigint',                   is_auto_increment => 1, is_nullable => 0 },
	format       => { data_type => 'text',                     is_nullable       => 0 },
	label        => { data_type => 'text',                     is_nullable       => 1 },
	sha256       => { data_type => 'text',                     is_nullable       => 1 },
	size         => { data_type => 'bigint',                   is_nullable       => 1 },
	content      => { data_type => 'bytea',                    is_nullable       => 1 },
	instance_ids => { data_type => 'bigint[]',                 is_nullable       => 0, default_value => \"'{}'" },
	instances    => { data_type => 'text[]',                   is_nullable       => 0, default_value => \"'{}'" },
	filter       => { data_type => 'jsonb',                    is_nullable       => 0, default_value => \"'{}'" },
	sections     => { data_type => 'text[]',                   is_nullable       => 0, default_value => \"'{}'" },
	since        => { data_type => 'timestamp with time zone', is_nullable       => 1 },
	signing      => { data_type => 'jsonb',                    is_nullable       => 0, default_value => \"'[]'" },
	created_by   => { data_type => 'text',                     is_nullable       => 1 },
	ctime        => { data_type => 'timestamp with time zone', is_nullable       => 0, default_value => \'now()' },
);

__PACKAGE__->set_primary_key('id');

__PACKAGE__->json_columns(qw(filter signing));

1;
