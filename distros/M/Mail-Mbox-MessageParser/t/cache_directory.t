#!/usr/bin/perl

# Test the cache directory: one cache file per mailbox, the warning for
# programs that pass a cache file name, and that a folder reader that stops
# early doesn't keep other mailboxes from being cached.

use strict;
use warnings;

use Test::More;
use lib 't';
use Test::Utils;
use Cwd;
use File::Spec;
use File::Temp;
use Mail::Mbox::MessageParser;
use Mail::Mbox::MessageParser::MetaInfo;

eval { require Storable; };

plan skip_all => 'Storable not installed' unless defined $Storable::VERSION;

plan tests => 27;

my $mail = read_binary('t/mailboxes/mailarc-1.txt');

my @mailboxes = map { "$TEMPDIR/cache_directory_mailbox_$_" } 1..3;
write_binary($_, $mail) foreach @mailboxes;

# ---------------------------------------------------------------------------

{
  my @warnings;
  local $SIG{__WARN__} = sub { push @warnings, @_ };

  my $result = Mail::Mbox::MessageParser::SETUP_CACHE({'file_name' => "$TEMPDIR/old_cache"});
  isnt($result, 'ok', 'A cache file name is refused');

  $result = Mail::Mbox::MessageParser::SETUP_CACHE({'file_name' => "$TEMPDIR/old_cache"});
  isnt($result, 'ok', 'A cache file name is refused again');

  is(scalar @warnings, 1, 'The warning is printed once');
  like($warnings[0], qr/directory/, 'The warning explains why');
}

# ---------------------------------------------------------------------------

my $cache_directory = File::Temp::tempdir(CLEANUP => 1) . '/cache/directory';

{
  my $result = Mail::Mbox::MessageParser::SETUP_CACHE({'directory' => $cache_directory});
  is($result, 'ok', 'Cache directory set up');
  ok(-d $cache_directory, 'Cache directory created');

  SKIP:
  {
    skip('No Unix permissions on Windows', 1) if $^O eq 'MSWin32';
    is((stat $cache_directory)[2] & oct(777), oct(700), 'Only its owner can use the cache directory');
  }
}

# ---------------------------------------------------------------------------

{
  Parse($_) foreach @mailboxes[0, 1];
  Mail::Mbox::MessageParser::MetaInfo::WRITE_CACHE();

  is(scalar CacheFiles(), 2, 'One cache file for each mailbox');

  my $cache_file = Mail::Mbox::MessageParser::MetaInfo::_CACHE_FILE($mailboxes[0]);
  ok(-f $cache_file, 'Cache file is named after the mailbox');

  my $data = Storable::retrieve($cache_file);
  is($data->{'file_name'}, Cwd::abs_path($mailboxes[0]), 'Cache file names its mailbox');

  my $relative_name = File::Spec->abs2rel($mailboxes[0]);
  is(Mail::Mbox::MessageParser::MetaInfo::_CACHE_FILE($relative_name), $cache_file,
    'A relative mailbox name uses the same cache file');

  ReadCache();
  is(Parse($mailboxes[0]), 'Cache', 'Cache file is read');
}

# ---------------------------------------------------------------------------

SKIP:
{
  # Several processes writing the same cache file at once. Each writes a
  # temporary file and renames it into place, so the cache file is always one
  # whole write.
  skip('Needs fork and Unix file semantics', 5) if $^O eq 'MSWin32';

  my $cache_file = Mail::Mbox::MessageParser::MetaInfo::_CACHE_FILE($mailboxes[0]);
  # Keep the old file open, so that its inode can't be reused
  open my $old_handle, '<', $cache_file or die "Can't open $cache_file: $!";
  my $inode = (stat $old_handle)[1];

  my @children;
  foreach (1..3)
  {
    my $pid = fork();
    die "Can't fork: $!" unless defined $pid;

    if ($pid == 0)
    {
      foreach (1..30)
      {
        Mail::Mbox::MessageParser::MetaInfo::_READ_ENTRY($mailboxes[0]);
        $Mail::Mbox::MessageParser::MetaInfo::_CACHE->{$mailboxes[0]}{'modified'} = 1;
        Mail::Mbox::MessageParser::MetaInfo::_WRITE_ENTRY($mailboxes[0]);
      }

      # Skip END blocks, which would write the cache and clean up File::Temp
      require POSIX;
      POSIX::_exit(0);
    }

    push @children, $pid;
  }

  waitpid($_, 0) foreach @children;

  isnt((stat $cache_file)[1], $inode, 'A new cache file replaces the old one');
  close $old_handle;
  is((stat $cache_file)[2] & oct(777), oct(600), 'Only its owner can read the cache file');

  my $data = eval { Storable::retrieve($cache_file) };
  ok(defined $data && @{ $data->{'entry'}{'emails'} } > 0,
    'Cache file is whole after writes at the same time');

  is(scalar(grep { /\.tmp$/ } CacheFiles()), 0, 'No temporary files are left');

  ReadCache();
  is(Parse($mailboxes[0]), 'Cache', 'Cache file is still used');
}

# ---------------------------------------------------------------------------

{
  # A folder reader that stops before the end of its mailbox
  Mail::Mbox::MessageParser::MetaInfo::CLEAR_CACHE();
  Parse($mailboxes[1]);
  ReadCache();

  my $stopped_reader = Mail::Mbox::MessageParser->new({
    'file_name' => $mailboxes[0],
    'enable_cache' => 1,
    'enable_grep' => 0,
  });
  $stopped_reader->read_next_email();

  is(Parse($mailboxes[1]), 'Cache', 'Another mailbox still uses its cache');
  is(Parse($mailboxes[2]), 'Perl', 'A new mailbox is parsed');

  ok(-f Mail::Mbox::MessageParser::MetaInfo::_CACHE_FILE($mailboxes[2]),
    'The new mailbox is cached as soon as it is read');
  ok(!exists $Mail::Mbox::MessageParser::MetaInfo::_CACHE->{$mailboxes[2]},
    'The new mailbox is dropped from memory once it is cached');

  Mail::Mbox::MessageParser::MetaInfo::WRITE_CACHE();

  ok(!-f Mail::Mbox::MessageParser::MetaInfo::_CACHE_FILE($mailboxes[0]),
    'The partly read mailbox is not cached');

  undef $stopped_reader;
}

# ---------------------------------------------------------------------------

{
  # Two cache readers of the same mailbox. The one that finishes first drops
  # the entry from memory, and the other one must still read every email.
  ReadCache();

  my @readers = map {
    Mail::Mbox::MessageParser->new({
      'file_name' => $mailboxes[2],
      'enable_cache' => 1,
      'enable_grep' => 0,
    })
  } 1..2;

  my $first_email = ${ $readers[1]->read_next_email() };

  1 while defined $readers[0]->read_next_email();

  ok(!exists $Mail::Mbox::MessageParser::MetaInfo::_CACHE->{$mailboxes[2]},
    'A finished cache reader drops the entry from memory');

  my $count = 1;
  $count++ while defined $readers[1]->read_next_email();

  is(ref $readers[1], 'Mail::Mbox::MessageParser::Cache',
    'The other reader keeps using the cache');
  is($count, $readers[0]->number(),
    'The other reader reads every email');
}

# ---------------------------------------------------------------------------

{
  Mail::Mbox::MessageParser::MetaInfo::CLEAR_CACHE();

  is(scalar CacheFiles(), 0, 'CLEAR_CACHE deletes the cache files');

  ReadCache();
  is(Parse($mailboxes[1]), 'Perl', 'Cleared cache is not used');
}

# ---------------------------------------------------------------------------

sub CacheFiles
{
  opendir my $directory_handle, $cache_directory or die $!;
  my @files = grep { !/^\./ } readdir $directory_handle;
  closedir $directory_handle;

  return @files;
}

# ---------------------------------------------------------------------------

# Forgets the cache in memory, so that it is read again from the cache files
sub ReadCache
{
  my $other_directory = File::Temp::tempdir(CLEANUP => 1);
  Mail::Mbox::MessageParser::SETUP_CACHE({'directory' => $other_directory});
  Mail::Mbox::MessageParser::SETUP_CACHE({'directory' => $cache_directory});
}

# ---------------------------------------------------------------------------

# Reads the whole mailbox, and returns the implementation that was chosen
sub Parse
{
  my $filename = shift;

  my $folder_reader = Mail::Mbox::MessageParser->new({
    'file_name' => $filename,
    'enable_cache' => 1,
    'enable_grep' => 0,
  });

  die $folder_reader unless ref $folder_reader;

  my ($implementation) = ref($folder_reader) =~ /(\w+)$/;

  $folder_reader->read_next_email() while !$folder_reader->end_of_file();

  return $implementation;
}
