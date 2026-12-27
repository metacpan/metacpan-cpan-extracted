use strict;
use warnings;
use Test::More;

use File::Temp qw(tempdir);
use RocksDB::XS;

my $dir = tempdir(CLEANUP => 1);
my $db  = RocksDB::XS->open("$dir/db", options => {create_if_missing => 1});

subtest 'put, get and delete' => sub {
  is $db->get('missing'), undef, 'missing key';
  $db->put('foo', 'bar');
  is $db->get('foo'), 'bar', 'stored value';
  $db->put('foo', 'baz');
  is $db->get('foo'), 'baz', 'overwritten value';
  $db->delete('foo');
  is $db->get('foo'), undef, 'deleted';
  $db->delete('never-existed');
  pass 'deleting a missing key is fine';
};

subtest 'single_delete' => sub {
  $db->put('once', 'x');
  $db->single_delete('once');
  is $db->get('once'), undef, 'deleted';
};

subtest 'delete_range' => sub {
  $db->put("r$_", $_) for 1 .. 5;
  $db->delete_range('r2', 'r4');
  is_deeply [map { $db->get("r$_") } 1 .. 5], [1, undef, undef, 4, 5], 'range [r2, r4) deleted';
};

subtest 'binary data' => sub {
  my $key   = "\0key\0with\0nul\xff";
  my $value = join '', map {chr} 0 .. 255;
  $db->put($key, $value);
  is $db->get($key), $value, 'all byte values survive';
  $db->put('empty', '');
  is $db->get('empty'), '', 'empty value is not undef';
  $db->put('', 'empty key');
  is $db->get(''), 'empty key', 'empty key works';
};

subtest 'large values' => sub {
  my $big = 'x' x (10 * 1024 * 1024);
  $db->put('big', $big);
  is length $db->get('big'), length $big, '10 MB value';
};

subtest 'numbers and other scalars are stringified' => sub {
  $db->put(42, 3.5);
  is $db->get('42'), '3.5', 'numbers';
};

subtest 'downgradable character strings' => sub {
  my $latin1 = "caf\x{e9}";
  utf8::upgrade(my $upgraded = $latin1);
  $db->put($upgraded, $upgraded);
  is $db->get($latin1), $latin1, 'stored as bytes';
};

subtest 'magical values' => sub {
  my $str = 'xxmagic1yy';
  $db->put(substr($str, 2, 6), substr($str, 0, 2));
  is $db->get('magic1'), 'xx', 'substr() arguments';
  'id=magic1' =~ /id=(\w+)/;
  is $db->get($1), 'xx', 'regex captures';
  require Tie::Scalar;
  tie my $tied, 'Tie::StdScalar';
  $tied = 'magic1';
  is $db->get($tied), 'xx', 'tied scalars';
  $db->put('magic2', 'yy');
  'upper=magic2' =~ /upper=(\w+)/;
  my $it = $db->iterator({iterate_lower_bound => 'magic', iterate_upper_bound => $1});
  my @keys;
  for ($it->seek_to_first; $it->valid; $it->next) { push @keys, $it->key }
  is_deeply \@keys, ['magic1'], 'iterator bounds from captures';
  'nothing' =~ /(missing)?/;
  eval { $db->get($1) };
  like $@, qr/key must be defined/, 'undefined capture';
};

subtest 'invalid input' => sub {
  eval { $db->put("\x{263a}", 'x') };
  like $@, qr/Wide character/, 'wide character key';
  eval { $db->put('k', "\x{263a}") };
  like $@, qr/Wide character/, 'wide character value';
  eval { $db->put(undef, 'x') };
  like $@, qr/key must be defined/, 'undef key';
  eval { $db->put('k', undef) };
  like $@, qr/value must be defined/, 'undef value';
  eval { $db->get(undef) };
  like $@, qr/key must be defined/, 'undef key for get';
  eval { $db->delete_range('a', undef) };
  like $@, qr/limit key must be defined/, 'undef range limit';
};

subtest 'write options' => sub {
  $db->put('synced', 1, {sync        => 1});
  $db->put('nowal',  1, {disable_wal => 1, no_slowdown => 1, low_pri => 0});
  $db->delete('synced', {sync => 1});
  is $db->get('nowal'), 1, 'written';
  eval { $db->put('k', 'v', {sync => 1, snyc => 1}) };
  like $@, qr/unknown write option 'snyc'/, 'typo croaks';
  eval { $db->put('k', 'v', 'sync') };
  like $@, qr/write option must be a hash reference/, 'not a hash';
};

subtest 'read options' => sub {
  $db->put('ro', 'value');
  is $db->get('ro', {fill_cache => 0, verify_checksums => 1, readahead_size => 0}), 'value', 'read with options';
  eval { $db->get('ro', {fil_cache => 0}) };
  like $@, qr/unknown read option 'fil_cache'/, 'typo croaks';
  eval { $db->get('ro', {column_family => $db}) };
  like $@, qr/unknown read option 'column_family'/, 'transaction-only key is rejected';
  eval { $db->get('ro', {readahead_size => -1}) };
  like $@, qr/readahead_size must not be negative/, 'negative readahead croaks';
};

subtest 'key_may_exist' => sub {
  $db->put('exists', 1);
  ok $db->key_may_exist('exists'),                                     'existing key may exist';
  ok defined $db->key_may_exist('surely-not-here', {fill_cache => 0}), 'returns a boolean';
};

subtest 'persistence' => sub {
  $db->put('persist', 'me');
  $db->close;
  ok $db->is_closed, 'closed';
  $db->close;
  pass 'closing twice is fine';
  eval { $db->get('persist') };
  like $@, qr/database is closed/, 'use after close croaks';

  $db = RocksDB::XS->open("$dir/db");
  is $db->get('persist'), 'me', 'value survived reopening';
};

subtest 'subclasses' => sub {
  {

    package MyDB;
    our @ISA = ('RocksDB::XS');
    sub get_or { my ($self, $key, $default) = @_; return $self->get($key) // $default }

    package MyBatch;
    our @ISA = ('RocksDB::XS::WriteBatch');

    package MyWriter;
    our @ISA = ('RocksDB::XS::SstFileWriter');

    package MyBackups;
    our @ISA = ('RocksDB::XS::BackupEngine');
  }
  my $sub = MyDB->open("$dir/subclass", options => {create_if_missing => 1});
  isa_ok $sub, 'MyDB';
  $sub->put('a', 1);
  is $sub->get_or('a', 0), 1, 'inherited methods';
  is $sub->get_or('b', 0), 0, 'subclass methods';
  isa_ok(MyBatch->new,                                               'MyBatch');
  isa_ok(MyBatch->new_from_data(RocksDB::XS::WriteBatch->new->data), 'MyBatch');
  isa_ok(MyWriter->new,                                              'MyWriter');
  isa_ok(MyBackups->open("$dir/subclass-backups"),                   'MyBackups');
  my $batch = MyBatch->new;
  $batch->put('b', 2);
  $sub->write($batch);
  is $sub->get('b'), 2, 'subclassed batch works';
};

subtest 'callers keep their $@' => sub {
  eval { die "mine\n" };
  my $other = RocksDB::XS->open("$dir/fresh", options => {create_if_missing => 1});
  is $@, "mine\n", 'not clobbered by open';
};

subtest 'open arguments' => sub {
  eval { RocksDB::XS->open(undef) };
  like $@, qr/path is required/, 'missing path';
  eval { RocksDB::XS->open("$dir/x", create_if_missing => 1) };
  like $@, qr/unknown open option 'create_if_missing'/, 'RocksDB option outside of options';
  eval { RocksDB::XS->open("$dir/missing") };
  is ref $@,   'RocksDB::XS::Error', 'missing database without create_if_missing';
  is $@->code, 'InvalidArgument',    'right code';
};

subtest 'tied scalar used twice' => sub {
  {

    package Counter;
    sub TIESCALAR { my $n = 0;     return bless \$n }
    sub FETCH     { my $n = shift; return 'tied' . $$n++ }
  }
  tie my $tied, 'Counter';
  $db->put($tied, $tied);
  is $db->get('tied0'), 'tied1', 'key survives reading the value';
};

subtest 'reversed ranges' => sub {
  eval { $db->delete_range('z', 'a') };
  is ref $@ && $@->code, 'InvalidArgument', 'refused';
  ok eval { $db->put('after-range', 1); 1 }, 'database still accepts writes' or diag $@;
  ok eval { $db->delete_range('a',  'a'); 1 }, 'empty range is fine' or diag $@;
  eval    { $db->delete_range('aa', 'a') };
  is ref $@ && $@->code, 'InvalidArgument', 'limit is a prefix of start';

  my $reverse = RocksDB::XS->open("$dir/reverse",
    options => {create_if_missing => 1, comparator => 'rocksdb.ReverseBytewiseComparator'});
  $reverse->put($_, 1) for qw(a b c);
  eval { $reverse->delete_range('a', 'c') };
  is ref $@ && $@->code, 'InvalidArgument', 'refused with reverse order';
  $reverse->delete_range('c', 'a');
  is_deeply $reverse->multi_get([qw(a b c)]), [1, undef, undef], 'deleted in reverse order';
};

subtest 'callers __DIE__ handler' => sub {
  my @died;
  local $SIG{__DIE__} = sub { push @died, @_ };
  RocksDB::XS->open("$dir/handler", options => {create_if_missing => 1});
  is_deeply \@died, [], 'not called for a new database';
};

subtest 'readahead_size' => sub {
  for my $bad ('64k', 0.5) {
    eval { $db->get('a', {readahead_size => $bad}) };
    like $@, qr/readahead_size must be an integer/, "$bad is refused";
  }
};

done_testing;
