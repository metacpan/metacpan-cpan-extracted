package Monitoring::Sneck::DangerNoodle::Schema::Result::AgentBuild;

use strict;
use warnings;
use English qw(-no_match_vars);
use base 'Monitoring::Sneck::DangerNoodle::Schema::ResultBase';

=head1 NAME

Monitoring::Sneck::DangerNoodle::Schema::Result::AgentBuild - DBIx::Class result class for a fatpacked agent build

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 DESCRIPTION

Maps the C<agent_builds> table. See
L<Monitoring::Sneck::DangerNoodle::AgentBuilds> for what it holds.

C<host_needs> and C<not_core_at_min> are inflated from JSON.

=head1 COLUMNS

- id

- state

- sha256

- bytes

- agent_version

- invandconf_version

- perl_version

- min_perl

- packed

- host_needs

- not_core_at_min

- error

- note

- created_by

- ctime

- done_at

=cut

__PACKAGE__->table('agent_builds');

__PACKAGE__->add_columns(
	id                 => { data_type => 'bigint',  is_auto_increment => 1, is_nullable   => 0 },
	state              => { data_type => 'text',    is_nullable       => 0, default_value => 'building' },
	sha256             => { data_type => 'text',    is_nullable       => 1 },
	bytes              => { data_type => 'bigint',  is_nullable       => 1 },
	agent_version      => { data_type => 'text',    is_nullable       => 1 },
	invandconf_version => { data_type => 'text',    is_nullable       => 1 },
	perl_version       => { data_type => 'text',    is_nullable       => 1 },
	min_perl           => { data_type => 'text',    is_nullable       => 1 },
	packed             => { data_type => 'integer', is_nullable       => 1 },
	host_needs         => { data_type => 'jsonb',   is_nullable       => 0, default_value => \"'[]'" },
	not_core_at_min    => { data_type => 'jsonb',   is_nullable       => 0, default_value => \"'[]'" },
	error              => { data_type => 'text',    is_nullable       => 1 },
	note               => { data_type => 'text',    is_nullable       => 1 },
	created_by         => { data_type => 'text',    is_nullable       => 1 },
	ctime              => { data_type => 'timestamp with time zone', is_nullable => 0, default_value => \'now()' },
	done_at            => { data_type => 'timestamp with time zone', is_nullable => 1 },
);

__PACKAGE__->set_primary_key('id');

__PACKAGE__->json_columns(qw(host_needs not_core_at_min));

1;
