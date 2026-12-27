use strict;
use warnings;
use Config;
use Test::More;

BEGIN {
  plan skip_all => 'Perl was built without ithreads' unless $Config{useithreads};
  plan skip_all => 'threads.pm is not available'     unless eval { require threads; 1 };
}

use File::Temp qw(tempdir);
use RocksDB::XS;
use Scalar::Util qw(blessed);

my $dir = tempdir(CLEANUP => 1);
my $db  = RocksDB::XS->open("$dir/db", options => {create_if_missing => 1});
$db->put('a', 1);
my $it = $db->iterator;

my $result = threads->create(sub {
  my @seen;
  for my $case ([$db, "is_closed"], [$it, "valid"]) {
    my ($obj, $method) = @$case;
    push @seen, (blessed $obj ? "blessed" : "unblessed") . "/" . (eval { $obj->$method; 1 } ? "usable" : "unusable");
  }
  my $own = RocksDB::XS->open("$dir/thread", options => {create_if_missing => 1});
  $own->put('t', 'thread');
  push @seen, $own->get('t');
  return join ',', @seen;
})->join;

is $result,       'unblessed/unusable,unblessed/unusable,thread', 'handles are not cloned, threads open their own';
is $db->get('a'), 1,                                              'parent handle still works';
$it->seek_to_first;
is $it->key, 'a', 'parent iterator still works';

done_testing;
