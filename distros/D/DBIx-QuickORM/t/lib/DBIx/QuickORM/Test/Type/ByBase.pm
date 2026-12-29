package DBIx::QuickORM::Test::Type::ByBase;
use strict;
use warnings;

=pod

=encoding UTF-8

=head1 NAME

DBIx::QuickORM::Test::Type::ByBase - A type class for tests.

=head1 DESCRIPTION

Takes integer and varchar fields by column type. Keys by the value as given.

=cut

sub type_info           { {claims => [qw/integer int varchar/]} }
sub canonical_key_value { $_[1] }

1;
