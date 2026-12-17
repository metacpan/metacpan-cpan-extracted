package Monitoring::Sneck::DangerNoodle::Schema::Result::ComplianceWaiver;

use strict;
use warnings;
use English qw(-no_match_vars);
use base 'Monitoring::Sneck::DangerNoodle::Schema::ResultBase';

=head1 NAME

Monitoring::Sneck::DangerNoodle::Schema::Result::ComplianceWaiver - DBIx::Class result class for a central compliance waiver

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 DESCRIPTION

Maps the C<compliance_waivers> table. See L<Monitoring::Sneck::DangerNoodle::Sneck> for
what it holds.

=head1 COLUMNS

- id

- description

- ticket_id

- checks

- controls

- framework

- slugs

- groups

- instances

- os

- os_releases

- kernels

- vars

- until

- created_by

- ctime

- mtime

=cut

__PACKAGE__->table('compliance_waivers');

__PACKAGE__->add_columns(
	id          => { data_type => 'bigint',                   is_auto_increment => 1, is_nullable => 0 },
	description => { data_type => 'text',                     is_nullable       => 0 },
	ticket_id   => { data_type => 'text',                     is_nullable       => 1 },
	checks      => { data_type => 'text[]',                   is_nullable       => 0, default_value => \"'{}'" },
	controls    => { data_type => 'text[]',                   is_nullable       => 0, default_value => \"'{}'" },
	framework   => { data_type => 'text',                     is_nullable       => 1 },
	slugs       => { data_type => 'text[]',                   is_nullable       => 0, default_value => \"'{}'" },
	groups      => { data_type => 'text[]',                   is_nullable       => 0, default_value => \"'{}'" },
	instances   => { data_type => 'text[]',                   is_nullable       => 0, default_value => \"'{}'" },
	os          => { data_type => 'text[]',                   is_nullable       => 0, default_value => \"'{}'" },
	os_releases => { data_type => 'text[]',                   is_nullable       => 0, default_value => \"'{}'" },
	kernels     => { data_type => 'text[]',                   is_nullable       => 0, default_value => \"'{}'" },
	vars        => { data_type => 'jsonb',                    is_nullable       => 0, default_value => \"'{}'" },
	until       => { data_type => 'timestamp with time zone', is_nullable       => 0 },
	created_by  => { data_type => 'text',                     is_nullable       => 1 },
	ctime       => { data_type => 'timestamp with time zone', is_nullable       => 0, default_value => \'now()' },
	mtime       => { data_type => 'timestamp with time zone', is_nullable       => 0, default_value => \'now()' },
);

__PACKAGE__->set_primary_key('id');

__PACKAGE__->has_many( results => 'Monitoring::Sneck::DangerNoodle::Schema::Result::ComplianceResult', 'waiver_id' );

__PACKAGE__->json_columns('vars');

1;
