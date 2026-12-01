package DBIx::QuickORM::Test::SQLite;
use strict;
use warnings;

use DBI;
use DBIx::QuickORM::Dialect;
use Test2::Tools::Basic qw/skip_all/;

=pod

=encoding UTF-8

=head1 NAME

DBIx::QuickORM::Test::SQLite - Skip a test when the SQLite library is too old for QuickORM.

=head1 DESCRIPTION

Tests that open an SQLite database of their own, outside the database sets,
use this so they skip, instead of dying, where DBD::SQLite links an SQLite
library older than QuickORM supports.

=head1 SYNOPSIS

    use Test2::V0;
    use lib 't/lib';
    use DBIx::QuickORM::Test::SQLite;    # skip_all when the library is too old

    # Or skip one part only:
    if (my $why = DBIx::QuickORM::Test::SQLite::too_old()) { note "skipped: $why" }

=head1 FUNCTIONS

=over 4

=item $why = DBIx::QuickORM::Test::SQLite::too_old()

Why QuickORM cannot use this SQLite library, or undef.

=back

=cut

sub too_old {
    my $dbh = DBI->connect('dbi:SQLite::memory:', '', '', {RaiseError => 1});
    return DBIx::QuickORM::Dialect->for_dbh($dbh)->unsupported;
}

sub import {
    my $why = too_old() or return;
    skip_all $why;
}

1;
