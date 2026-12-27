use strict;
use warnings;
use Test::More;

use File::Temp qw(tempdir);
use IO::Select;
use RocksDB::XS;
use Time::HiRes qw(time);

my $dir = tempdir(CLEANUP => 1);

for my $kind (qw(optimistic pessimistic)) {
  subtest "$kind transactions" => sub {
    my $db = RocksDB::XS->open(
      "$dir/$kind",
      options         => {create_if_missing => 1, create_missing_column_families => 1, merge_operator => 'uint64add'},
      column_families => {other             => {merge_operator => 'uint64add'}},
      transactions    => $kind
    );
    my $other = $db->column_family('other');

    # Plain writes still work on a transaction database
    $db->put('a', 1);
    $db->merge('n', pack('Q<', 1));
    my $batch = RocksDB::XS::WriteBatch->new;
    $batch->put('batched', 1);
    $db->write($batch);
    $db->delete('batched');
    is $db->get('a'), 1, 'plain writes';

    my $txn = $db->begin_transaction;
    $txn->put('a', 2);
    $txn->put('b', 3);
    $txn->delete('n');
    $txn->put('x', 'y', {column_family => $other});
    $txn->merge('m', pack('Q<', 4), {column_family => $other});
    is $txn->get('a'),                            2,   'transaction sees its own writes';
    is $db->get('a'),                             1,   'others do not';
    is $txn->get('x', {column_family => $other}), 'y', 'column family';

    my $it = $txn->iterator;
    my @keys;
    for ($it->seek_to_first; $it->valid; $it->next) { push @keys, $it->key }
    is_deeply \@keys, [qw(a b)], 'iterator includes pending writes';
    eval { $txn->commit };
    like $@, qr/cannot commit transaction, 1 iterator\(s\) still use it/, 'iterators must go first';
    undef $it;

    $txn->commit;
    is $db->get('a'),                  2,     'committed';
    is $db->get('n'),                  undef, 'delete committed';
    is unpack('Q<', $other->get('m')), 4,     'merge committed';
    eval { $txn->put('c', 1) };
    like $@, qr/already been committed or rolled back/, 'finished transaction';
    eval { $txn->commit };
    like $@, qr/already been committed or rolled back/, 'commit twice';

    my $rollback = $db->begin_transaction({sync => 1});
    $rollback->put('a', 'nope');
    $rollback->rollback;
    is $db->get('a'), 2, 'rolled back';

    my $save = $db->begin_transaction;
    $save->put('s1', 1);
    $save->set_savepoint;
    $save->put('s2', 2);
    my $save_it = $save->iterator;
    $save_it->seek_to_first;
    eval { $save->rollback_to_savepoint };
    like $@, qr/cannot roll back to savepoint, 1 iterator\(s\) still use it/, 'savepoint with live iterator';
    undef $save_it;
    $save->rollback_to_savepoint;
    eval { $save->rollback_to_savepoint };
    is $@->code, 'NotFound', 'no savepoint left';
    $save->commit;
    is_deeply $db->multi_get([qw(s1 s2)]), [1, undef], 'savepoint';

    my $dropped = $db->begin_transaction;
    $dropped->put('dropped', 1);
    undef $dropped;
    is $db->get('dropped'), undef, 'destroyed transactions are rolled back';

    my $snap = $db->snapshot;
    $db->put('a', 5);
    my $reader = $db->begin_transaction;
    is $reader->get('a', {snapshot => $snap}), 2, 'read options';
    eval { $reader->iterator({snapshot => $snap, tailing => 1}) };
    like $@, qr/tailing iterators do not support snapshots/, 'snapshot would be ignored';
    undef $reader;
    undef $snap;

    eval { $db->begin_transaction({lockk_timeout => 1}) };
    like $@, qr/unknown transaction option 'lockk_timeout'/, 'unknown option';
    eval { $db->begin_transaction->get('a', {colum_family => $other}) };
    like $@, qr/unknown read option 'colum_family'/, 'unknown read option';
    eval { $db->begin_transaction->put('a', 1, {sync => 1}) };
    like $@, qr/unknown option 'sync'/, 'write options belong to begin_transaction';
    eval { $db->begin_transaction->get('a', {exclusive => 1}) };
    like $@, qr/exclusive only applies to get_for_update/, 'exclusive with get';
    eval { $db->begin_transaction->iterator({exclusive => 0}) };
    like $@, qr/exclusive only applies to get_for_update/, 'exclusive with iterator';

    # Range deletions would defeat conflict detection
    eval { $db->delete_range('a', 'b') };
    like $@, qr/delete_range is not supported with transactions/, 'delete_range';
    eval { $db->ingest(['x.sst']) };
    like $@, qr/ingest is not supported with transactions/, 'ingest';
    my $ranges = RocksDB::XS::WriteBatch->new;
    $ranges->put('in-range-batch', 1);
    $ranges->delete_range('a', 'b');
    eval { $db->write($ranges) };
    isa_ok $@, 'RocksDB::XS::Error', 'batch with a range deletion';
    like $@->code, qr/^(?:NotSupported|InvalidArgument)$/, 'refused by RocksDB';
    is $db->get('in-range-batch'), undef, 'nothing from the batch was written';
  };
}

subtest 'optimistic conflict' => sub {
  my $db = RocksDB::XS->open("$dir/oconflict", options => {create_if_missing => 1}, transactions => 'optimistic');
  $db->put('counter', 1);
  my $txn   = $db->begin_transaction({set_snapshot => 1});
  my $value = $txn->get_for_update('counter');
  $db->put('counter', 10);    # someone else
  $txn->put('counter', $value + 1);
  eval { $txn->commit };
  isa_ok $@, 'RocksDB::XS::Error';
  is $@->code, 'Busy', 'conflict detected at commit';
  $txn->rollback;
  is $db->get('counter'), 10, 'other write wins';

  eval { $db->begin_transaction({lock_timeout => 10}) };
  like $@, qr/only apply to pessimistic transactions/, 'pessimistic options';
};

subtest 'flush during a transaction on a new column family' => sub {
  my $db = RocksDB::XS->open("$dir/oflush", options => {create_if_missing => 1}, transactions => 'optimistic');
  my $cf = $db->create_column_family('later');
  $cf->put('k', 1);
  my $txn = $db->begin_transaction;
  $txn->get_for_update('k', {column_family => $cf});
  $txn->put('k', 2, {column_family => $cf});
  $cf->put('other', 1);
  $cf->flush;
  ok eval { $txn->commit; 1 }, 'commit can still check for conflicts' or diag $@;
  is $cf->get('k'), 2, 'committed';
};

subtest 'dropping a column family under a transaction iterator' => sub {
  my $db = RocksDB::XS->open("$dir/odrop", options => {create_if_missing => 1}, transactions => 'optimistic');
  my $cf = $db->create_column_family('x', {merge_operator => 'stringappend'});
  $cf->put('k', 'a');
  my $txn = $db->begin_transaction;
  $txn->merge('k', 'b', {column_family => $cf});
  my $it = $txn->iterator({column_family => $cf});
  eval { $db->drop_column_family($cf) };
  like $@, qr/cannot drop column family, 1 transaction iterator\(s\) still use the database/, 'refused';
  $it->seek_to_first;
  is $it->value, 'a,b', 'iterator still works with the pending merge';
  undef $it;
  $db->drop_column_family($cf);
  $txn->rollback;
  undef $txn;
  $db->close;
};

subtest 'dropping a column family frees disk space' => sub {
  my $db = RocksDB::XS->open("$dir/ospace", options => {create_if_missing => 1}, transactions => 'optimistic');
  my $cf = $db->create_column_family('day1');
  $cf->put("k$_", 'x' x 100) for 1 .. 100;
  $cf->flush;
  my @files = glob "$dir/ospace/*.sst";
  is scalar @files, 1, 'one table file';
  $db->drop_column_family($cf);
  $db->put('a', 1);
  $db->flush;
  ok !(grep {-e} @files), 'deleted without closing the database';
};

subtest 'finished transactions do not keep the database open' => sub {
  for my $finish (qw(commit rollback)) {
    my $db
      = RocksDB::XS->open("$dir/finish-$finish", options => {create_if_missing => 1}, transactions => 'pessimistic');
    my $txn = $db->begin_transaction;
    $txn->put('a', 1);
    $txn->$finish;
    $db->close;
    ok $db->is_closed, "closed after $finish";
    undef $db;
    eval { $txn->put('b', 2) };
    like $@, qr/already been committed or rolled back/, "$finish: still unusable after the database is gone";
    eval { $txn->commit };
    like $@, qr/already been committed or rolled back/, "$finish: cannot finish twice";
    undef $txn;
  }
};

subtest 'pessimistic conflict' => sub {
  my $db = RocksDB::XS->open(
    "$dir/pconflict",
    options                => {create_if_missing => 1},
    transactions           => 'pessimistic',
    transaction_db_options => {transaction_lock_timeout => 10, default_lock_timeout => 10, num_stripes => 4}
  );
  $db->put('counter', 1);
  my $first = $db->begin_transaction;
  is $first->get_for_update('counter'), 1, 'locked';
  my $second = $db->begin_transaction({lock_timeout => 10, deadlock_detect => 1, expiration => -1});
  eval { $second->get_for_update('counter') };
  isa_ok $@, 'RocksDB::XS::Error';
  is $@->code, 'TimedOut', 'lock timeout';

  eval { $db->put('counter', 3) };
  is $@->code, 'TimedOut', 'plain writes respect locks too';
  $first->put('counter', 2);
  $first->commit;
  is $db->get('counter'),                                                   2, 'committed';
  is $second->get_for_update('counter', {exclusive => 0, fill_cache => 1}), 2, 'retry after the lock is released';
  $second->rollback;

  for my $unsupported (sub { $db->single_delete('a') }, sub { $db->drop_column_family($db->create_column_family('x')) })
  {
    eval { $unsupported->() };
    like $@, qr/not supported with pessimistic transactions/, 'unsupported operation';
  }

  my $batch = RocksDB::XS::WriteBatch->new;
  $batch->single_delete('counter');
  eval { $db->write($batch) };
  like $@, qr/single_delete is not supported with pessimistic transactions/, 'batch would ignore locks';
  is $db->get('counter'), 2, 'not deleted';
};

subtest 'transaction_db_options reach RocksDB' => sub {
  my $db = RocksDB::XS->open(
    "$dir/short-timeout",
    options                => {create_if_missing => 1},
    transactions           => 'pessimistic',
    transaction_db_options => {transaction_lock_timeout => 100, default_lock_timeout => 200}
  );
  my $first = $db->begin_transaction;
  $first->get_for_update('k');
  for my $case (['transactions', sub { $db->begin_transaction->get_for_update('k') }],
    ['plain writes', sub { $db->put('k', 1) }])
  {
    my ($name, $code) = @$case;
    my $start = time;
    eval { $code->() };
    my $elapsed = time - $start;
    is $@->code, 'TimedOut', "$name time out";
    ok $elapsed < 0.8, "$name use the configured timeout, not the 1s default ($elapsed)";
  }
  undef $first;

  # Negative means no timeout, so the second lock must still be waiting long after RocksDB's 1s default. A blocked
  # call cannot be interrupted from Perl, so it runs in a subprocess.
  my $code = <<'EOF';
$| = 1;
my $db = RocksDB::XS->open(shift, options => {create_if_missing => 1}, transactions => 'pessimistic',
  transaction_db_options => {transaction_lock_timeout => -1, default_lock_timeout => -1});
my $first = $db->begin_transaction;
$first->get_for_update('k');
print "locked\n";
eval { $db->begin_transaction->get_for_update('k') };
print $@ ? "failed: $@" : "acquired\n";
EOF
  my $pid = open my $fh, '-|';
  die "fork: $!" unless defined $pid;
  unless ($pid) {
    open STDERR, '>&', \*STDOUT;
    exec $^X, (map {"-I$_"} @INC), '-MRocksDB::XS', '-e', $code, "$dir/no-timeout";
    die "exec: $!";
  }
  is scalar <$fh>, "locked\n", 'first transaction holds the lock';
  my $select = IO::Select->new($fh);
  ok !$select->can_read(3), 'second transaction is still waiting after 3s';
  kill 'KILL', $pid;
  close $fh;

  for my $bad (
    {num_stripes          => 0},
    {num_stripes          => '18446744073709551615'},
    {max_num_locks        => 'many'},
    {default_lock_timeout => undef}
    )
  {
    eval { RocksDB::XS->open("$dir/bad", transactions => 'pessimistic', transaction_db_options => $bad) };
    like $@, qr/must be (?:positive|an integer)/, 'invalid value: ' . join(',', map { $_ // 'undef' } %$bad);
  }
  eval {
    RocksDB::XS->open("$dir/bad", transactions => 'pessimistic', transaction_db_options => {num_stripes => "\x{663}"});
  };
  like $@, qr/must be an integer/, 'invalid value: non-ASCII digit';
};

subtest 'plain database' => sub {
  my $db = RocksDB::XS->open("$dir/plain", options => {create_if_missing => 1});
  eval { $db->begin_transaction };
  like $@, qr/need a database opened with the transactions option/, 'no transactions';
};

subtest 'merge without a merge operator' => sub {
  for my $kind (qw(optimistic pessimistic)) {
    my $db  = RocksDB::XS->open("$dir/nomerge-$kind", options => {create_if_missing => 1}, transactions => $kind);
    my $cf  = $db->create_column_family('x');
    my $txn = $db->begin_transaction;
    for my $options (undef, {column_family => $cf}) {
      eval { $txn->merge('a', 'b', $options) };
      is $@->code, 'NotSupported', "$kind: refused";
    }
    $txn->put('a', 1);
    ok eval { $txn->commit; $db->put('b', 1); 1 }, "$kind: database still accepts writes" or diag $@;
  }
};

subtest 'writing while iterating' => sub {
  for my $kind (qw(optimistic pessimistic)) {
    my $db  = RocksDB::XS->open("$dir/iterwrite-$kind", options => {create_if_missing => 1}, transactions => $kind);
    my $txn = $db->begin_transaction;
    $txn->put("k$_", "v$_") for 1 .. 5;
    my $it = $txn->iterator({iterate_upper_bound => 'l'});
    $it->seek_to_first;
    $txn->put('z', 'x' x 100_000);
    is $it->key, 'k1', "$kind: key is still available";
    eval { $it->value };
    like $@, qr/transaction was written to, read the value before writing/, "$kind: stale value is refused";
    $it->seek('k1');
    is $it->value, 'v1', "$kind: available again after moving";

    my @values;
    for ($it->seek_to_first; $it->valid; $it->next) {
      push @values, $it->value;
      $txn->put('z' . $it->key, 'x' x 10_000);
    }
    is_deeply \@values, [map {"v$_"} 1 .. 5], "$kind: reading before writing works";
  }
};

subtest 'timeouts must be integers' => sub {
  my $db = RocksDB::XS->open("$dir/timeouts", options => {create_if_missing => 1}, transactions => 'pessimistic');
  for my $name (qw(lock_timeout expiration)) {
    for my $bad (0.5, '5s') {
      eval { $db->begin_transaction({$name => $bad}) };
      like $@, qr/$name must be an integer/, "$name => $bad";
    }
    ok $db->begin_transaction({$name => '1000'}), "$name as a numeric string";
  }
};

subtest 'moving after writes' => sub {
  for my $kind (qw(optimistic pessimistic)) {
    my $db = RocksDB::XS->open("$dir/itermove-$kind", options => {create_if_missing => 1}, transactions => $kind);

    # Runs code with an iterator on "c" of the committed keys a to e
    $db->put($_, 1) for 'a' .. 'e';
    my $on_c = sub {
      my $code = shift;
      my $txn  = $db->begin_transaction;
      my $it   = $txn->iterator;
      $it->seek('c');
      $code->($txn, $it);
      undef $it;
      $txn->rollback;
    };
    for my $case (
      ['later key written',   'prev', 'b',   sub { shift->put('z',  1) }],
      ['earlier key written', 'next', 'd',   sub { shift->put('0',  1) }],
      ['new next key',        'next', 'c1',  sub { shift->put('c1', 1) }],
      ['new previous key',    'prev', 'b1',  sub { shift->put('b1', 1) }],
      ['next key deleted',    'next', 'e',   sub { shift->delete('d') }],
      ['previous deleted',    'prev', 'a',   sub { shift->delete('b') }],
      ['current deleted',     'next', 'd',   sub { shift->delete('c') }],
      ['current deleted',     'prev', 'b',   sub { shift->delete('c') }],
      ['all later deleted',   'next', undef, sub { my $txn = shift; $txn->delete($_) for qw(c d e) }],
      )
    {
      my ($name, $move, $expected, $write) = @$case;
      $on_c->(sub {
        my ($txn, $it) = @_;
        $write->($txn);
        $it->$move;
        is $it->key, $expected, "$kind: $name, $move";
      });
    }
    $on_c->(sub {
      my ($txn, $it) = @_;
      $txn->put('d', 'new');
      $it->next;
      is $it->value, 'new', "$kind: new value of the next key";
      $it->next;
      $txn->put('f', 1);
      $it->next;
      is $it->key, 'f', "$kind: key added after the last one";
    });

    # Carries each total over to the next day
    $db->put("day$_", 10) for 1 .. 3;
    my $txn = $db->begin_transaction;
    my $it  = $txn->iterator({iterate_upper_bound => 'day4'});
    for ($it->seek('day1'); $it->valid; $it->next) {
      my ($day, $total) = ($it->key =~ /(\d)/, $it->value);
      $txn->put('day' . ($day + 1), $txn->get('day' . ($day + 1)) + $total) if $day < 3;
    }
    undef $it;
    $txn->commit;
    is_deeply $db->multi_get([qw(day1 day2 day3)]), [10, 20, 30], "$kind: running total";
  }
};

subtest 'in-place updates' => sub {
  my %inplace = (inplace_update_support => 1);
  my %options = (create_if_missing => 1, create_missing_column_families => 1, allow_concurrent_memtable_write => 0);
  my $refused = qr/optimistic transactions are not supported with inplace_update_support/;

  my $db
    = RocksDB::XS->open("$dir/inplace-pessimistic", options => {%options, %inplace}, transactions => 'pessimistic');
  eval { $db->begin_transaction({set_snapshot => 1}) };
  like $@, qr/snapshots are not supported with inplace_update_support/, 'pessimistic: would miss conflicts';
  my $txn = $db->begin_transaction({set_snapshot => 0});
  $txn->put('a', 1);
  $txn->commit;
  is $db->get('a'), 1, 'pessimistic: works without set_snapshot';

  $db = RocksDB::XS->open("$dir/inplace-optimistic", options => {%options, %inplace}, transactions => 'optimistic');
  eval { $db->begin_transaction };
  like $@, $refused, 'optimistic: would miss conflicts';
  $db = RocksDB::XS->open(
    "$dir/inplace-family",
    options         => \%options,
    column_families => {x => \%inplace},
    transactions    => 'optimistic'
  );
  eval { $db->begin_transaction };
  like $@, $refused, 'optimistic: in another column family';

  $db  = RocksDB::XS->open("$dir/inplace-later", options => \%options, transactions => 'optimistic');
  $txn = $db->begin_transaction;
  eval { $db->create_column_family('x', \%inplace) };
  like $@, $refused, 'optimistic: in a column family created later';
  is_deeply [$db->column_families], ['default'], 'nothing was created';
  $txn->put('a', 1);
  $txn->commit;
  is $db->get('a'), 1, 'transactions still work';
};

subtest 'set_snapshot with a merge operator' => sub {
  my %merge = (merge_operator => 'stringappend');
  my $db    = RocksDB::XS->open("$dir/validate-pessimistic", options => {create_if_missing => 1},
    transactions => 'pessimistic');
  my $cf   = $db->create_column_family('merge', \%merge);
  my $opts = {column_family => $cf};
  $cf->put('k', 'a');
  my $txn = $db->begin_transaction({set_snapshot => 1});
  $cf->merge('k', 'b');
  $cf->flush;

  for my $case ([get_for_update => 'k'], [put => 'k', 'c'], [merge => 'k', 'c'], [delete => 'k']) {
    my ($method, @args) = @$case;
    eval { $txn->$method(@args, $opts) };
    like $@, qr/set_snapshot are not supported with a merge_operator/, "$method would crash";
  }
  is $txn->get('k', $opts), 'a,b', 'get still works';
  $txn->put('k', 'other');
  $txn->commit;
  is $db->get('k'), 'other', 'other column families still work';

  $txn = $db->begin_transaction;
  is $txn->get_for_update('k', $opts), 'a,b', 'works without set_snapshot';
  $txn->merge('k', 'c', $opts);
  $txn->commit;
  is $cf->get('k'), 'a,b,c', 'committed';

  $db = RocksDB::XS->open(
    "$dir/validate-optimistic",
    options      => {create_if_missing => 1, %merge},
    transactions => 'optimistic'
  );
  $txn = $db->begin_transaction({set_snapshot => 1});
  $db->merge('k', 'a');
  $db->flush;
  $txn->merge('k', 'b');
  eval { $txn->commit };
  is ref $@ && $@->code, 'Busy', 'optimistic transactions notice the conflict';
};

subtest 'prefix scans' => sub {
  for my $kind (qw(optimistic pessimistic)) {
    my $db = RocksDB::XS->open(
      "$dir/prefix-$kind",
      options      => {create_if_missing => 1, prefix_extractor => 'rocksdb.FixedPrefix.1'},
      transactions => $kind
    );
    $db->put($_, 1) for qw(b1 d1 f1);
    my $txn = $db->begin_transaction;
    $txn->put($_, 1) for qw(c1 d2 e1 g1);
    eval { $txn->iterator({prefix_same_as_start => 1}) };
    like $@, qr/prefix_same_as_start is not supported with transactions/, "$kind: would return other prefixes";
    my $it = $txn->iterator({prefix_same_as_start => 0, iterate_upper_bound => 'e'});
    my @keys;
    for ($it->seek('d'); $it->valid; $it->next) { push @keys, $it->key }
    is_deeply \@keys, [qw(d1 d2)], "$kind: iterate_upper_bound stops at the prefix";
  }
};

done_testing;
