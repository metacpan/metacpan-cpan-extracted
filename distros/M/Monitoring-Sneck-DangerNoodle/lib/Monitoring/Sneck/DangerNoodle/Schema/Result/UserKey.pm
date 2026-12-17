package Monitoring::Sneck::DangerNoodle::Schema::Result::UserKey;

use strict;
use warnings;
use English qw(-no_match_vars);
use base 'Monitoring::Sneck::DangerNoodle::Schema::ResultBase';

=head1 NAME

Monitoring::Sneck::DangerNoodle::Schema::Result::UserKey - DBIx::Class result class for a user's SSH key

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 DESCRIPTION

Maps the C<user_keys> table. See
L<Monitoring::Sneck::DangerNoodle::Keys> for what it holds.

=head1 COLUMNS

- id

- user_name

- public_key

- fingerprint

- key_type

- bits

- comment

- valid_before

- added_by

- ctime

- mtime

=cut

__PACKAGE__->table('user_keys');
__PACKAGE__->add_columns(
	id           => { data_type => 'bigint',                   is_auto_increment => 1, is_nullable => 0 },
	user_name    => { data_type => 'text',                     is_nullable       => 0 },
	public_key   => { data_type => 'text',                     is_nullable       => 0 },
	fingerprint  => { data_type => 'text',                     is_nullable       => 0 },
	key_type     => { data_type => 'text',                     is_nullable       => 0 },
	bits         => { data_type => 'integer',                  is_nullable       => 0 },
	comment      => { data_type => 'text',                     is_nullable       => 1 },
	valid_before => { data_type => 'timestamp with time zone', is_nullable       => 1 },
	added_by     => { data_type => 'text',                     is_nullable       => 1 },
	ctime        => { data_type => 'timestamp with time zone', is_nullable       => 0, default_value => \'now()' },
	mtime        => { data_type => 'timestamp with time zone', is_nullable       => 0, default_value => \'now()' },
);
__PACKAGE__->set_primary_key('id');
__PACKAGE__->add_unique_constraint( user_keys_fingerprint_key => ['fingerprint'] );

1;
