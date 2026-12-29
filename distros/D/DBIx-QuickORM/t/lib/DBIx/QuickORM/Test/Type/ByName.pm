package DBIx::QuickORM::Test::Type::ByName;
use strict;
use warnings;

=pod

=encoding UTF-8

=head1 NAME

DBIx::QuickORM::Test::Type::ByName - A type class for tests.

=head1 DESCRIPTION

Takes string fields whose names end in C<_ref>.

=cut

sub type_info { {db_types => ['varchar'], patterns => [qr/_ref$/]} }

1;
