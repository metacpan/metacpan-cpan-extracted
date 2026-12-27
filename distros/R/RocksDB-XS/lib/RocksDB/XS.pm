package RocksDB::XS;
use strict;
use warnings;

use Carp ();

our $VERSION = '0.01';

require XSLoader;
XSLoader::load('RocksDB::XS', $VERSION);

require RocksDB::XS::BackupEngine;
require RocksDB::XS::ColumnFamily;
require RocksDB::XS::Error;
require RocksDB::XS::Iterator;
require RocksDB::XS::Snapshot;
require RocksDB::XS::SstFileWriter;
require RocksDB::XS::Transaction;
require RocksDB::XS::WriteBatch;

my @TXN_DB = qw(transaction_lock_timeout default_lock_timeout max_num_locks num_stripes);

sub CLONE_SKIP {1}

# Objects are released in C, this is only for subclasses that call SUPER::DESTROY
sub DESTROY { }

sub open {
  my ($class, $path, %args) = @_;
  Carp::croak('RocksDB::XS: path is required') unless defined $path && length $path;
  _known_args('open option', \%args,
    qw(column_families options read_only secondary statistics transaction_db_options transactions ttl));

  my $mode = 0;
  $mode = 1 if $args{read_only};
  if (defined $args{secondary}) {
    Carp::croak('RocksDB::XS: read_only and secondary cannot be combined') if $mode;
    $mode = 2;
  }

  my $kind = 0;
  if (my $txn = $args{transactions}) {
    $kind
      = $txn eq 'optimistic'  ? 1
      : $txn eq 'pessimistic' ? 2
      :                         Carp::croak(qq{RocksDB::XS: transactions must be "optimistic" or "pessimistic"});
    Carp::croak('RocksDB::XS: transactions cannot be combined with read_only or secondary') if $mode;
  }
  Carp::croak('RocksDB::XS: transaction_db_options need transactions => "pessimistic"')
    if $args{transaction_db_options} && $kind != 2;

  my $ttl = -1;
  if (defined $args{ttl}) {
    Carp::croak('RocksDB::XS: ttl must be a number of seconds')
      unless $args{ttl} =~ /^\d+$/a && $args{ttl} <= 2147483647;    # RocksDB stores it as int32_t
    Carp::croak('RocksDB::XS: ttl cannot be combined with read_only, secondary or transactions') if $mode || $kind;
    $ttl = $args{ttl};
  }

  my $cfs = $args{column_families} // {};
  Carp::croak('RocksDB::XS: column_families must be a hash reference') unless ref $cfs eq 'HASH';

  # RocksDB requires every existing column family to be opened, so open them all and add the requested ones
  my @names    = ('default');
  my %seen     = (default => 1);
  my $existing = do {
    local $@;    # a missing database is fine here, and the caller's $@ must survive
    local $SIG{__DIE__};
    eval { RocksDB::XS::_list_column_families($path, _option_string($args{options})) } // [];
  };
  for my $name (@$existing, sort keys %$cfs) { push @names, $name unless $seen{$name}++ }
  my @strs = map { _option_string($cfs->{$_}) } @names;
  my %strs;
  @strs{@names} = @strs;
  _check_merge_operators($path, _option_string($args{options}), \%strs);

  my $txn;
  if (my $o = $args{transaction_db_options}) {
    Carp::croak('RocksDB::XS: transaction_db_options must be a hash reference') unless ref $o eq 'HASH';
    my %known = map { $_ => 1 } @TXN_DB;
    for my $key (sort keys %$o) {
      Carp::croak("RocksDB::XS: unknown transaction_db_options key '$key'") unless $known{$key};
      Carp::croak("RocksDB::XS: transaction_db_options key '$key' must be an integer")
        unless defined $o->{$key} && $o->{$key} =~ /^-?\d+$/a;
    }
    Carp::croak('RocksDB::XS: num_stripes must be positive') if defined $o->{num_stripes} && $o->{num_stripes} < 1;
    $txn = [@{$o}{@TXN_DB}];
  }

  my $db = RocksDB::XS::_open($path, $kind, $mode, $args{secondary}, $ttl, _option_string($args{options}),
    \@names, \@strs, $args{statistics} ? 1 : 0, $txn);
  return bless $db, ref $class || $class;    # subclasses
}

sub list_column_families {
  my ($class, $path, %args) = @_;
  _known_args('list_column_families option', \%args, 'options');
  return @{RocksDB::XS::_list_column_families($path, _option_string($args{options}))};
}

sub destroy {
  my ($class, $path, %args) = @_;
  _known_args('destroy option', \%args, 'options');
  RocksDB::XS::_destroy($path, _option_string($args{options}));
}

sub repair {
  my ($class, $path, %args) = @_;
  _known_args('repair option', \%args, 'options');
  my $options = _option_string($args{options});
  _check_merge_operators($path, $options, {});
  RocksDB::XS::_repair($path, $options);
}

sub checkpoint {
  my ($self, $dir, %args) = @_;
  _known_args('checkpoint option', \%args, 'log_size_for_flush');
  $self->_checkpoint($dir, $args{log_size_for_flush});
}

sub column_families { @{shift->_column_families} }

sub create_column_family {
  my ($self, $name, $options) = @_;
  return $self->_create_column_family($name, _option_string($options));
}

# Typos must never silently do nothing
sub _known_args {
  my ($what, $args, @names) = @_;
  my %known = map { $_ => 1 } @names;
  for my $key (sort keys %$args) {
    RocksDB::XS::Error::_croak("RocksDB::XS: unknown $what '$key'") unless $known{$key};
  }
}

# Without its merge operator RocksDB drops everything in the log from the first merge on, and crashes when reading merges
# that were already flushed
sub _check_merge_operators {
  my ($path, $options, $families) = @_;
  my $default = _names_option($options, 'merge_operator');
  my %own     = map { $_ => _names_option($families->{$_}, 'merge_operator') } keys %$families;
  return if $default > 0 && !grep { $_ < 0 } values %own;
  my $stored = _stored_merge_operators($path);
  for my $name (sort keys %$stored) {
    next if ($own{$name} || $default) > 0;    # negative: empty, which RocksDB takes as none
    RocksDB::XS::Error::_croak(
          "RocksDB::XS: column family '$name' needs its merge_operator (stored: $stored->{$name}), "
        . "or merge_operator => 'nullptr' to open it without and lose merges");
  }
}

# Merge operators by column family name, from the newest OPTIONS file RocksDB keeps in the database directory
sub _stored_merge_operators {
  my $path = shift;
  return {} if !defined $path || $path =~ /\0/;    # refused later
  local $/ = "\n";                                 # callers may have changed it
  opendir my $dh, $path or return {};
  for my $number (sort { $b <=> $a } map { /^OPTIONS-(\d+)\z/a ? $1 : () } readdir $dh) {
    CORE::open my $fh, '<:raw', "$path/OPTIONS-$number" or next;    # a running writer deletes old ones
    my ($name, %stored);
    while (my $line = <$fh>) {
      if ($line =~ /^\[(?:CFOptions "(.*)")?/) {
        $name = $1;
        $name =~ s/\\(.)/$1 eq 'n' ? "\n" : $1 eq 'r' ? "\r" : $1/ge if defined $name;
      }
      elsif (defined $name && $line =~ /^\s*merge_operator=(.+)/ && $1 ne 'nullptr') { $stored{$name} = $1 }
    }
    return \%stored;
  }
  return {};
}

# Turns {a => 1, b => {c => 2}} into "a=1;b={c=2}", the format RocksDB's option string parser expects
sub _option_string {
  my $options = shift;
  return ''                                                                               unless defined $options;
  return $options                                                                         unless ref $options;
  RocksDB::XS::Error::_croak('RocksDB::XS: options must be a string or a hash reference') unless ref $options eq 'HASH';
  return join ';', map {
    my $v = $options->{$_};
    RocksDB::XS::Error::_croak("RocksDB::XS: option '$_' must not be undef") unless defined $v;
    "$_=" . (ref $v ? '{' . _option_string($v) . '}' : $v =~ /[;{}]/ ? "{$v}" : $v)    # braces keep ";" in values
  } sort keys %$options;
}

1;

=encoding utf8

=head1 NAME

RocksDB::XS - Perl binding for the RocksDB key-value store

=head1 SYNOPSIS

  use RocksDB::XS;

  # Open (and create) a database
  my $db = RocksDB::XS->open('mydb', options => {create_if_missing => 1});

  # Keys and values are byte strings
  $db->put('user:1', 'Alice');
  my $name = $db->get('user:1');    # "Alice", or undef if missing
  $db->delete('user:1');

  # Several writes at once, applied atomically
  my $batch = RocksDB::XS::WriteBatch->new;
  $batch->put("user:$_", "User $_") for 1 .. 3;
  $batch->delete('user:2');
  $db->write($batch);

  # Ordered iteration over all keys starting with "user:" (";" is the byte after ":")
  my $it = $db->iterator({iterate_upper_bound => 'user;'});
  for ($it->seek('user:'); $it->valid; $it->next) {
    printf "%s = %s\n", $it->key, $it->value;
  }

=head1 DESCRIPTION

L<RocksDB::XS> is a binding for L<RocksDB|https://rocksdb.org>, an embedded, persistent key-value store with
ordered keys. It uses the C API of the RocksDB library installed on your system (version 9.6 or newer).

The goal is a binding that stays out of the way and keeps working for a long time. Methods map closely to RocksDB
operations, and everything RocksDB itself defines (options, tuning, file formats) is passed through unchanged and
documented by the L<RocksDB wiki|https://github.com/facebook/rocksdb/wiki>. This documentation covers how to use
those features from Perl, and links to the wiki for the rest.

All failures reported by RocksDB are thrown as L<RocksDB::XS::Error> objects, which carry a machine-readable
L<code|RocksDB::XS::Error/"code">. Misuse of the API, like passing C<undef> as a key or using a closed database,
croaks with a plain message.

=head1 BASICS

=head2 Keys and values

Keys and values are byte strings. Character strings with code points above 255 are refused with a "Wide character"
error, so encode text first, for example with L<Encode>:

  use Encode qw(encode decode);
  $db->put(encode('UTF-8', $key), encode('UTF-8', $value));

Keys are sorted bytewise, so numbers sort correctly when packed big-endian:

  $db->put(pack('Q>', $id), $value);    # 64-bit unsigned, big-endian

C<undef> is never a valid key or value, but the empty string is. A key and its value must together be smaller than 4 GB.

=head2 Options

RocksDB has hundreds of options. They are all passed through as a RocksDB option string, or a hash reference that
is turned into one, and are documented in L<Option String and Option
Map|https://github.com/facebook/rocksdb/wiki/Option-String-and-Option-Map> and L<Setup Options and Basic
Tuning|https://github.com/facebook/rocksdb/wiki/Setup-Options-and-Basic-Tuning>.

  # These two are the same
  RocksDB::XS->open('mydb', options => 'create_if_missing=true;compression=kZSTD');
  RocksDB::XS->open('mydb', options => {create_if_missing => 1, compression => 'kZSTD'});

  # Nested options use nested hashes
  RocksDB::XS->open('mydb', options => {
    create_if_missing         => 1,
    block_based_table_factory => {filter_policy => 'bloomfilter:10:false', block_size => 16384}
  });

Values in a hash may contain C<;>, but braces in them must be balanced. Option strings are passed to
RocksDB unchanged and follow its syntax.

Built-in merge operators, comparators and prefix extractors are selected by name, just like any other option:

  options => {merge_operator => 'uint64add', prefix_extractor => 'rocksdb.FixedPrefix.8'}

Invalid option names or values throw an error with code C<InvalidArgument>. Boolean options take C<1> and C<0>
(or C<true> and C<false>), Perl's empty string for false (like C<!!$flag>) is not accepted.

B<Open a database with the same options every time>, also for read-only and secondary instances. RocksDB stores the
options it was created with, but does not apply them when the database is opened again. A different comparator or a
missing merge operator is detected and fails with an error. Other differences are not. With another merge operator
values are combined the wrong way, and with a missing or different C<prefix_extractor> prefix scans silently return
keys outside the prefix. Keep the options in one place:

  my %options = (create_if_missing => 1, prefix_extractor => 'rocksdb.FixedPrefix.8');
  my $db      = RocksDB::XS->open('mydb', options => \%options);

Databases of other applications can use merge operators that are not built into RocksDB. C<< merge_operator => 'nullptr' >>
opens them anyway. B<This can lose data>: RocksDB drops everything in the write-ahead log from the first merge on, for
good unless the database is opened with C<read_only> or C<secondary>, and reading merged values can crash.

=head2 Read and write options

Most methods take an optional trailing hash reference with per-call options. Unknown keys croak, so a typo never
silently does nothing.

Read options, documented in
L<ReadOptions|https://github.com/facebook/rocksdb/blob/main/include/rocksdb/options.h>:

=over 2

=item * C<snapshot> - a L<RocksDB::XS::Snapshot> to read from

=item * C<fill_cache>, C<verify_checksums>, C<total_order_seek>, C<prefix_same_as_start>, C<tailing> - booleans.
Iterators cannot combine C<tailing> with C<snapshot>

=item * C<iterate_lower_bound>, C<iterate_upper_bound> - keys limiting iterators to C<[lower, upper)>

=item * C<readahead_size> - bytes

=back

Write options: C<sync>, C<disable_wal>, C<no_slowdown> and C<low_pri>, all booleans.

  $db->put($key, $value, {sync => 1});
  my $value = $db->get($key, {fill_cache => 0});

=head1 RECIPES

=head2 Prefix scans with bounds

Store related records under a common key prefix and read them back with an iterator limited by
C<iterate_upper_bound>, which stops at the end of the range without scanning further. Use big-endian packing so
numeric ids sort correctly.

  my $db = RocksDB::XS->open('postings', options => {create_if_missing => 1});

  # Key: 8 byte fingerprint followed by 4 byte document id
  for my $doc (1 .. 5) {
    $db->put(pack('Q>N', 42, $doc), "lines 1-10 of document $doc");
  }

  my $prefix = pack('Q>', 42);
  my $it     = $db->iterator({iterate_upper_bound => pack('Q>', 43)});
  for ($it->seek($prefix); $it->valid; $it->next) {
    my ($fingerprint, $doc) = unpack 'Q>N', $it->key;
    print "document $doc: ", $it->value, "\n";
  }

If all lookups use fixed-length prefixes, a prefix extractor makes them faster still. See L<Prefix
Seek|https://github.com/facebook/rocksdb/wiki/Prefix-Seek>.

  my $indexed = RocksDB::XS->open('postings-by-prefix',
    options => {create_if_missing => 1, prefix_extractor => 'rocksdb.FixedPrefix.8'});
  my $same_prefix = $indexed->iterator({prefix_same_as_start => 1});

=head2 Looking up many keys at once

C<multi_get> is faster than calling C<get> in a loop.

  my $db = RocksDB::XS->open('lookup', options => {create_if_missing => 1});
  $db->put($_, uc $_) for qw(a b c);
  my $values = $db->multi_get([qw(a missing c)]);    # ['A', undef, 'C']

=head2 Bulk loading

For large imports, write sorted keys into SST files with L<RocksDB::XS::SstFileWriter> and ingest them. This
bypasses the write path entirely and is by far the fastest way to load data. See L<Creating and Ingesting SST
files|https://github.com/facebook/rocksdb/wiki/Creating-and-Ingesting-SST-files>.

  my %options = (create_if_missing => 1);
  my $db      = RocksDB::XS->open('bulk', options => \%options);

  my $writer = RocksDB::XS::SstFileWriter->new(options => \%options);
  $writer->open('import.sst');
  $writer->put(pack('Q>', $_), "value $_") for 1 .. 10_000;    # keys must be in ascending order
  $writer->finish;

  $db->ingest(['import.sst'], {move_files => 1});

=head2 Consistent reads with snapshots

A snapshot is a consistent, read-only view of the database at one point in time. See
L<Snapshot|https://github.com/facebook/rocksdb/wiki/Snapshot>.

  my $db = RocksDB::XS->open('snapshots', options => {create_if_missing => 1});
  $db->put('balance', 100);

  my $snapshot = $db->snapshot;
  $db->put('balance', 50);
  my $then = $db->get('balance', {snapshot => $snapshot});    # 100
  my $now  = $db->get('balance');                             # 50
  undef $snapshot;    # released when it goes out of scope

=head2 Counters with a merge operator

Merge operators update values without reading them first. The built-in C<uint64add> operator adds 64-bit
little-endian integers. See L<Merge Operator|https://github.com/facebook/rocksdb/wiki/Merge-Operator>.

  my $db = RocksDB::XS->open('counters', options => {create_if_missing => 1, merge_operator => 'uint64add'});
  $db->merge('page-views', pack('Q<', 1)) for 1 .. 3;
  my $views = unpack 'Q<', $db->get('page-views');    # 3

=head2 Organizing data with column families

Column families are separate key spaces within one database, each with its own options, written atomically
together. See L<Column Families|https://github.com/facebook/rocksdb/wiki/Column-Families>.

  my $db = RocksDB::XS->open(
    'families',
    options         => {create_if_missing => 1, create_missing_column_families => 1},
    column_families => {users => undef, counters => {merge_operator => 'uint64add'}}
  );

  my $users = $db->column_family('users');
  $users->put('alice', 'Alice');

  my $batch = RocksDB::XS::WriteBatch->new;
  $batch->put('alice', 'Alice Smith', {column_family => $users});
  $batch->merge('logins', pack('Q<', 1), {column_family => $db->column_family('counters')});
  $db->write($batch);

When an existing database is opened, all of its column families are opened automatically.

=head2 Transactions with retries

Transactions need a database opened with C<transactions>. Optimistic transactions check for conflicts when
committing and fail with C<Busy>, pessimistic transactions lock keys as they go and fail with C<TimedOut> or
C<Busy> when they cannot get a lock. Either way, roll back and retry. See
L<Transactions|https://github.com/facebook/rocksdb/wiki/Transactions>.

  my $db = RocksDB::XS->open('bank', options => {create_if_missing => 1}, transactions => 'optimistic');
  $db->put('alice', 100);
  $db->put('bob',   0);

  my %retry = map { $_ => 1 } qw(Busy TryAgain TimedOut);
  for my $attempt (1 .. 5) {
    my $txn = $db->begin_transaction({set_snapshot => 1});
    my $ok  = eval {
      my $alice = $txn->get_for_update('alice');
      my $bob   = $txn->get_for_update('bob');
      $txn->put('alice', $alice - 10);
      $txn->put('bob',   $bob + 10);
      $txn->commit;
      1;
    };
    last if $ok;
    my $err = $@;
    die $err unless ref $err && $retry{$err->code} && $attempt < 5;
    $txn->rollback;
  }

=head2 One writer, many readers

Only one process can open a database for writing. Other processes can follow it as secondary instances, which
need a directory of their own and catch up on demand. See L<Read-only and Secondary
instances|https://github.com/facebook/rocksdb/wiki/Read-only-and-Secondary-instances>.

  # Writer and readers must use the same options (see "Options" above)
  my %options = (create_if_missing => 1, merge_operator => 'uint64add');

  my $writer = RocksDB::XS->open('shared', options => \%options);
  $writer->put('status', 'ready');
  $writer->flush;

  # In another process
  my $reader
    = RocksDB::XS->open('shared', secondary => 'shared-reader-1', options => {%options, max_open_files => -1});
  $reader->try_catch_up_with_primary;
  my $status = $reader->get('status');

Open databases in the processes that use them, after forking. See L</"FORK AND THREADS">.

=head2 Backups and checkpoints

A checkpoint is a consistent copy of the database, made with hard links where possible. Backups are incremental
and can be restored and (by file size) verified. See
L<Checkpoints|https://github.com/facebook/rocksdb/wiki/Checkpoints> and
L<How to backup RocksDB|https://github.com/facebook/rocksdb/wiki/How-to-backup-RocksDB>.

  my $db = RocksDB::XS->open('important', options => {create_if_missing => 1});
  $db->put('data', 'precious');

  $db->checkpoint('important-copy');

  my $backups = RocksDB::XS::BackupEngine->open('important-backups');
  $backups->create_new_backup($db, flush_before_backup => 1);
  $backups->purge_old_backups(7);
  $backups->restore_latest('important-restored');

=head2 Handling errors

  my $db = RocksDB::XS->open('errors', options => {create_if_missing => 1});
  eval { RocksDB::XS->open('errors') };    # already open for writing in this process
  if (my $err = $@) {
    die $err unless ref $err && $err->code eq 'IOError';    # rethrow everything we do not handle
    warn 'RocksDB failed (' . $err->code . '): ' . $err->message . "\n";
  }

=head1 METHODS

=head2 open

  my $db = RocksDB::XS->open($path, %args);

Opens a database. Arguments:

=over 2

=item C<options>

RocksDB options as a string or hash reference, see L</"Options">. They apply to the database and are the defaults
for all column families. A new database needs C<< create_if_missing => 1 >>.

=item C<column_families>

  column_families => {users => undef, counters => {merge_operator => 'uint64add'}}

Column families to open, with options added on top of C<options> (C<undef> for none). Existing column families
are always opened, so this is only needed for options or new column families, which also need
C<< create_missing_column_families => 1 >>. Column families with a merge operator need it every time.

=item C<read_only>

  read_only => 1

Opens the database read-only, alongside a writer if there is one.

Use C<secondary> to read from a database that is being written to. RocksDB can replace files while a read-only
instance is opened. This is rare, but then opening fails with C<Corruption> (the database is fine, and trying again
works), or recent writes are silently missing until it is opened again.

=item C<secondary>

  secondary => '/var/lib/myapp/db-secondary-1'

Opens the database as a secondary instance that follows the primary, with a directory for its own files. See
L</"try_catch_up_with_primary">.

=item C<ttl>

  ttl => 3600

Seconds after which entries become eligible for removal during compaction. See L<Time to
Live|https://github.com/facebook/rocksdb/wiki/Time-to-Live>. With C<0> they never expire.
Only use it for databases that were always opened with C<ttl>. RocksDB does not record it, so opening a database
that was written without it cuts the last 4 bytes off every value, and compactions then delete them. This applies
to all column families, including those opened automatically.
The other way around, opening a TTL database without C<ttl> returns every value with 4 extra bytes at the end. That
includes C<read_only> and C<secondary> instances, which cannot be combined with C<ttl>.
C<ingest> is not supported, because ingested values lack the timestamps TTL adds to every value.
Neither are write batches containing C<single_delete>, which RocksDB would silently skip.

=item C<transactions>

  transactions => 'optimistic'

C<optimistic> or C<pessimistic>, enables L</"begin_transaction">. Range deletions (C<delete_range>, and write
batches containing them) and C<ingest> are not supported with transactions, as they would defeat conflict
detection. A pessimistic database also does not support C<single_delete> (directly or in write batches) and
C<drop_column_family>, which could bypass its locks.

Optimistic transactions are not supported with C<inplace_update_support> in any column family, because RocksDB would
miss conflicts.

=item C<transaction_db_options>

  transaction_db_options => {transaction_lock_timeout => 1000, default_lock_timeout => 1000}

For pessimistic transactions: C<transaction_lock_timeout>, C<default_lock_timeout> (milliseconds), C<max_num_locks>
and C<num_stripes>. As in RocksDB, negative timeouts mean no timeout and a negative C<max_num_locks> means no limit.

=item C<statistics>

  statistics => 1

Collects statistics, see L</"statistics">.

=back

=head2 get

  my $value = $db->get($key);
  my $value = $db->get($key, {snapshot => $snapshot});

Returns the value for a key, or C<undef> if there is none.

=head2 put

  $db->put($key, $value);
  $db->put($key, $value, {sync => 1});

Stores a value.

=head2 delete

  $db->delete($key);

Deletes a key. Deleting a key that does not exist is not an error.

=head2 single_delete

  $db->single_delete($key);

Deletes a key that was written exactly once since its last deletion, which is cheaper for compaction. See
L<Single Delete|https://github.com/facebook/rocksdb/wiki/Single-Delete>.

=head2 delete_range

  $db->delete_range($start, $limit);

Deletes all keys in C<[$start, $limit)>. See L<DeleteRange|https://github.com/facebook/rocksdb/wiki/DeleteRange>.
Fails with C<InvalidArgument> if C<$limit> sorts before C<$start>.

Do not use it with the C<PlainTable> and C<CuckooTable> formats, which do not support it. RocksDB notices too late: the
call fails, and so do all later writes until the database is reopened.

B<Do not delete ranges of ingested data while a snapshot exists, if the column family has a merge operator.> When a
deleted key is merged to afterwards, RocksDB can bring the deleted value back during compaction and merge with it,
permanently and without an error. Release all snapshots first, or use L</"delete">.

=head2 merge

  $db->merge($key, $operand);

Applies the configured merge operator. Fails with C<NotSupported> without one.

=head2 multi_get

  my $values = $db->multi_get([$key1, $key2]);

Returns an array reference with one value (or C<undef>) per key, in order.

=head2 key_may_exist

  next unless $db->key_may_exist($key);

Returns false if the key definitely does not exist, using only memory (bloom filters and caches). A true result
still needs a C<get> to confirm.

=head2 write

  $db->write($batch);
  $db->write($batch, {sync => 1});

Applies a L<RocksDB::XS::WriteBatch> atomically.

=head2 iterator

  my $it = $db->iterator;
  my $it = $db->iterator({iterate_upper_bound => 'user;', snapshot => $snapshot});

Returns a L<RocksDB::XS::Iterator>. Iterators see a consistent view from the time they were created.

=head2 snapshot

  my $snapshot = $db->snapshot;

Returns a L<RocksDB::XS::Snapshot> for the C<snapshot> read option. Secondary instances do not support
snapshots, and neither do databases with C<inplace_update_support> in any column family.

=head2 column_family

  my $cf = $db->column_family('users');

Returns the L<RocksDB::XS::ColumnFamily> with that name, or C<undef>.

=head2 column_families

  my @names = $db->column_families;

Names of the open column families.

=head2 create_column_family

  my $cf = $db->create_column_family('logs');
  my $cf = $db->create_column_family('logs', {write_buffer_size => 1048576});

Creates a column family with optional options on top of the database options.

=head2 drop_column_family

  $db->drop_column_family($db->column_family('logs'));

Drops a column family and all of its data. Its handles become unusable. Croaks while iterators of transactions
still exist.

=head2 name

  my $name = $db->name;    # "default"

The database object is also the default column family.

=head2 flush

  $db->flush;
  $db->flush({wait => 0});

Writes the in-memory data (memtables) of this column family to SST files. Data written with C<disable_wal> is only
safe after that, so call it on every L<column family|RocksDB::XS::ColumnFamily/"flush"> you wrote to.

=head2 flush_wal

  $db->flush_wal;
  $db->flush_wal(1);    # and sync

Writes the write-ahead log buffers to the file system.

=head2 compact_range

  $db->compact_range;
  $db->compact_range($start, $limit);    # either can be undef

Compacts a key range of this column family, all keys by default. Blocks until done. See
L<Compaction|https://github.com/facebook/rocksdb/wiki/Compaction>.
Fails with C<InvalidArgument> if C<$limit> sorts before C<$start>.
RocksDB's C API does not report whether the compaction itself failed. Afterwards C<property_int('rocksdb.background-errors')> is greater
than before if it did.

=head2 ingest

  $db->ingest(['data.sst']);
  $db->ingest(['data.sst'], {move_files => 1});

Ingests SST files made with L<RocksDB::XS::SstFileWriter>. Options: C<move_files>, C<snapshot_consistency>,
C<allow_global_seqno>, C<allow_blocking_flush> and C<ingest_behind>.

B<Only ingest files containing merges into column families with the same merge operator.> This cannot be checked, and
without one, reading the merged values can crash. Also see L</"delete_range"> for a problem with deleting ingested data
from them.

=head2 property

  print $db->property('rocksdb.stats');

Returns a string property, or C<undef> if unknown. See L<the list of
properties|https://github.com/facebook/rocksdb/blob/main/include/rocksdb/db.h>.

=head2 property_int

  my $keys = $db->property_int('rocksdb.estimate-num-keys');

Returns a numeric property, or C<undef> if unknown or not numeric.

=head2 approximate_sizes

  my $sizes = $db->approximate_sizes([[$start, $limit], ...]);

Returns the approximate size on disk of each key range, in bytes. Fails with C<InvalidArgument> if a C<$limit> sorts
before its C<$start>.

=head2 statistics

  print $db->statistics;

Returns the statistics collected with C<< statistics => 1 >>, or C<undef>. See
L<Statistics|https://github.com/facebook/rocksdb/wiki/Statistics>.

=head2 latest_sequence_number

  my $seq = $db->latest_sequence_number;

The sequence number of the most recent write.

=head2 checkpoint

  $db->checkpoint($dir);
  $db->checkpoint($dir, log_size_for_flush => 0);

Creates a consistent copy of the database in a new directory. Not supported by read-only and secondary instances,
their copies would lack all data the writer has not flushed yet.

=head2 try_catch_up_with_primary

  $secondary->try_catch_up_with_primary;

Makes a secondary instance catch up with the primary. With RocksDB older than 11.10, reads can be wrong afterwards if
the primary has flushed data in the meantime: merges are applied twice, or old values returned. The stored data is fine,
and opening the secondary again instead of catching up avoids it.

=head2 begin_transaction

  my $txn = $db->begin_transaction;
  my $txn = $db->begin_transaction({set_snapshot => 1, sync => 1});

Starts a L<RocksDB::XS::Transaction>. Options are the write options plus C<set_snapshot>, and for pessimistic
transactions C<lock_timeout>, C<expiration> (milliseconds) and C<deadlock_detect>.

C<set_snapshot> only affects conflict detection: writes by others since the start of the transaction then count as
conflicts. Reads still return the latest committed values. For reads from one point in time, pass a L</"snapshot"> to
each of them with the C<snapshot> read option. Like those, C<set_snapshot> is not supported with
C<inplace_update_support>. Pessimistic transactions started with it also refuse writes and C<get_for_update> in column
families with a merge operator, where RocksDB can crash.

=head2 close

  $db->close;

Closes the database and releases its lock. Databases are also closed automatically when the last object using
them goes away. Closing croaks while iterators, snapshots or transactions still use the database.

=head2 is_closed

  say 'closed' if $db->is_closed;

=head1 CLASS METHODS

=head2 list_column_families

  my @names = RocksDB::XS->list_column_families($path);

=head2 destroy

  RocksDB::XS->destroy($path);

Deletes a database and all of its files.

=head2 repair

  RocksDB::XS->repair($path);
  RocksDB::XS->repair($path, options => \%options);

Tries to recover as much data as possible from a damaged database. See
L<RocksDB Repairer|https://github.com/facebook/rocksdb/wiki/RocksDB-Repairer>.

Like L</"open">, it needs the merge operator if any column family uses one.

B<Copy the database first>, a repair can also lose data, without reporting an error:

=over 2

=item * Column families that were never flushed are lost. Their data is only in log files, which are moved to the
F<lost> directory inside the database.

=item * RocksDB applies C<options> to all column families. If they use different comparators, those that do not match
are rebuilt in the wrong order, and the database can no longer be opened with its real options.

=back

=head2 rocksdb_version

  say RocksDB::XS->rocksdb_version;    # "11.14.0"

The RocksDB version this module was built against.

=head1 OBJECT LIFETIME

Iterators, snapshots, transactions and column families keep their database open, so they can safely outlive the
variable holding the database. The database is closed when the last of them goes away, also during global
destruction, in whatever order Perl destroys objects.

=head1 FORK AND THREADS

Opening a database starts RocksDB's background threads, which do not survive C<fork>. So do L</"repair"> and
L</"destroy">. This has a few consequences that are easy to live with once known:

=over 2

=item * Open databases in the processes that use them. With a preforking server or job queue, open them in the
workers, after the fork.

=item * A forked child cannot use database handles from its parent, and cannot open databases of its own. Both
croak with an explanation, instead of hanging later.

=item * Forked children that do not use RocksDB are not affected and exit normally. To work around a RocksDB
problem, they skip C++ static destructors when exiting, after Perl itself has shut down normally.

=back

Objects are not shared with new ithreads, where they appear as C<undef>. Each thread can open its own databases.

=head1 LIMITATIONS

=over 2

=item * No Perl callbacks. Custom comparators, merge operators, compaction filters and event listeners would be
called from RocksDB's background threads, where Perl code cannot run. The built-in implementations can be selected
by name through options.

=item * No user-defined timestamps. Comparators that need them (with names ending in C<.u64ts>) are refused.

=item * On Perls without 64-bit integers, sequence numbers and sizes above 2**53 lose precision.

=item * RocksDB is found with C<pkg-config> or in common install prefixes. Set C<ROCKSDB_PREFIX> (or
C<ROCKSDB_INC> and C<ROCKSDB_LIB>) when running C<perl Makefile.PL> for other locations. Static libraries are only
used through C<pkg-config> with C<ROCKSDB_STATIC=1>.

=back

=head1 SEE ALSO

L<RocksDB wiki|https://github.com/facebook/rocksdb/wiki>, L<RocksDB C
API|https://github.com/facebook/rocksdb/blob/main/include/rocksdb/c.h>.

=head1 AUTHOR

Sebastian Riedel

=head1 COPYRIGHT AND LICENSE

Copyright (C) 2026, Sebastian Riedel.

This program is free software, you can redistribute it and/or modify it under the terms of the Artistic License
version 2.0.

=cut
