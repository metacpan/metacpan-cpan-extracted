package Monitoring::Sneck::DangerNoodle::Schema::Result::ACL;

use strict;
use warnings;
use English qw(-no_match_vars);
use base 'Monitoring::Sneck::DangerNoodle::Schema::ResultBase';

=head1 NAME

Monitoring::Sneck::DangerNoodle::Schema::Result::ACL - DBIx::Class result class for an ACL entry

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 DESCRIPTION

Maps the C<acl> table. See L<Monitoring::Sneck::DangerNoodle> for
what it holds.

=head1 COLUMNS

- id

- permission

- slugs

- groups

- instances

- nss_groups

- nss_users

- description

- ctime

- mtime

=cut

__PACKAGE__->table('acl');

__PACKAGE__->add_columns(
	id          => { data_type => 'bigint', is_auto_increment => 1, is_nullable => 0 },
	permission  => { data_type => 'text',   is_nullable       => 0 },
	slugs       => { data_type => 'text[]', is_nullable       => 0, default_value => \"'{}'" },
	groups      => { data_type => 'text[]', is_nullable       => 0, default_value => \"'{}'" },
	instances   => { data_type => 'text[]', is_nullable       => 0, default_value => \"'{}'" },
	nss_groups  => { data_type => 'text[]', is_nullable       => 0, default_value => \"'{}'" },
	nss_users   => { data_type => 'text[]', is_nullable       => 0, default_value => \"'{}'" },
	description => { data_type => 'text',   is_nullable       => 1 },
	ctime       => { data_type => 'timestamp with time zone', is_nullable => 0, default_value => \'now()' },
	mtime       => { data_type => 'timestamp with time zone', is_nullable => 0, default_value => \'now()' },
);

__PACKAGE__->set_primary_key('id');

1;
