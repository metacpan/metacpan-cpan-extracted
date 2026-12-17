package Monitoring::Sneck::DangerNoodle::Schema::Result::SecretValue;

use strict;
use warnings;
use English qw(-no_match_vars);
use base 'Monitoring::Sneck::DangerNoodle::Schema::ResultBase';

=head1 NAME

Monitoring::Sneck::DangerNoodle::Schema::Result::SecretValue - DBIx::Class result class for the encrypted value of a secret

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 DESCRIPTION

Maps the C<secret_values> table, which has no history. C<value> is
encrypted. See L<Monitoring::Sneck::DangerNoodle::Secrets>.

=head1 COLUMNS

- secret_id

- value

=cut

__PACKAGE__->table('secret_values');

__PACKAGE__->add_columns(
	secret_id => { data_type => 'bigint', is_nullable => 0 },
	value     => { data_type => 'text',   is_nullable => 0 },
);

__PACKAGE__->set_primary_key('secret_id');

__PACKAGE__->belongs_to( secret => 'Monitoring::Sneck::DangerNoodle::Schema::Result::Secret', 'secret_id' );

1;
