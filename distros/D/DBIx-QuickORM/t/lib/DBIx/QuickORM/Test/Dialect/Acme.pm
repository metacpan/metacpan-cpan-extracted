package DBIx::QuickORM::Test::Dialect::Acme;
use strict;
use warnings;

use parent 'DBIx::QuickORM::Dialect::SQLite';
use DBIx::QuickORM::Registry::Dialect;

=pod

=encoding UTF-8

=head1 NAME

DBIx::QuickORM::Test::Dialect::Acme - A SQLite dialect with a dialect key of its own.

=head1 DESCRIPTION

Registers the dialect key C<acme>. Tests load
it only by passing its class name as C<dialect>.

=cut

sub name         { 'Acme' }
sub db_type_keys { ('acme', 'any') }

DBIx::QuickORM::Registry::Dialect->register();

1;
