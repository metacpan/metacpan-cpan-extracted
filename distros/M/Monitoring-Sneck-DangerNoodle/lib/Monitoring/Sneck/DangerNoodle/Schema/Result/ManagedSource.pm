package Monitoring::Sneck::DangerNoodle::Schema::Result::ManagedSource;

use strict;
use warnings;
use English qw(-no_match_vars);
use base 'Monitoring::Sneck::DangerNoodle::Schema::ResultBase';

=head1 NAME

Monitoring::Sneck::DangerNoodle::Schema::Result::ManagedSource - DBIx::Class result class for a static file or template synced from files_dir

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 DESCRIPTION

Maps the C<managed_sources> table. See
L<Monitoring::Sneck::DangerNoodle::ManagedFiles>.

=head1 COLUMNS

- id

- kind :: C<file> or C<template>.

- path :: Its path under its dir in files_dir.

- content :: The bytes.

- sha256

- size

- ctime

- mtime

=cut

__PACKAGE__->table('managed_sources');

__PACKAGE__->add_columns(
	id      => { data_type => 'bigint', is_auto_increment => 1, is_nullable => 0 },
	kind    => { data_type => 'text',   is_nullable       => 0 },
	path    => { data_type => 'text',   is_nullable       => 0 },
	content => { data_type => 'bytea',  is_nullable       => 0 },
	sha256  => { data_type => 'text',   is_nullable       => 0 },
	size    => { data_type => 'bigint', is_nullable       => 0 },
	ctime   => {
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

__PACKAGE__->add_unique_constraint( managed_sources_kind_path_key => [ 'kind', 'path' ] );

1;
