use strict;
use warnings;
use Test::More;
use PDL::LiteF;
use PDL::IO::DuckDB qw(duckdb_connect);

my $db = duckdb_connect(':memory:');
$db->exec('CREATE TABLE items (label VARCHAR, qty INTEGER, price DOUBLE)');
$db->exec("INSERT INTO items VALUES ('a', 2, 1.5), ('b', 4, 10.0)");

my $sql  = 'SELECT label, qty, price FROM items ORDER BY label';
my $cols = $db->query_pdl($sql);

for my $col (qw(qty price)) {
    my $hdr = $cols->{$col}->hdr;
    is(ref($hdr), 'HASH', "query_pdl $col has ->hdr hashref");
    is($hdr->{name}, $col, "query_pdl $col ->hdr->{name}");
    is($hdr->{format}, 'duckdb', "query_pdl $col ->hdr->{format} is 'duckdb'");
    is($hdr->{meta}{sql}, $sql, "query_pdl $col ->hdr->{meta}{sql}");
}

done_testing();
