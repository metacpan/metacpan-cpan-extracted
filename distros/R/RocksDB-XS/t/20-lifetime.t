use strict;
use warnings;
use Test::More;

use File::Temp qw(tempdir);
use RocksDB::XS;
use Storable ();

my $dir = tempdir(CLEANUP => 1);

# Runs Perl code in a fresh interpreter, so global destruction happens for real
sub run_perl {
  my ($code, @args) = @_;
  local $ENV{PERL_DESTRUCT_LEVEL} = 2;
  my $pid = open my $fh, '-|';
  die "fork: $!" unless defined $pid;
  unless ($pid) {
    open STDERR, '>&', \*STDOUT;
    exec $^X, (map {"-I$_"} @INC), '-MRocksDB::XS', '-e', $code, @args;
    die "exec: $!";
  }
  my $output = do { local $/; <$fh> };
  $output =~ s/CreateIOUring failed.*\n//g;    # RocksDB prints this in containers that do not allow io_uring
  close $fh;
  return ($? >> 8, $? & 127, $output);
}

subtest 'close with live children' => sub {
  my $db = RocksDB::XS->open("$dir/close", options => {create_if_missing => 1});
  my $it = $db->iterator;
  my $s  = $db->snapshot;
  eval { $db->close };
  like $@, qr/cannot close database, 2 iterator\(s\), snapshot\(s\) or transaction\(s\) still use it/, 'refused';
  undef $it;
  undef $s;
  $db->close;
  ok $db->is_closed, 'closed once children are gone';
  my $again = RocksDB::XS->open("$dir/close");
  ok $again, 'lock was released';
};

subtest 'children keep the database open' => sub {
  my ($it, $cf, $snap, $txn) = do {
    my $db = RocksDB::XS->open(
      "$dir/children",
      options         => {create_if_missing => 1, create_missing_column_families => 1},
      column_families => {extra             => undef},
      transactions    => 'optimistic'
    );
    $db->put('a', 1);
    ($db->iterator, $db->column_family('extra'), $db->snapshot, $db->begin_transaction);
  };
  $it->seek_to_first;
  is $it->key, 'a', 'iterator works after the database object is gone';
  $cf->put('b', 2);
  is $cf->get('b'), 2, 'column family works';
  $txn->put('c', 3);
  $txn->commit;
  eval { RocksDB::XS->open("$dir/children") };
  is $@->code, 'IOError', 'still locked';
  undef $_ for $it, $cf, $snap, $txn;
  ok(RocksDB::XS->open("$dir/children"), 'closed after the last child');
};

subtest 'global destruction with live objects' => sub {
  my $code = <<'EOF';
my $path = shift;
our $db = RocksDB::XS->open($path, options => {create_if_missing => 1, create_missing_column_families => 1},
  column_families => {extra => undef}, transactions => 'pessimistic');
$db->put('k', 'v');
our @objects = ($db->iterator, $db->snapshot, $db->column_family('extra'), $db->begin_transaction,
  RocksDB::XS::WriteBatch->new, RocksDB::XS::SstFileWriter->new, RocksDB::XS::BackupEngine->open("$path.backup"));
$objects[0]->seek_to_first;
$objects[3]->put('pending', 1);
my %cycle; $cycle{self} = \%cycle; $cycle{it} = $db->iterator({snapshot => $objects[1]});
print "done\n";
EOF
  my ($exit, $signal, $output) = run_perl($code, "$dir/global");
  is $signal, 0,        'no crash';
  is $exit,   0,        'clean exit';
  is $output, "done\n", 'no warnings or errors';
  my $db = RocksDB::XS->open("$dir/global", transactions => 'pessimistic');
  is $db->get('k'),       'v',   'database is intact and unlocked';
  is $db->get('pending'), undef, 'open transaction was rolled back';
};

subtest 'objects are only released with their last reference' => sub {
  my $db = RocksDB::XS->open("$dir/twice", options => {create_if_missing => 1});
  my $it = $db->iterator;
  $_->DESTROY for $it, $it, $db, $db;
  RocksDB::XS::Iterator::DESTROY($db);
  ok eval { $it->seek_to_first; $db->put('a', 1); 1 }, 'calling DESTROY does nothing' or diag $@;
  undef $it;
  undef $db;
  ok($db = RocksDB::XS->open("$dir/twice"), 'unlocked');

  my $copy = Storable::dclone($db);
  eval { $copy->get('a') };
  like $@, qr/must be a RocksDB::XS or RocksDB::XS::ColumnFamily object/, 'copies are not databases';
  undef $copy;
  is $db->get('a'), 1, 'original still works';
  undef $db;

  {

    package SubClass;
    our @ISA = 'RocksDB::XS';
    our $destroyed;
    sub DESTROY { my $self = shift; $destroyed++; $self->SUPER::DESTROY }
  }
  $db = SubClass->open("$dir/twice");
  is $db->get('a'), 1, 'subclass';
  undef $db;
  is $SubClass::destroyed, 1, 'subclass has its own destructor';
  ok(RocksDB::XS->open("$dir/twice"), 'unlocked again');
};

subtest 'objects of the wrong class' => sub {
  my $db = RocksDB::XS->open("$dir/class", options => {create_if_missing => 1});
  eval { RocksDB::XS::get(bless({}, 'Foo'), 'a') };
  like $@, qr/must be a RocksDB::XS or RocksDB::XS::ColumnFamily object/, 'foreign object';
  eval { RocksDB::XS::Iterator::seek_to_first($db) };
  like $@, qr/must be a RocksDB::XS::Iterator object/, 'wrong class';
};

# Tied hashes and overloaded objects run Perl code while arguments are read
subtest 'arguments that close what they are used with' => sub {
  my $code = <<'EOF';
package Opts { sub TIEHASH { bless {key => $_[1], code => $_[2]} } sub FIRSTKEY { $_[0]{key} } sub NEXTKEY { }
  sub FETCH { $_[0]{code}->(); 0 } }
package Arg { use overload '""' => sub { $_[0]->(); 'k' }, bool => sub { $_[0]->(); 0 }, fallback => 1; }
package main;
my $dir = shift;
my $i   = 0;
my $opts = sub { tie my %opts, 'Opts', @_; \%opts };
my $open = sub { RocksDB::XS->open("$dir/reentrant" . $i++, options => {create_if_missing => 1}, @_) };
my $try  = sub {
  my ($name, $code) = @_;
  print "$name: ", eval { $code->(); 1 } ? "no error\n" : $@;
};
my %db = (
  get               => sub { $_[0]->get('k', $opts->(fill_cache => $_[1])) },
  put               => sub { $_[0]->put('k', 'v', $opts->(sync => $_[1])) },
  delete_range      => sub { $_[0]->delete_range('a', 'b', $opts->(sync => $_[1])) },
  multi_get         => sub { $_[0]->multi_get(['k'], $opts->(fill_cache => $_[1])) },
  multi_get_key     => sub { $_[0]->multi_get([bless $_[1], 'Arg']) },
  key_may_exist     => sub { $_[0]->key_may_exist('k', $opts->(fill_cache => $_[1])) },
  iterator          => sub { $_[0]->iterator($opts->(fill_cache => $_[1])) },
  approximate_sizes => sub { $_[0]->approximate_sizes([['a', bless $_[1], 'Arg']]) },
  flush             => sub { $_[0]->flush($opts->(wait => $_[1])) },
  flush_wal         => sub { $_[0]->flush_wal(bless $_[1], 'Arg') },
  ingest            => sub { $_[0]->ingest(['x.sst'], $opts->(move_files => $_[1])) },
  write             => sub { $_[0]->write(RocksDB::XS::WriteBatch->new, $opts->(sync => $_[1])) },
  begin_transaction => sub { $_[0]->begin_transaction($opts->(sync => $_[1])) },
);
for my $name (sort keys %db) {
  my $db = $open->($name eq 'begin_transaction' ? (transactions => 'optimistic') : ());
  $try->($name, sub { $db{$name}->($db, sub { $db->close }) });
}
my %txn = (
  txn_get      => sub { $_[0]->get('k', $opts->(fill_cache => $_[1])) },
  txn_put      => sub { $_[0]->put('k', 'v', $opts->(column_family => $_[1])) },
  txn_iterator => sub { $_[0]->iterator($opts->(fill_cache => $_[1])) },
);
for my $name (sort keys %txn) {
  my $db  = $open->(transactions => 'optimistic');
  my $txn = $db->begin_transaction;
  $try->($name, sub { $txn{$name}->($txn, sub { $txn->commit }) });
}
my $db       = $open->();
my $snapshot = $db->snapshot;
$try->(snapshot => sub { $db->get('k', {snapshot => $snapshot, fill_cache => bless sub { $snapshot->release }, 'Arg'}) });
$try->(multi_get_snapshot => sub {
  my $s = $db->snapshot;
  $db->multi_get([bless sub { $s->release }, 'Arg'], {snapshot => $s});
});
print "done\n";
EOF
  my ($exit, $signal, $output) = run_perl($code, $dir);
  is $signal, 0, 'no crash';
  like $output, qr/^done$/m, 'ran to the end';
  my @lines = grep { $_ ne 'done' } split /\n/, $output;
  is scalar @lines, 18, 'every method was tried';
  like $_, qr/database is closed|already been committed|snapshot has been released/, $_ for @lines;
};

subtest 'arguments that drop the last reference' => sub {
  my $code = <<'EOF';
package Arg { sub TIESCALAR { bless $_[1] } sub FETCH { $_[0]->(); 'v' } }
package main;
my $dir = shift;
my $i   = 0;
our $object;
my $open = sub { RocksDB::XS->open("$dir/dropped" . $i++, options => {create_if_missing => 1}, @_) };
tie my $value, 'Arg', sub { undef $object };
my $db  = $open->(transactions => 'optimistic');
my %run = (
  database    => [sub { $open->() },                   sub { $object->put('k', $value) }],
  family      => [sub { $db->create_column_family('x') }, sub { $object->put('k', $value) }],
  transaction => [sub { $db->begin_transaction },      sub { $object->put('k', $value) }],
  iterator    => [sub { $db->iterator },               sub { $object->seek($value) }],
  batch       => [sub { RocksDB::XS::WriteBatch->new }, sub { $object->put('k', $value) }],
);
for my $name (sort keys %run) {
  my ($new, $use) = @{$run{$name}};
  $object = $new->();
  print "$name: ", eval { $use->(); 1 } ? 'ok' : $@, defined $object ? ' not dropped' : '', "\n";
}
$db->close;
print "closed\n";
EOF
  my ($exit, $signal, $output) = run_perl($code, $dir);
  is $signal, 0, 'no crash';
  is $output, join('', map {"$_: ok\n"} qw(batch database family iterator transaction)) . "closed\n",
    'objects live until the call is done, and no longer';
};

# Each in its own process, so one crash does not hide the others
subtest 'arguments that change or free what is being read' => sub {
  my $code = <<'EOF';
package Arg { use overload '""' => sub { $_[0]->(); 'a' }, bool => sub { $_[0]->(); 1 }, fallback => 1; }
package Tied { sub TIESCALAR { bless $_[1] } sub FETCH { $_[0]->() } }
package main;
my ($dir, $name) = @ARGV;
my $i     = 0;
my $open  = sub { RocksDB::XS->open("$dir/change-$name" . $i++, options => {create_if_missing => 1}, @_) };
my $arg   = sub { bless shift, 'Arg' };
my $churn = sub { my @x = map { "x$_" x 20 } 1 .. 500; 1 };    # reuses freed memory
my $db    = $open->();
$db->put($_, "v$_") for 'a' .. 'c';
my $destroy = sub { my $object = shift; $arg->(sub { $object->DESTROY; $churn->() }) };
my %run = (
  destroy_database => sub { $db->put('k', $destroy->($db)); $db->get('k') },
  destroy_iterator => sub { my $it = $db->iterator; $it->seek($destroy->($it)); $it->key },
  destroy_batch    => sub { my $b = RocksDB::XS::WriteBatch->new; $b->put('k', $destroy->($b)); $b->count },
  destroy_txn => sub {
    my $txn = $open->(transactions => 'optimistic')->begin_transaction;
    $txn->put('k', $destroy->($txn));
    $txn->get('k');
  },
  destroy_sst => sub {
    my $sst = RocksDB::XS::SstFileWriter->new;
    $sst->open("$dir/change.sst");
    $sst->put('k', $destroy->($sst));
    $sst->finish;
    'finished';
  },
  options_freed => sub {
    my $opts = {map { $_ => 1 } qw(fill_cache total_order_seek verify_checksums)};
    tie $opts->{iterate_lower_bound}, 'Tied', sub { undef $opts; $churn->(); 'a' };
    $db->get('b', $opts);
  },
  options_emptied => sub {
    my %opts;
    %opts = (iterate_upper_bound => 'b', fill_cache => $arg->(sub { %opts = (); $churn->() }));
    my $it = $db->iterator(\%opts);
    my @keys;
    for ($it->seek_to_first; $it->valid; $it->next) { push @keys, $it->key }
    "@keys";
  },
  options_fetched_once => sub {
    my $optimistic = $open->(transactions => 'optimistic');
    my ($cf, $txn, $n) = ($optimistic->create_column_family('x'), $optimistic->begin_transaction, 0);
    tie my %opts, 'Hash', sub { $txn->rollback if $n++; $cf };
    $txn->put('k', 'v', \%opts);
    $txn->get('k', {column_family => $cf}) . " $n";
  },
  keys_freed   => sub { my $keys; $keys = [$arg->(sub { undef $keys; $churn->() }), 'b']; "@{$db->multi_get($keys)}" },
  keys_emptied => sub { my $keys; $keys = [$arg->(sub { @$keys = (); $churn->() }), 'b']; $db->multi_get($keys) },
  ranges_freed => sub {
    my $ranges;
    $ranges = [[$arg->(sub { undef $ranges; $churn->() }), 'b'], ['b', 'c']];
    scalar @{$db->approximate_sizes($ranges)};
  },
  range_freed => sub {
    my $ranges;
    $ranges = [[$arg->(sub { $ranges->[0] = 1; $churn->() }), 'b']];
    scalar @{$db->approximate_sizes($ranges)};
  },
  range_grown => sub {
    my $range;
    $range = [$arg->(sub { push @$range, (1) x 1000; $churn->() }), 'b'];
    scalar @{$db->approximate_sizes([$range])};
  },
  files_freed => sub { my $files; $files = [$arg->(sub { undef $files; $churn->() }), 'b']; $db->ingest($files) },
);
package Hash { sub TIEHASH { bless $_[1] } sub FIRSTKEY {'column_family'} sub NEXTKEY { } sub FETCH { $_[0]->() } }
print eval { $run{$name}->() } // $@;
EOF
  my %expect = (
    destroy_database     => qr/^a$/,
    destroy_iterator     => qr/^a$/,
    destroy_batch        => qr/^1$/,
    destroy_txn          => qr/^a$/,
    destroy_sst          => qr/^finished$/,
    options_freed        => qr/^vb$/,
    options_emptied      => qr/^a$/,
    options_fetched_once => qr/^v 1$/,
    keys_freed           => qr/^va vb$/,
    keys_emptied         => qr/^RocksDB::XS: key must be defined/,
    ranges_freed         => qr/^2$/,
    range_freed          => qr/^1$/,
    range_grown          => qr/^1$/,
    files_freed          => qr/^IO error/,
  );
  for my $name (sort keys %expect) {
    my ($exit, $signal, $output) = run_perl($code, $dir, $name);
    is $signal, 0, "$name: no crash";
    like $output, $expect{$name}, "$name: result";
  }
};

subtest 'arguments that change earlier ones' => sub {
  {

    package ChangeArg;
    use overload '""' => sub { $_[0]->(); 'value' };

    package ChangeOpts;
    sub TIEHASH  { bless $_[1] }
    sub FIRSTKEY {'move_files'}
    sub NEXTKEY  { }
    sub FETCH    { $_[0]->(); 0 }
  }
  my $db = RocksDB::XS->open("$dir/changed", options => {create_if_missing => 1});
  for my $file (qw(old new)) {
    my $writer = RocksDB::XS::SstFileWriter->new;
    $writer->open("$dir/$file.sst");
    $writer->put("from-$file", 1);
    $writer->finish;
  }

  my %change = (overwritten => sub { substr($_[0], -7, 3) = 'new' }, freed => sub { undef $_[0] });
  for my $how (sort keys %change) {
    my $string = sub { my $str = ''; $str .= $_ for @_; $str };    # with a buffer of its own
    my $arg    = sub {
      my $ref = \shift;
      bless sub { $change{$how}->($$ref) }, 'ChangeArg';
    };
    my $name = "$how-old.key";

    my $key = $string->($name);
    $db->put($key, $arg->($key));
    is $db->get($name), 'value', "put: $how";

    $key = $string->("batch-$name");
    my $batch = RocksDB::XS::WriteBatch->new;
    $batch->put($key, $arg->($key));
    $db->write($batch);
    is $db->get("batch-$name"), 'value', "batch: $how";

    $db->put("multi-$name", 'value');
    my @keys = ($string->("multi-$name"));
    push @keys, $arg->($keys[0]);
    is $db->multi_get(\@keys)->[0], 'value', "multi_get: $how";

    my @files = ($string->("$dir/old.sst"));
    tie my %opts, 'ChangeOpts', sub { $change{$how}->($files[0]) };
    ok eval { $db->ingest(\@files, \%opts); 1 }, "ingest: $how" or diag $@;
    is $db->get('from-new'), undef, 'not another file';
  }
  is $db->get('from-old'), 1, 'right file was ingested';
};

done_testing;
