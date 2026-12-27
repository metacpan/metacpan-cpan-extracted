use strict;
use warnings;
use Test::More;

use File::Temp qw(tempdir);
use RocksDB::XS;

my $dir = tempdir(CLEANUP => 1);
my $db  = RocksDB::XS->open("$dir/db", options => {create_if_missing => 1});
$db->put("k$_", "v$_") for 1 .. 1000;

is_deeply $db->multi_get([]),                  [],                  'no keys';
is_deeply $db->multi_get([qw(k1 missing k3)]), ['v1', undef, 'v3'], 'order is kept, missing keys are undef';
is_deeply $db->multi_get([qw(k2 k2)]),         [qw(v2 v2)],         'duplicate keys';

my @keys = map {"k$_"} reverse 1 .. 1000;
is_deeply $db->multi_get(\@keys),                    [map {"v$_"} reverse 1 .. 1000], 'many keys';
is_deeply $db->multi_get(['k5'], {fill_cache => 0}), ['v5'],                          'read options';

$db->put('empty', '');
is_deeply $db->multi_get(['empty']), [''], 'empty value is not undef';

eval { $db->multi_get('k1') };
like $@, qr/expects an array reference/, 'not an array';
eval { $db->multi_get(['k1', undef]) };
like $@, qr/key must be defined/, 'undef key';
eval { $db->multi_get(["\x{263a}"]) };
like $@, qr/Wide character/, 'wide character';

done_testing;
