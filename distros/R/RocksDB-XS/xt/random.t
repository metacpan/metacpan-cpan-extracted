#!/usr/bin/env perl
# Runs random operations against every kind of database and compares the results with a model made of Perl hashes. Each
# combination of mode and seed runs in its own process, so crashes and hangs are failures like any other.
#
#   prove -b xt/random.t                                                     # fixed seeds
#   RDBX_RANDOM_SEED=$(date +%s) RDBX_RANDOM_SEEDS=100 prove -b xt/random.t  # 100 other seeds per mode
#   perl -Mblib xt/random.t MODE SEED STEPS                                  # repeat one, prints all operations
#
# RDBX_RANDOM_STEPS sets the number of steps per seed, RDBX_RANDOM_JOBS how many run at the same time, and
# RDBX_RANDOM_WRAPPER a command to run them with, like valgrind. See "Testing" in docs/Design.md for what to do about
# failures.
use strict;
use warnings;

use File::Temp qw(tempdir);

my @MODES = qw(plain ttl optimistic pessimistic);

# ---------------------------------------------------------------------------------------------------------------------
# Parent: never opens a database
# ---------------------------------------------------------------------------------------------------------------------

unless (@ARGV) {
  require Test::More;
  Test::More->import(import => [qw(ok diag done_testing)]);
  my $first = $ENV{RDBX_RANDOM_SEED}  // 1;
  my $seeds = $ENV{RDBX_RANDOM_SEEDS} // 10;
  my $steps = $ENV{RDBX_RANDOM_STEPS} // 400;
  my $jobs  = $ENV{RDBX_RANDOM_JOBS}  // 4;
  my @wrap  = split ' ', $ENV{RDBX_RANDOM_WRAPPER} // '';
  my $dir   = tempdir(CLEANUP => 1);
  my @queue = map {
    my $seed = $_;
    map { [$_, $seed, $steps] } @MODES
  } $first .. $first + $seeds - 1;
  diag("seeds $first to " . ($first + $seeds - 1) . ", $steps steps each");

  my %running;
  while (@queue || %running) {
    while (@queue && keys %running < $jobs) {
      my $job = shift @queue;
      my $log = "$dir/" . join '-', @$job;
      my $pid = fork // die "fork: $!";
      unless ($pid) {
        open STDOUT, '>',  $log     or die "$log: $!";
        open STDERR, '>&', \*STDOUT or die "dup: $!";
        exec @wrap, $^X, (map {"-I$_"} @INC), $0, @$job;
        die "exec: $!";
      }
      $running{$pid} = [$job, $log];
    }
    my $pid = waitpid -1, 0;
    my ($job, $log) = @{delete $running{$pid} // next};
    my $status = $?;
    ok($status == 0, "@$job") or do {
      open my $fh, '<', $log or die "$log: $!";
      my @lines = <$fh>;
      splice @lines, 0, @lines - 40 if @lines > 40;
      diag('exit ' . ($status >> 8) . ', signal ' . ($status & 127) . ", repeat with: perl -Mblib $0 @$job\n", @lines);
    };
    unlink $log;
  }
  done_testing();
  exit;
}

# ---------------------------------------------------------------------------------------------------------------------
# Child: state and helpers
# ---------------------------------------------------------------------------------------------------------------------

require RocksDB::XS;
my ($mode, $seed, $steps) = @ARGV;
$| = 1;
alarm($ENV{RDBX_RANDOM_WRAPPER} ? 1800 : 120);    # kills us without a handler, even inside of RocksDB

my $optimistic  = $mode eq 'optimistic';
my $pessimistic = $mode eq 'pessimistic';
my $txn_mode    = $optimistic || $pessimistic;

# Single deletes are only defined for keys written once and never deleted in another way, so those get their own keys,
# sorted outside of all ranges
my @KEYS   = ('', "\0", "\0\0", "\xfe", "\xfe\xfe", map { ($_, "${_}a", "${_}b", "$_\0") } 'a' .. 'g');
my @SINGLE = map {"\xff$_"} 1 .. 3;

my $dir = tempdir(CLEANUP => 1);
srand $seed;    # after tempdir, which takes more random numbers if a name is already in use
my $n = 0;      # for unique names and values

sub chance { rand() < shift }
sub pick   { $_[rand @_] }

sub show {
  return join ', ', map {
    my $v = $_;
       !defined $v        ? 'undef'
      : ref $v eq 'ARRAY' ? '[' . show(@$v) . ']'
      : ref $v eq 'HASH'  ? '{' . join(', ', map { "$_ => " . show($v->{$_}) } sort keys %$v) . '}'
      : ref $v            ? '$' . lc((split /::/, ref $v)[-1])
      : do {
      (my $s = length $v > 60 ? substr($v, 0, 10) . '...(' . length($v) . ')' : $v)
        =~ s/([^ -!#-\[\]-~])/sprintf '\\x%02x', ord $1/ge;
      qq{"$s"};
      };
  } @_;
}

sub note { print @_, "\n" }
sub fail { print "FAILED: ", @_, "\n"; require POSIX; POSIX::_exit(1) }

sub same {
  my ($got, $want, $what) = @_;
  fail("$what: got ", show($got), ', expected ', show($want)) if full($got) ne full($want);
}

sub full {
  my $v = shift;
  return !defined $v ? 'u' : ref $v ? '[' . join(',', map { full($_) } @$v) . ']' : length($v) . ":$v";
}

# Logs and calls a method that has to work
sub call {
  my ($obj, $method, @args) = @_;
  note('  ' . show($obj) . "->$method(" . show(@args) . ')');
  my ($result, $ok);
  $ok = eval { $result = $obj->$method(@args); 1 };
  fail("$method died: $@") unless $ok;
  return $result;
}

# Same for one that has to fail with this code, or message for errors that do not come from RocksDB
sub refused {
  my ($want, $obj, $method, @args) = @_;
  note('  ' . show($obj) . "->$method(" . show(@args) . ") must fail with $want");
  fail("$method did not fail") if eval { $obj->$method(@args); 1 };
  my $got = ref $@ ? $@->code : $@;
  fail("$method failed with $got") unless $got =~ /$want/;
}

# ---------------------------------------------------------------------------------------------------------------------
# The model
# ---------------------------------------------------------------------------------------------------------------------

my %base = (
  create_if_missing              =>  1,
  create_missing_column_families =>  1,
  max_open_files                 => -1,
  (chance(0.3) ? (merge_operator => 'stringappend') : ()),
);
my $small = chance(0.5);    # many flushes and compactions in the background
%base = (%base, write_buffer_size => 65536, level0_file_num_compaction_trigger => 2) if $small;

my %REVERSE = (comparator     => 'rocksdb.ReverseBytewiseComparator');
my %MERGE   = (merge_operator => 'stringappend');
my %family  = (default        => {}, merge => {%MERGE}, reverse => {%REVERSE}, 'odd=na#me' => {%MERGE, %REVERSE});

my %spec = %family;                 # also those that have been dropped, for their iterators
my (%model, %handle, %ranged);      # by column family: data, objects, whether it ever had range deletions
my ($db, $batch, $txn, @iters, @snaps);
my %ingested;                       # column families with ingested files
my (%written, %created, $clock);    # when keys were last written outside of the transaction, and families created
$model{$_} = {} for keys %family;
$clock = 0;

sub merges { my $f = shift; return $spec{$f}{merge_operator} || $base{merge_operator} }
sub cmp_in { my ($f, $x, $y) = @_; return $spec{$f}{comparator} ? $y cmp $x : $x cmp $y }

sub sorted {
  my ($f, $data) = @_;
  return sort { cmp_in($f, $a, $b) } keys %$data;
}

sub copy {
  my $data = shift;
  return {map { $_ => {%{$data->{$_}}} } keys %$data};
}
sub family { return pick(sort keys %family) }

sub value {
  return chance(0.05) ? '' : chance(0.1) ? "\0\xff" . $n++ : 'v' . $n++ . ($small && chance(0.3) ? 'x' x 3000 : '');
}

sub range {
  my $f = shift;
  return sort { cmp_in($f, $a, $b) } pick(@KEYS), pick(@KEYS);
}
sub merged { my ($old, $new) = @_; return defined $old ? "$old,$new" : $new }

# Applies [op, family, key, value] to the data
sub apply {
  my ($data, @ops) = @_;
  for (@ops) {
    my ($op, $f, $k, $v) = @$_;
    if    ($op eq 'put')                  { $data->{$f}{$k} = $v }
    elsif ($op eq 'merge')                { $data->{$f}{$k} = merged($data->{$f}{$k}, $v) }
    elsif ($op =~ /^(?:single_)?delete$/) { delete $data->{$f}{$k} }
    else {
      $ranged{$f} = 1;
      for my $key (keys %{$data->{$f}}) {
        delete $data->{$f}{$key} if cmp_in($f, $key, $k) >= 0 && cmp_in($f, $key, $v) < 0;
      }
    }
  }
}

# Outside of the transaction
sub written {
  my @ops = @_;
  apply(\%model, @ops);
  $clock++;
  $written{$_->[1]}{$_->[2]} = $clock for @ops;
}

# RocksDB brings ingested data back if it is range deleted while there is a snapshot, and then merged to. That is only
# documented, see docs/Design.md.
sub unsafe_range { my $f = shift; return $ingested{$f} && @snaps && merges($f) }

# Transactions that have to refuse a column family, see docs/Design.md
sub unsafe_snapshot { my $f = shift; return $pessimistic && defined $txn->{start} && merges($f) }

sub random_op {
  my ($f, @kinds) = @_;
  my $op = pick(@kinds);
  if ($op eq 'single_delete') {
    my $k = pick(@SINGLE);
    return exists $model{$f}{$k} ? [$op, $f, $k] : ['put', $f, $k, value()];
  }
  return ['merge', $f, pick(@KEYS), 'm' . $n++] if $op eq 'merge' && merges($f);
  return [$op, $f, range($f)] if $op eq 'delete_range' && !unsafe_range($f);
  return [$op, $f, pick(@KEYS)] if $op eq 'delete';
  return ['put', $f, pick(@KEYS), value()];
}

sub open_args {
  my %families = map { $_ => {%{$family{$_}}} } keys %family;
  return (
    options         => {%base},
    column_families => \%families,
    ($mode eq 'ttl' ? (ttl                    => 36000) : ()), ($txn_mode ? (transactions => $mode) : ()),
    ($pessimistic   ? (transaction_db_options => {default_lock_timeout => 1, transaction_lock_timeout => 1}) : ()),
  );
}

sub open_db {
  my ($path, %args) = @_;
  %args = open_args() unless %args;
  my ($other, $ok);
  note("  open($path)");
  $ok = eval { $other = RocksDB::XS->open($path, %args); 1 };
  fail("open died: $@") unless $ok;
  return $other;
}

sub open_main {
  $db     = open_db("$dir/db");
  %handle = map { $_ => $_ eq 'default' ? $db : $db->column_family($_) } keys %family;
  fail('column family is missing') if grep { !defined } values %handle;
}

# Everything in a database is what the model says
sub compare {
  my ($other, $what) = @_;
  note("  compare $what");
  for my $f (sort keys %family) {
    my $cf   = $f eq 'default' ? $other : $other->column_family($f) // fail("$what: no column family $f");
    my @want = sorted($f, $model{$f});
    my (@got, @back);
    my $ok = eval {
      my $it = $cf->iterator;
      for ($it->seek_to_first; $it->valid; $it->next) { push @got, $it->key, $it->value }
      for ($it->seek_to_last; $it->valid; $it->prev) { unshift @back, $it->key }
      same($cf->multi_get([@KEYS, @SINGLE]), [@{$model{$f}}{@KEYS, @SINGLE}], "$what: multi_get in $f");
      1;
    };
    fail("$what: reading $f died: $@") unless $ok;
    same(\@got,  [map { ($_, $model{$f}{$_}) } @want], "$what: forward in $f");
    same(\@back, \@want,                               "$what: backward in $f");
  }
}

# After something was refused: nothing changed, and writes still work
sub still_fine {
  compare($db, 'after refused operation');
  my $v = 'p' . $n++;
  call($db, 'put', 'probe', $v);
  written(['put', 'default', 'probe', $v]);
}

# ---------------------------------------------------------------------------------------------------------------------
# Writing
# ---------------------------------------------------------------------------------------------------------------------

# Keys locked by the pessimistic transaction: 2 for certain, 1 after rolling back to a savepoint, where it depends
sub locked {
  return 0 unless $pessimistic && $txn;
  my $level = 0;
  for (@_) {
    my ($op, $f, $k) = @$_;
    return 2   if exists $txn->{touched}{$f}{$k};
    $level = 1 if exists $txn->{maybe}{$f}{$k};
  }
  return $level;
}

# Writes outside of the transaction, which have to respect its locks
sub write_ops {
  my ($obj, $method, $args, @ops) = @_;
  my $locked = locked(@ops);
  return refused('^(?:TimedOut|Busy)$', $obj, $method, @$args) if $locked == 2;
  if ($locked == 1) {
    note('  ' . show($obj) . "->$method(" . show(@$args) . ') might be locked');
    return                   if !eval { $obj->$method(@$args); 1 } && ref $@ && $@->code =~ /^(?:TimedOut|Busy)$/;
    fail("$method died: $@") if $@;
  }
  else { call($obj, $method, @$args) }
  written(@ops);
}

sub step_write {
  my $f = family();
  my $op
    = random_op($f, qw(put put put delete merge), $txn_mode ? () : 'delete_range', $pessimistic ? () : 'single_delete');
  write_ops($handle{$f}, $op->[0], [@$op[2 .. $#$op], chance(0.2) ? {sync => int rand 2} : ()], $op);
}

sub fill {
  my ($b, @ops) = @_;
  for (@ops) {
    my ($op, $f, @args) = @$_;
    call($b, $op, @args, $f eq 'default' && chance(0.7) ? () : {column_family => $handle{$f}});
  }
}

sub step_batch {
  $batch ||= RocksDB::XS::WriteBatch->new;
  call($batch, 'clear');
  my @kinds = (qw(put put delete merge), $txn_mode ? () : 'delete_range',
    $pessimistic || $mode eq 'ttl' ? () : 'single_delete');
  my (@ops, %single);
  for (1 .. 1 + rand 6) {
    my $op = random_op(family(), @kinds);
    push @ops, $op unless $op->[2] =~ /^\xff/ && $single{"@$op[1, 2]"}++;   # the model only knows them before the batch
  }
  fill($batch, @ops);
  same($batch->count, scalar @ops, 'count');
  my $b = chance(0.3) ? RocksDB::XS::WriteBatch->new_from_data($batch->data) : $batch;
  write_ops($db, 'write', [$b], @ops);
}

# Things the binding or RocksDB have to refuse without doing any damage
sub step_invalid {
  my ($plain) = grep { !merges($_) } pick(sort keys %family), 'default', 'reverse';
  my $f       = family();
  my ($from, $to) = range($f);
  my $b = RocksDB::XS::WriteBatch->new;
  $b->put('a', 'invalid');
  my @cases;
  if (defined $plain) {
    push @cases, sub { refused('^NotSupported$', $handle{$plain}, 'merge', 'a', 'x') };
    push @cases, sub { refused('^NotSupported$', $b, 'merge', 'a', 'x', {column_family => $handle{$plain}}) };
    push @cases, sub { $b->merge('a', 'x'); refused('^NotSupported$', $db, 'write', $b) }
      unless merges('default');
  }
  if ($txn_mode) {
    push @cases, sub { refused('not supported with transactions', $handle{$f}, 'delete_range', $from, $to) };
    push @cases, sub {
      $b->delete_range('a', 'b');
      refused('^(?:NotSupported|InvalidArgument)$', $db, 'write', $b);
    };
  }
  elsif ($from ne $to) {
    push @cases, sub { refused('^InvalidArgument$', $handle{$f}, 'delete_range', $to, $from) };
    push @cases, sub { refused('^InvalidArgument$', $b, 'delete_range', $to, $from, {column_family => $handle{$f}}) };
    push @cases, sub { $b->delete_range('b', 'a'); refused('^InvalidArgument$', $db, 'write', $b) };
  }
  if ($pessimistic || $mode eq 'ttl') {
    push @cases, sub { $b->single_delete('a'); refused('single_delete .*not supported with', $db, 'write', $b) };
  }
  push @cases, sub { refused('not supported with pessimistic', $handle{$f}, 'single_delete', 'a') }
    if $pessimistic;
  push @cases, sub { refused('ingest is not supported with', $handle{$f}, 'ingest', ['x.sst']) }
    unless $mode eq 'plain';
  if ($from ne $to) {
    push @cases, sub { refused('^InvalidArgument$', $handle{$f}, 'compact_range', $to, $from) };
    push @cases, sub { refused('^InvalidArgument$', $handle{$f}, 'approximate_sizes', [[$to, $from]]) };
  }
  push @cases, sub {
    my $snap = $db->snapshot;
    refused('tailing iterators do not support snapshots', $handle{$f}, 'iterator', {tailing => 1, snapshot => $snap});
  };
  pick(@cases)->();
  still_fine();
}

# ---------------------------------------------------------------------------------------------------------------------
# Reading
# ---------------------------------------------------------------------------------------------------------------------

sub step_read {
  my $f    = family();
  my $s    = @snaps && chance(0.4) ? pick(@snaps)             : undef;
  my $data = $s                    ? $s->{data}{$f} // {}     : $model{$f};
  my @opts = $s                    ? {snapshot => $s->{snap}} : chance(0.2) ? {fill_cache => 0} : ();
  my $k    = pick(@KEYS, @SINGLE);
  same(call($handle{$f}, 'get', $k, @opts), $data->{$k}, 'get');
  my @k = map { pick(@KEYS) } 1 .. rand 10;
  same(call($handle{$f}, 'multi_get', \@k, @opts), [@$data{@k}], 'multi_get');
  fail('key_may_exist is false for an existing key')
    if exists $data->{$k} && !call($handle{$f}, 'key_may_exist', $k, @opts);
}

sub step_snapshot {
  return splice @snaps, rand @snaps, 1 if @snaps > 2;
  push @snaps, {snap => call($db, 'snapshot'), data => copy(\%model)};
}

# A random move of an iterator: returns the method, its arguments and the key it should end on
sub random_move {
  my ($f, $data, $at, $lower, $upper) = @_;
  my @keys
    = grep { (!defined $lower || cmp_in($f, $_, $lower) >= 0) && (!defined $upper || cmp_in($f, $_, $upper) < 0) }
    sorted($f, $data);
  my $k     = pick(@KEYS);
  my @moves = (
    ['seek_to_first', [],   $keys[0]],
    ['seek_to_last',  [],   $keys[-1]],
    ['seek',          [$k], (grep { cmp_in($f, $_, $k) >= 0 } @keys)[0]],
    ['seek_for_prev', [$k], (grep { cmp_in($f, $_, $k) <= 0 } @keys)[-1]],
  );
  my @steps = !defined $at
    ? ()
    : (
    ['next', [], (grep { cmp_in($f, $_, $at) > 0 } @keys)[0]],
    ['prev', [], (grep { cmp_in($f, $_, $at) < 0 } @keys)[-1]],
    );
  return @{@steps && chance(0.8) ? pick(@steps) : pick(@moves)};
}

sub bounds {
  my $f = shift;
  my ($lower, $upper) = range($f);
  return (chance(0.3) ? (iterate_lower_bound => $lower) : (), chance(0.3) ? (iterate_upper_bound => $upper) : ());
}

sub at {
  my ($it, $data, $key) = @_;
  same($it->key,   $key,                                 'key');
  same($it->value, defined $key ? $data->{$key} : undef, 'value');
}

# These stay open, and must not see later writes
sub step_iterator {
  if (!@iters || @iters < 4 && chance(0.2)) {
    my $f    = family();
    my $s    = @snaps && chance(0.4) ? pick(@snaps) : undef;
    my %opts = (bounds($f), $s ? (snapshot => $s->{snap}) : ());
    push @iters,
      {
      it    => call($handle{$f}, 'iterator', \%opts),
      f     => $f,
      fixed => !!$s,
      data  => {%{$s ? $s->{data}{$f} // {} : $model{$f}}},
      lower => $opts{iterate_lower_bound},
      upper => $opts{iterate_upper_bound}
      };
  }
  my $i = pick(@iters);
  for (1 .. 1 + rand 6) {
    my ($move, $args, $key) = random_move(@$i{qw(f data at lower upper)});
    call($i->{it}, $move, @$args);
    at($i->{it}, $i->{data}, $i->{at} = $key);
  }
  if (chance(0.2) && !$i->{fixed} && $mode ne 'ttl') {
    if (!$family{$i->{f}}) { refused('has been dropped', $i->{it}, 'refresh') }
    else {
      call($i->{it}, 'refresh');
      $i->{data} = {%{$model{$i->{f}}}};
      $i->{at}   = undef;
      call($i->{it}, 'seek_to_first') if chance(0.5);
      my ($move, $args, $key) = random_move(@$i{qw(f data at lower upper)});
      call($i->{it}, $move, @$args);
      at($i->{it}, $i->{data}, $i->{at} = $key);
    }
  }
  @iters = grep { $_ != $i } @iters if chance(0.15);
}

# Only forward, and not with range deletions (RocksDB refuses both)
sub step_tailing {
  my $f = family();
  return if $ranged{$f};
  my $it = call($handle{$f}, 'iterator', {tailing => 1});
  for (1 .. 3) {
    my $k    = pick(@KEYS);
    my @want = grep { cmp_in($f, $_, $k) >= 0 } sorted($f, $model{$f});
    call($it, 'seek', $k);
    for my $key (@want, undef) {

      # While compacting in the background, RocksDB can very rarely apply a merge twice here. The data is fine, and a
      # new iterator has to be right.
      if (defined $key && merges($f) && $it->valid && $it->value ne $model{$f}{$key}) {
        $it = call($handle{$f}, 'iterator', {tailing => 1});
        call($it, 'seek', $key);
      }
      at($it, $model{$f}, $key);
      call($it, 'next') if defined $key;
    }
    my $op = random_op($f, qw(put delete merge));
    write_ops($handle{$f}, $op->[0], [@$op[2 .. $#$op]], $op);
  }
}

# ---------------------------------------------------------------------------------------------------------------------
# Transactions: pending operations are applied to the current data for reading, and to the model by a commit
# ---------------------------------------------------------------------------------------------------------------------

sub txn_view {
  my ($f, $data) = @_;
  my $view = {$f => {%{$data // $model{$f} // {}}}};
  apply($view, grep { $_->[1] eq $f } @{$txn->{ops}});
  return $view->{$f};
}

# Written by someone else since the transaction first used the key, or since it started with set_snapshot
sub conflicts {
  my $keys = shift;
  for my $f (keys %$keys) {
    for my $k (keys %{$keys->{$f}}) {
      return 1 if ($written{$f}{$k} // 0) > ($txn->{start} // $keys->{$f}{$k});
    }
  }
  return 0;
}

# Returns false if the operation was refused because of a conflict
sub txn_touch {
  my ($f, $k, $method, @args) = @_;
  push @args, {column_family => $handle{$f}} unless $f eq 'default' && chance(0.7);
  if (unsafe_snapshot($f)) {
    refused('not supported with a merge_operator', $txn->{txn}, $method, @args);
    return 0;
  }
  if ($pessimistic && conflicts({$f => {$k => $clock}})) {

    # Compactions forget deletions of keys that did not exist when the transaction started, once they are no longer in
    # memory. That is harmless, because nothing has changed for the transaction.
    if (!exists $txn->{before}{$f}{$k} && !exists $model{$f}{$k} && eval { $txn->{txn}->$method(@args); 1 }) {
      note("  \$transaction->$method(", show(@args), ') after a forgotten deletion');
      $txn->{touched}{$f}{$k} //= $clock;
      return 1;
    }
    refused('^Busy$', $txn->{txn}, $method, @args);
    $txn->{maybe}{$f}{$k} //= $clock;
    return 0;
  }
  my $result = call($txn->{txn}, $method, @args);
  $txn->{touched}{$f}{$k} //= $clock;
  same($result, txn_view($f)->{$k}, $method) if $method eq 'get_for_update';
  return 1;
}

sub txn_write {
  my $op = random_op(shift, qw(put put delete merge));
  my ($method, $f, $k, @v) = @$op;
  push @{$txn->{ops}}, $op if txn_touch($f, $k, $method, $k, @v);
}

# Iterators see the committed data from when they were created, and all writes of the transaction
sub txn_iterate {
  my $f      = shift;
  my $frozen = {%{$model{$f}}};
  my %opts   = bounds($f);
  my $it     = call($txn->{txn}, 'iterator', {%opts, column_family => $handle{$f}});
  my $at;
  for (1 .. 3 + rand 10) {
    my $view = txn_view($f, $frozen);
    my ($move, $args, $key) = random_move($f, $view, $at, @opts{qw(iterate_lower_bound iterate_upper_bound)});
    call($it, $move, @$args);
    at($it, $view, $at = $key);
    if (chance(0.4)) {
      txn_write($f);
      refused('transaction was written to', $it, 'value') if defined $at && !unsafe_snapshot($f) && chance(0.5);
    }
    step_write() if chance(0.1);
  }
  refused('still use it', $txn->{txn}, pick(qw(commit rollback)));
}

sub step_txn {
  if (!$txn) {
    my $snap = chance(0.4);
    $txn = {txn => call($db, 'begin_transaction', {set_snapshot => $snap ? 1 : 0}), ops => [], saves => []};
    @$txn{qw(start before)} = ($clock, copy(\%model)) if $snap;
  }
  my $t    = $txn->{txn};
  my $f    = family();
  my $what = pick(qw(write write write write get get for_update for_update iterate iterate save back end));
  if    ($what eq 'write')      { txn_write($f) }
  elsif ($what eq 'for_update') { my $k = pick(@KEYS); txn_touch($f, $k, 'get_for_update', $k) }
  elsif ($what eq 'iterate')    { txn_iterate($f) }
  elsif ($what eq 'get') {
    my $k = pick(@KEYS);
    same(call($t, 'get', $k, {column_family => $handle{$f}}), txn_view($f)->{$k}, 'get in transaction');
  }
  elsif ($what eq 'save') {
    call($t, 'set_savepoint');
    push @{$txn->{saves}}, [scalar @{$txn->{ops}}, copy($txn->{touched} // {})];
  }
  elsif ($what eq 'back') {
    my $save = pop @{$txn->{saves}} or return refused('^NotFound$', $t, 'rollback_to_savepoint');
    call($t, 'rollback_to_savepoint');
    my ($ops, $touched) = @$save;
    splice @{$txn->{ops}}, $ops;
    for my $f (keys %{$txn->{touched}}) {
      for my $k (keys %{$txn->{touched}{$f}}) {
        $txn->{maybe}{$f}{$k} //= $txn->{touched}{$f}{$k} unless exists $touched->{$f}{$k};
      }
    }
    $txn->{touched} = $touched;
  }
  else { txn_end() }
}

sub txn_end {
  return unless $txn;
  my $t   = $txn->{txn};
  my $how = pick(qw(commit commit commit rollback abandon));
  if ($how eq 'commit') {
    my $dropped  = grep { !$family{$_} } keys %{$txn->{touched}};
    my $conflict = $optimistic && conflicts($txn->{touched});
    note('  $transaction->commit, ' . ($dropped ? 'column family is gone' : $conflict ? 'must conflict' : 'must work'));
    if (eval { $t->commit; 1 }) {
      fail('commit ignored a conflict')                if $conflict;
      fail('commit to a dropped column family worked') if $dropped;
      my @ops = @{$txn->{ops}};
      undef $txn;
      written(@ops);
      return;
    }
    my $code = ref $@ ? $@->code : $@;

    # TryAgain means that RocksDB could not tell. That is fine when there is a conflict, and there is not enough history
    # with small write buffers, or if the column family is newer than the snapshot. Otherwise commits would fail for no
    # reason.
    $conflict ||= $optimistic && conflicts($txn->{maybe} // {});

    # Rolling back to a savepoint does not always forget the keys, so their column families still have to exist
    my $gone  = $code eq 'InvalidArgument' && grep { !$family{$_} } keys %{$txn->{maybe}};
    my $newer = grep { defined $txn->{start} && ($created{$_} // -1) >= $txn->{start} } keys %{$txn->{touched}};
    fail("commit failed: $@")
      unless $dropped
      || $gone
      || $conflict && $code =~ /^(?:Busy|TryAgain)$/
      || $optimistic && ($small || $newer) && $code eq 'TryAgain';
    call($t, 'rollback');
  }
  elsif ($how eq 'rollback') { call($t, 'rollback') }
  undef $txn;
  undef $t;
  compare($db, 'after transaction') if chance(0.3);
}

# ---------------------------------------------------------------------------------------------------------------------
# Maintenance
# ---------------------------------------------------------------------------------------------------------------------

sub step_flush { call($handle{family()}, 'flush') }

sub step_compact {
  my $f = family();
  my ($start, $limit) = map { chance(0.5) ? undef : $_ } range($f);
  call($handle{$f}, 'compact_range', $start, $limit);
}

sub step_family {
  my @extra = grep {/^tmp/} sort keys %family;
  if (@extra < 2) {
    my $f = 'tmp' . $n++;
    $family{$f}  = $spec{$f} = {(chance(0.5) ? %MERGE : ()), (chance(0.5) ? %REVERSE : ())};
    $model{$f}   = {};
    $created{$f} = $clock;
    $handle{$f}  = call($db, 'create_column_family', $f, $family{$f});
    return;
  }
  my $f = pick(@extra);
  return refused('not supported with pessimistic', $db, 'drop_column_family', $handle{$f}) if $pessimistic;
  my $b = RocksDB::XS::WriteBatch->new;
  fill($b, ['put', 'default', 'a', 'invalid'], ['put', $f, 'a', 'invalid']);
  call($db, 'drop_column_family', $handle{$f});
  delete $_->{$f} for \%family, \%model;
  refused('has been dropped', $db, 'write', $b);
  refused('has been dropped', delete $handle{$f}, 'put', 'a', 'b');
  still_fine();
}

sub step_ingest {
  return if $mode ne 'plain';
  my $f      = family();
  my $file   = "$dir/" . $n++ . '.sst';
  my $writer = RocksDB::XS::SstFileWriter->new(options => {%base, %{$family{$f}}});
  call($writer, 'open', $file);
  my %seen;
  my @ops;
  if (chance(0.2)) {
    my ($from, $to) = range($f);
    return if $from eq $to || unsafe_range($f);
    @ops = ['delete_range', $f, $from, $to];
  }
  else {
    @ops = sort { cmp_in($f, $a->[2], $b->[2]) }
      grep { !$seen{$_->[2]}++ } map { random_op($f, qw(put put merge delete)) } 1 .. 1 + rand 8;
  }
  call($writer, $_->[0], @$_[2 .. $#$_]) for @ops;
  call($writer, 'finish');
  undef $writer;
  call($handle{$f}, 'ingest', [$file], {move_files => int rand 2});
  $ingested{$f} = 1;
  written(@ops);
}

sub step_copy {
  my $path = "$dir/copy" . $n++;
  if (chance(0.5)) { call($db, 'checkpoint', $path) }
  else {
    my $backups = RocksDB::XS::BackupEngine->open("$dir/backups");
    call($backups, 'create_new_backup', $db, flush_before_backup => int rand 2);
    call($backups, 'restore_latest',    $path);
    call($backups, 'purge_old_backups', 2);
  }
  compare(open_db($path), 'copy');
  RocksDB::XS->destroy($path);
}

# Opening read-only can fail or miss data while the writer replaces files in the background. That is only documented, so
# try again a few times.
sub open_read_only {
  my %args = (@_, read_only => 1);
  for (1 .. 4) {
    my $reader = eval { RocksDB::XS->open("$dir/db", %args) };
    return $reader
      if $reader && !grep { full($reader->column_family($_)->multi_get([@KEYS])) ne full([@{$model{$_}}{@KEYS}]) }
      keys %family;
    note('  read-only instance is incomplete: ' . ($reader ? 'missing data' : $@));
  }
  return open_db("$dir/db", %args);
}

# Values written with ttl have timestamps at the end, which only databases opened with it understand
sub step_reader {
  return if $mode eq 'ttl';
  my %args = open_args();
  delete @args{qw(transactions transaction_db_options)};
  my $secondary = chance(0.5);
  my $reader    = $secondary ? open_db("$dir/db", %args, secondary => "$dir/secondary") : open_read_only(%args);
  compare($reader, 'reader');
  return unless $secondary;
  step_write() for 1 .. 5;
  step_flush() if chance(0.5);
  call($reader, 'try_catch_up_with_primary');

  # Older versions can replay writes that the primary has already flushed, and then apply merges twice or return old
  # values. A new secondary has to be right.
  if (version->parse(RocksDB::XS->rocksdb_version) < version->parse('11.10.0')) {
    undef $reader;
    $reader = open_db("$dir/db", %args, secondary => "$dir/secondary");
  }
  compare($reader, 'secondary');
}

sub step_reopen {
  txn_end() if chance(0.5);
  if (@iters || @snaps || $txn) {
    refused('still use it', $db, 'close');
    compare($db, 'after refused close');
  }

  # Explicitly, or by dropping the last reference in any order
  my $explicit = chance(0.5);
  my @drop     = sort { $a->[0] <=> $b->[0] } map { [rand, $_] } sub { @iters = () }, sub { @snaps = () },
    sub { undef $txn }, $explicit ? () : (sub { %handle = () }, sub { undef $db }, sub { undef $batch });
  $_->[1]->() for @drop;
  if ($explicit) {
    call($db, 'close');
    %handle = ();
    undef $db;
  }

  # Forgetting options must not cost any data
  for my $option (qw(merge_operator comparator)) {
    next if chance(0.5);
    my %args = open_args();
    delete $args{options}{$option};
    delete $_->{$option} for values %{$args{column_families}};
    my $want = $option eq 'comparator' ? '^InvalidArgument$' : 'needs its merge_operator';
    refused($want, 'RocksDB::XS', 'open', "$dir/db", %args);
  }
  open_main();
  compare($db, 'reopened');
}

# ---------------------------------------------------------------------------------------------------------------------
# Main loop
# ---------------------------------------------------------------------------------------------------------------------

my @steps = (
  [30,                 \&step_write],
  [15,                 \&step_batch],
  [5,                  \&step_invalid],
  [20,                 \&step_read],
  [3,                  \&step_snapshot],
  [15,                 \&step_iterator],
  [4,                  \&step_tailing],
  [4,                  \&step_flush],
  [3,                  \&step_compact],
  [4,                  \&step_family],
  [4,                  \&step_ingest],
  [1,                  \&step_copy],
  [2,                  \&step_reader],
  [2,                  \&step_reopen],
  [$txn_mode ? 60 : 0, \&step_txn],
);
my @weighted = map { ($_->[1]) x $_->[0] } @steps;

note("mode $mode, seed $seed, options ", show(\%base));
open_main();
for my $step (1 .. $steps) {
  note("step $step");
  pick(@weighted)->();
  compare($db, 'regular check') if $step % 50 == 0;
}
step_reopen();
%handle = ();
undef $_ for $batch, $db;
note('done');
