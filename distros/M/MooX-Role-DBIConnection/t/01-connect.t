#!perl

use strict;
use Test2::V0 '-no_srand';

{
package My::Package;
    use Moo;
    with 'MooX::Role::DBIConnection';
}

my $t = My::Package->new(
    dbh => {
        dsn => 'dbi:Sponge:',
    },
);

use Data::Dumper;
ok !defined $t->{dbh}, 'No dbh was created yet'
    or diag Dumper $t;
my $dbh = $t->dbh;
ok defined $t->{dbh}, 'dbh was lazily created';

$t = My::Package->new(
    dbh => {
        dsn => 'dbi:Sponge:',
        eager => 1,
    },
);
ok defined $t->{dbh}, 'dbh was created immediately';

done_testing;
