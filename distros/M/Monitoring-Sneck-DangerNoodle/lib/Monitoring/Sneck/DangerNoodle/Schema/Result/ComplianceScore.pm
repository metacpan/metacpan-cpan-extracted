package Monitoring::Sneck::DangerNoodle::Schema::Result::ComplianceScore;

use strict;
use warnings;
use English qw(-no_match_vars);
use base 'Monitoring::Sneck::DangerNoodle::Schema::ResultBase';

=head1 NAME

Monitoring::Sneck::DangerNoodle::Schema::Result::ComplianceScore - DBIx::Class result class for a compliance score snapshot

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 DESCRIPTION

Maps the C<compliance_scores> table. See L<Monitoring::Sneck::DangerNoodle::Sneck> for
what it holds.

=head1 COLUMNS

- id

- instance_id

- framework

- ok

- warning

- critical

- unknown

- errored

- waived

- score

- time

=cut

__PACKAGE__->table('compliance_scores');

__PACKAGE__->add_columns(
	id          => { data_type => 'bigint',  is_auto_increment => 1, is_nullable => 0 },
	instance_id => { data_type => 'bigint',  is_nullable       => 0 },
	framework   => { data_type => 'text',    is_nullable       => 1 },
	ok          => { data_type => 'integer', is_nullable       => 0 },
	warning     => { data_type => 'integer', is_nullable       => 0 },
	critical    => { data_type => 'integer', is_nullable       => 0 },
	unknown     => { data_type => 'integer', is_nullable       => 0 },
	errored     => { data_type => 'integer', is_nullable       => 0 },
	waived      => { data_type => 'integer', is_nullable       => 0 },
	score       => { data_type => 'numeric',                  size        => [ 5, 2 ], is_nullable   => 1 },
	time        => { data_type => 'timestamp with time zone', is_nullable => 0,        default_value => \'now()' },
);

__PACKAGE__->set_primary_key('id');

__PACKAGE__->belongs_to( instance => 'Monitoring::Sneck::DangerNoodle::Schema::Result::Instance', 'instance_id' );

1;
