use strict;
use warnings;
use Test::More;

use File::Temp qw(tempdir);
use RocksDB::XS;

my $dir = tempdir(CLEANUP => 1);

subtest 'option strings' => sub {
  is RocksDB::XS::_option_string(undef),                          '',                'undef';
  is RocksDB::XS::_option_string('a=1;b=2'),                      'a=1;b=2',         'strings pass through';
  is RocksDB::XS::_option_string({b => 2, a => 1}),               'a=1;b=2',         'hash is sorted';
  is RocksDB::XS::_option_string({t => {x => 1, y => {z => 2}}}), 't={x=1;y={z=2}}', 'nested';
  is RocksDB::XS::_option_string({p => 'a;b=c'}),                 'p={a;b=c}',       'values with ";" are kept whole';
  eval { RocksDB::XS::_option_string([]) };
  like $@, qr/must be a string or a hash reference/, 'array reference';
  eval { RocksDB::XS::_option_string({a => undef}) };
  like $@, qr/option 'a' must not be undef/, 'undef value';
};

subtest 'string and hash options' => sub {
  my $db = RocksDB::XS->open("$dir/string", options => 'create_if_missing=true;max_open_files=100');
  $db->put('a', 1);
  is $db->get('a'), 1, 'opened with an option string';

  $db = RocksDB::XS->open(
    "$dir/hash",
    options => {
      create_if_missing         => 1,
      write_buffer_size         => 4 * 1024 * 1024,
      block_based_table_factory => {filter_policy => 'bloomfilter:10:false', block_size => 16384}
    }
  );
  $db->put('a', 1);
  is $db->get('a'), 1, 'opened with nested hash options';

  mkdir "$dir/wal;x";
  $db = RocksDB::XS->open("$dir/semicolon", options => {create_if_missing => 1, wal_dir => "$dir/wal;x"});
  $db->put('a', 1);
  ok scalar(() = glob(qq{"$dir/wal;x/*.log"})), 'WAL is in a directory with ";" in its name';
};

subtest 'invalid options' => sub {
  eval { RocksDB::XS->open("$dir/bad", options => {create_if_missing => 1, no_such_option => 1}) };
  isa_ok $@, 'RocksDB::XS::Error';
  is $@->code, 'InvalidArgument', 'unknown option';
  like $@->message, qr/no_such_option/, 'message names the option';

  eval { RocksDB::XS->open("$dir/bad", options => {create_if_missing => 1, max_open_files => 'many'}) };
  is $@->code, 'InvalidArgument', 'bad value';
  ok !-e "$dir/bad", 'nothing was created';
};

subtest 'merge operator' => sub {
  my $db = RocksDB::XS->open("$dir/merge", options => {create_if_missing => 1, merge_operator => 'uint64add'});
  $db->merge('counter', pack('Q<', 1)) for 1 .. 10;
  $db->merge('counter', pack('Q<', 32));
  is unpack('Q<', $db->get('counter')), 42, 'uint64add';

  my $plain = RocksDB::XS->open("$dir/nomerge", options => {create_if_missing => 1});
  eval { $plain->merge('counter', pack('Q<', 1)) };
  is $@->code, 'NotSupported', 'merge needs a merge operator';
};

subtest 'merge without a merge operator' => sub {
  for my $args ([ttl => 3600], [transactions => 'pessimistic']) {
    my $db = RocksDB::XS->open("$dir/nomerge-$args->[0]", options => {create_if_missing => 1}, @$args);
    for my $cf ($db, $db->create_column_family('x')) {
      my $name = "$args->[0], " . $cf->name;
      eval { $cf->merge('counter', pack('Q<', 1)) };
      is ref $@ && $@->code, 'NotSupported', "$name: refused";
      ok eval { $cf->put('a', 1); 1 }, "$name: database still accepts writes" or diag $@;
    }
  }
};

subtest 'whitespace in option strings' => sub {
  my $db = RocksDB::XS->open("$dir/multiline", options => <<"EOF");
create_if_missing=true;
merge_operator\t=
  uint64add;
\tcomparator = \trocksdb.ReverseBytewiseComparator
EOF
  my $batch = RocksDB::XS::WriteBatch->new;
  $batch->merge('n', pack('Q<', 2));
  ok eval { $db->write($batch); 1 }, 'merge operator is recognized' or diag $@;
  is unpack('Q<', $db->get('n') // ''), 2, 'merged';

  $db->put($_, 1) for qw(a b c);
  ok eval { $db->delete_range('c', 'a'); 1 }, 'comparator is recognized' or diag $@;
  is_deeply $db->multi_get([qw(a b c)]), [1, undef, undef], 'deleted in reverse order';
  eval { $db->delete_range('a', 'c') };
  is ref $@ && $@->code, 'InvalidArgument', 'reversed range is refused';
  ok eval { $db->put('a', 1); 1 }, 'database still accepts writes' or diag $@;

  my $cf = $db->create_column_family('id', "comparator={\n id =\n rocksdb.ReverseBytewiseComparator;\n}");
  ok eval { $cf->delete_range('c', 'a'); 1 }, 'comparator is recognized by id' or diag $@;
};

subtest 'prefix extractor' => sub {
  my $db = RocksDB::XS->open("$dir/prefix",
    options => {create_if_missing => 1, prefix_extractor => 'rocksdb.FixedPrefix.3'});
  $db->put($_, 1) for qw(aaa1 aaa2 aab1 aac1);
  my $it = $db->iterator({prefix_same_as_start => 1});
  my @keys;
  for ($it->seek('aaa'); $it->valid; $it->next) { push @keys, $it->key }
  is_deeply \@keys, [qw(aaa1 aaa2)], 'prefix scan stops at the prefix';

  # RocksDB does not apply stored options on reopen, which the documentation warns about
  undef $it;
  $db->close;
  my $without = RocksDB::XS->open("$dir/prefix");
  $it   = $without->iterator({prefix_same_as_start => 1});
  @keys = ();
  for ($it->seek('aaa'); $it->valid; $it->next) { push @keys, $it->key }
  is_deeply \@keys, [qw(aaa1 aaa2 aab1 aac1)], 'without prefix_extractor the scan runs past the prefix';
};

subtest 'comparator' => sub {
  my $db = RocksDB::XS->open("$dir/reverse",
    options => {create_if_missing => 1, comparator => 'rocksdb.ReverseBytewiseComparator'});
  $db->put($_, 1) for qw(a b c);
  my $it = $db->iterator;
  my @keys;
  for ($it->seek_to_first; $it->valid; $it->next) { push @keys, $it->key }
  is_deeply \@keys, [qw(c b a)], 'reverse order';
};

subtest 'statistics' => sub {
  my $db = RocksDB::XS->open("$dir/stats", options => {create_if_missing => 1}, statistics => 1);
  $db->put('a', 1);
  $db->get('a');
  like $db->statistics, qr/rocksdb\.bytes\.written/, 'statistics enabled';

  my $plain = RocksDB::XS->open("$dir/nostats", options => {create_if_missing => 1});
  is $plain->statistics, undef, 'statistics disabled';
};

subtest 'open argument validation' => sub {
  eval { RocksDB::XS->open("$dir/x", read_only => 1, secondary => "$dir/y") };
  like $@, qr/cannot be combined/, 'read_only and secondary';
  eval { RocksDB::XS->open("$dir/x", transactions => 'maybe') };
  like $@, qr/transactions must be/, 'bad transactions value';
  eval { RocksDB::XS->open("$dir/x", transactions => 'optimistic', read_only => 1) };
  like $@, qr/cannot be combined with read_only/, 'transactions and read_only';
  eval { RocksDB::XS->open("$dir/x", transaction_db_options => {num_stripes => 1}) };
  like $@, qr/need transactions => "pessimistic"/, 'transaction_db_options without transactions';
  eval { RocksDB::XS->open("$dir/x", transactions => 'pessimistic', transaction_db_options => {stripes => 1}) };
  like $@, qr/unknown transaction_db_options key 'stripes'/, 'unknown transaction_db_options key';
  eval { RocksDB::XS->open("$dir/x", transactions => 'pessimistic', transaction_db_options => 1) };
  like $@, qr/transaction_db_options must be a hash reference/, 'transaction_db_options not a hash';
  eval { RocksDB::XS->open("$dir/x", ttl => 'soon') };
  like $@, qr/ttl must be a number/, 'bad ttl';
  eval { RocksDB::XS->open("$dir/x", ttl => "\x{663}") };
  like $@, qr/ttl must be a number/, 'non-ASCII digit as ttl';
  eval { RocksDB::XS->open("$dir/x", ttl => 3_000_000_000) };
  like $@, qr/ttl must be a number/, 'ttl too large for RocksDB';
  eval { RocksDB::XS->open("$dir/x", ttl => 1, transactions => 'optimistic') };
  like $@, qr/ttl cannot be combined/, 'ttl with transactions';
  eval { RocksDB::XS->open("$dir/x", column_families => ['a']) };
  like $@, qr/column_families must be a hash reference/, 'column_families not a hash';
};

subtest 'errors point at the caller' => sub {
  for my $options ({a => undef}, []) {
    eval { RocksDB::XS::SstFileWriter->new(options => $options) };
    like $@, qr/at \Q${\__FILE__}\E line/, 'invalid options';
  }
};

subtest 'non-ASCII column family options' => sub {
  my %create = (create_if_missing => 1, create_missing_column_families => 1);
  eval { RocksDB::XS->open("$dir/wide", options => \%create, column_families => {x => {"\x{263a}" => 1}}) };
  isa_ok $@, 'RocksDB::XS::Error', 'error from RocksDB';
};

subtest 'comparators with timestamps' => sub {
  my %create = (create_if_missing => 1, create_missing_column_families => 1);
  my $db     = RocksDB::XS->open("$dir/ts", options => \%create);
  my $name   = 'leveldb.BytewiseComparator.u64ts';
  for my $options ({comparator => $name}, {comparator => {id => $name}}, "comparator.id = $name ;") {
    my $string = ref $options ? RocksDB::XS::_option_string($options) : $options;
    for my $code (
      sub { RocksDB::XS->open("$dir/ts2", options => "create_if_missing=1;$string") },
      sub { RocksDB::XS->open("$dir/ts2", options => \%create, column_families => {x => $options}) },
      sub { $db->create_column_family('x', $options) }
      )
    {
      eval { $code->() };
      like $@, qr/comparators with timestamps are not supported at \Q${\__FILE__}\E line/, "refused: $string";
    }
  }
  ok !-e "$dir/ts2", 'nothing was created';
};

subtest 'merge operator spellings' => sub {
  my $db = RocksDB::XS->open("$dir/spellings", options => {create_if_missing => 1});
  my $i  = 0;
  for my $options (
    'merge_operator.id=stringappend',
    'merge_operator={delimiter=,;id=stringappend}',
    'merge_operator=id=stringappend'
    )
  {
    my $cf = $db->create_column_family('cf' . $i++, $options);
    ok eval { $cf->merge('a', $_) for 1, 2; 1 }, $options or diag $@;
    is $cf->get('a'), '1,2', 'merged';
  }
};

subtest 'stored merge operator' => sub {
  my %op     = (merge_operator    => 'uint64add');
  my %create = (create_if_missing => 1, create_missing_column_families => 1);

  # RocksDB would drop everything in the log from the first merge on, and crash when reading flushed ones
  for my $flush (0, 1) {
    for my $name ('default', 'a=b#c', "back\\slash\nnew") {
      my $path = "$dir/stored$flush" . length $name;
      my @good = (options => \%create, column_families => {$name => \%op});
      {
        my $db = RocksDB::XS->open($path, @good);
        my $cf = $db->column_family($name);
        $cf->put('n', pack('Q<', 5));
        $cf->flush if $flush;
        $cf->merge('n', pack('Q<', 1));
        $cf->flush if $flush;
        $db->put('later', 'important');
      }
      for my $args ([], [read_only => 1], [secondary => "$path-secondary"]) {
        eval { RocksDB::XS->open($path, @$args) };
        like $@, qr/column family '\Q$name\E' needs its merge_operator \(stored: UInt64AddOperator\)/, 'refused';
        like $@, qr/at \Q${\__FILE__}\E line/,                                                         'caller';
      }
      eval { RocksDB::XS->repair($path) };
      like $@, qr/needs its merge_operator/, 'repair refused';
      for my $method (qw(open repair)) {
        local $/;
        eval { RocksDB::XS->$method($path) };
        like $@, qr/needs its merge_operator/, "$method refused without a line separator";
      }

      my $db = RocksDB::XS->open($path, @good);
      is unpack('Q<', $db->column_family($name)->get('n')), 6,           'merge is still there';
      is $db->get('later'),                                 'important', 'later write is still there';
    }
  }

  my $path = "$dir/stored07";
  ok(RocksDB::XS->open($path, options => 'merge_operator = uint64add'),         'database options as a string');
  ok(RocksDB::XS->open($path, options => {'merge_operator.id' => 'uint64add'}), 'other spelling');
  RocksDB::XS->repair($path, options => \%op);
  ok(RocksDB::XS->open($path, options => \%op), 'repaired with the operator');

  my $needs = qr/needs its merge_operator/;
  for my $empty ({merge_operator => ''}, {merge_operator => {}}, 'merge_operator = ; create_if_missing=1') {
    eval { RocksDB::XS->open($path, options => $empty) };
    like $@, $needs, 'empty merge operator';
    eval { RocksDB::XS->repair($path, options => $empty) };
    like $@, $needs, 'repair with an empty merge operator';
    eval { RocksDB::XS->open($path, options => \%op, column_families => {default => $empty}) };
    like $@, $needs, 'empty merge operator for the column family';
    ok(RocksDB::XS->open($path, options => $empty, column_families => {default => \%op}), 'column family wins');
  }

  ok(RocksDB::XS->open($path, options => {merge_operator => 'nullptr'}), 'explicitly without');
};

done_testing;
