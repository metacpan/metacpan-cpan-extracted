use strict;
use warnings;
use Test::More;

use Config;
use File::Temp qw(tempdir);
use RocksDB::XS;

plan skip_all => 'fork is not available' unless $Config{d_fork};

my $dir = tempdir(CLEANUP => 1);

# Forks, runs $code in the child and returns (exit status, signal, everything the child printed)
sub in_child {
  my $code = shift;
  pipe my $reader, my $writer or die "pipe: $!";
  my $pid = fork;
  die "fork: $!" unless defined $pid;
  unless ($pid) {
    close $reader;
    open STDOUT, '>&', $writer or die "dup: $!";
    open STDERR, '>&', $writer or die "dup: $!";
    $code->();
    exit 0;
  }
  close $writer;
  local $SIG{ALRM} = sub { kill 'KILL', $pid; die "child hangs\n" };
  alarm 60;
  my $output = do { local $/; <$reader> };
  $output =~ s/CreateIOUring failed.*\n//g;    # RocksDB prints this in containers that do not allow io_uring
  waitpid $pid, 0;
  alarm 0;
  return ($? >> 8, $? & 127, $output);
}

subtest 'children exit normally before any database was opened' => sub {
  my ($exit, $signal, $output) = in_child(sub { print 'hello'; exit 3 });
  is_deeply [$exit, $signal, $output], [3, 0, 'hello'], 'normal exit';
};

my $db = RocksDB::XS->open("$dir/db", options => {create_if_missing => 1});
$db->put('a', 1);
my $it   = $db->iterator;
my $snap = $db->snapshot;
my $sst  = RocksDB::XS::SstFileWriter->new;
my $be   = RocksDB::XS::BackupEngine->open("$dir/backups");

subtest 'children that do not use RocksDB exit normally' => sub {
  my ($exit, $signal, $output) = in_child(sub { print "unflushed output"; exit 0 });
  is_deeply [$exit, $signal, $output], [0, 0, 'unflushed output'], 'clean exit, output flushed';

  ($exit, $signal, $output) = in_child(sub { print 'x'; exit 42 });
  is_deeply [$exit, $signal, $output], [42, 0, 'x'], 'exit status is kept';

  # Without a reset the exit status is a leftover $! or $?, which differs between versions of Perl
  ($exit, $signal, $output) = in_child(sub { $! = $? = 0; die "oops\n" });
  is_deeply [$exit, $signal, $output], [255, 0, "oops\n"], 'die';

  ($exit, $signal, $output) = in_child(sub {
    eval 'END { print "end block ran"; $? = 7 } 1' or die $@;
    exit 0;
  });
  is_deeply [$exit, $signal, $output], [7, 0, 'end block ran'], 'END blocks run and can change $?';

  ($exit, $signal, $output) = in_child(sub {
    my $grandchild = fork // die "fork: $!";
    exit 5 unless $grandchild;
    waitpid $grandchild, 0;
    print 'grandchild:' . ($? >> 8);
  });
  is_deeply [$exit, $signal, $output], [0, 0, 'grandchild:5'], 'grandchildren too';
};

subtest 'children cannot use inherited handles' => sub {
  my ($exit, $signal, $output) = in_child(sub {
    for my $case (
      [database      => sub { $db->get('a') }],
      [iterator      => sub { $it->seek_to_first }],
      [close         => sub { $db->close }],
      [sst           => sub { $sst->open("$dir/child.sst") }],
      [backup        => sub { $be->backup_info }],
      [backup_create => sub { $be->create_new_backup($db) }]
      )
    {
      my ($name, $code) = @$case;
      eval { $code->() };
      print "$name:" . ($@ =~ /another process/ ? 'refused' : "unexpected: $@") . "\n";
    }
  });
  is_deeply [$exit, $signal], [0, 0], 'clean exit';
  is $output, join('', map {"$_:refused\n"} qw(database iterator close sst backup backup_create)), 'all refused';
};

subtest 'children cannot open databases' => sub {
  my ($exit, $signal, $output) = in_child(sub {
    eval { RocksDB::XS->open("$dir/child", options => {create_if_missing => 1}) };
    print $@ =~ /background threads do not survive fork/ ? 'refused' : "unexpected: $@";
  });
  is_deeply [$exit, $signal, $output], [0, 0, 'refused'], 'clear error instead of a hang';
  ok !-e "$dir/child", 'nothing was created';
};

subtest 'parent is unaffected' => sub {
  $db->put('b', 2);
  is $db->get('b'), 2, 'writes';
  $it->seek_to_first;
  is $it->key, 'a', 'iterator';
  $db->put("k$_", 'x' x 1000) for 1 .. 1000;
  $db->flush;
  pass 'background work still runs';
  undef $it;
  undef $snap;
  $db->close;
  ok(RocksDB::XS->open("$dir/db"), 'closed normally');
};

subtest 'repair and destroy start background threads too' => sub {
  my $code = <<'EOF';
my ($method, $path) = @ARGV;
RocksDB::XS->$method($path);
for my $open (0, 1) {
  my $pid = fork // die "fork: $!";
  unless ($pid) {
    alarm 10;
    if ($open) {
      my $db = eval { RocksDB::XS->open("$path-child", options => {create_if_missing => 1}) };
      exit($@ =~ /do not survive fork/ ? 4 : 5);
    }
    exit 3;
  }
  waitpid $pid, 0;
  print $? >> 8, '/', $? & 127, "\n";
}
EOF
  for my $method (qw(repair destroy)) {
    RocksDB::XS->open("$dir/$method", options => {create_if_missing => 1})->put('a', 1);
    open my $fh, '-|', $^X, (map {"-I$_"} @INC), '-MRocksDB::XS', '-e', $code, $method, "$dir/$method" or die $!;
    is join('', grep { !/^CreateIOUring failed/ } <$fh>), "3/0\n4/0\n", "$method: clean exit and clear error";
  }
};

subtest 'a failed open with bad options does not start them' => sub {
  my $code = <<'EOC';
my $path = shift;
eval { RocksDB::XS->open($path, options => {bogus => 1}) };
my $pid = fork // die "fork: $!";
unless ($pid) {
  alarm 10;
  my $db = eval { RocksDB::XS->open($path, options => {create_if_missing => 1}) };
  print $@ || "opened\n";
  exit 0;
}
waitpid $pid, 0;
EOC
  open my $fh, '-|', $^X, (map {"-I$_"} @INC), '-MRocksDB::XS', '-e', $code, "$dir/failed" or die $!;
  is join('', grep { !/^CreateIOUring failed/ } <$fh>), "opened\n", 'child can open databases';
};

done_testing;
