package DBIx::QuickORM::Test::Type::Neither;
use strict;
use warnings;

=pod

=encoding UTF-8

=head1 NAME

DBIx::QuickORM::Test::Type::Neither - A type class for tests.

=head1 DESCRIPTION

Has no C<claims> and no C<patterns>.

=cut

use Role::Tiny::With qw/with/;
with 'DBIx::QuickORM::Role::Type';

sub inflate { $_[1] }
sub deflate { $_[1] }

1;
