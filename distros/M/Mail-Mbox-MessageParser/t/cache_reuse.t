#!/usr/bin/perl

# Test that the cache is versioned, that it is reused when a mailbox is
# appended to, and that cached emails that don't match the mailbox are noticed.

use strict;
use warnings;

use Test::More;
use lib 't';
use Test::Utils;
use File::Temp;
use Mail::Mbox::MessageParser;
use Mail::Mbox::MessageParser::MetaInfo;

eval { require Storable; };

plan skip_all => 'Storable not installed' unless defined $Storable::VERSION;

plan tests => 86;

my $mailbox_filename = "$TEMPDIR/cache_reuse_mailbox";
my $cache_directory = File::Temp::tempdir(CLEANUP => 1);

Mail::Mbox::MessageParser::SETUP_CACHE({'directory' => $cache_directory});

foreach my $source_filename ('t/mailboxes/mailarc-1.txt', 't/mailboxes/mailarc-1-dos.txt')
{
  print "Testing $source_filename\n";

  TestMailbox($source_filename);
}

# ---------------------------------------------------------------------------

sub TestMailbox
{
  my $source_filename = shift;

  my $mail = read_binary($source_filename);

  # Split the mailbox before its last email
  my ($nl) = $mail =~ /(\r?\n)/;
  my ($first_part, $second_part) = $mail =~ /\A(.*$nl$nl)(From .*)\z/s;
  die "Couldn't split $source_filename" unless defined $second_part;

  my $expected = Parse($source_filename, 0);

  # ---------------------------------------------------------------------------

  {
    write_binary($mailbox_filename, $mail);

    my $result = Parse($mailbox_filename, 1);
    is($result->{'implementation'}, 'Perl', 'First read fills the cache');

    ReloadCache();

    $result = Parse($mailbox_filename, 1);
    is($result->{'implementation'}, 'Cache', 'Second read uses the cache');
    is_deeply($result->{'emails'}, $expected->{'emails'}, 'Cached emails are right');
  }

  # ---------------------------------------------------------------------------

  {
    # A cache made by another version is ignored
    my $cache_filename = Mail::Mbox::MessageParser::MetaInfo::_CACHE_FILE($mailbox_filename);
    my $data = Storable::retrieve($cache_filename);
    $data->{'module_version'} = '0.01';
    Storable::store($data, $cache_filename);

    ReloadCache();

    my $result = Parse($mailbox_filename, 1);
    is($result->{'implementation'}, 'Perl', 'Cache from another version is ignored');
    is_deeply($result->{'emails'}, $expected->{'emails'}, 'Emails are right');

    # So is a cache in the old format, which had no version
    Mail::Mbox::MessageParser::MetaInfo::WRITE_CACHE();
    Storable::store({ $mailbox_filename => { 'size' => 0 } }, $cache_filename);

    ReadCache();

    $result = Parse($mailbox_filename, 1);
    is($result->{'implementation'}, 'Perl', 'Cache without a version is ignored');

    ReloadCache();

    $result = Parse($mailbox_filename, 1);
    is($result->{'implementation'}, 'Cache', 'New cache is used');
  }

  # ---------------------------------------------------------------------------

  {
    # Appending to the mailbox keeps the cached emails
    write_binary($mailbox_filename, $first_part);
    Parse($mailbox_filename, 1);
    ReloadCache();

    AppendToMailbox($second_part);

    my $result = Parse($mailbox_filename, 1);
    is($result->{'implementation'}, 'Cache', 'Appended mailbox uses the cache');
    is_deeply($result->{'emails'}, $expected->{'emails'}, 'Emails of the appended mailbox are right');
    ok(-f Mail::Mbox::MessageParser::MetaInfo::_CACHE_FILE($mailbox_filename), 'Cache is written at the end of the mailbox');

    ReloadCache();

    $result = Parse($mailbox_filename, 1);
    is($result->{'implementation'}, 'Cache', 'Cache covers the new emails');
    is_deeply($result->{'emails'}, $expected->{'emails'}, 'Emails from the updated cache are right');
    is($result->{'switched'}, 0, 'Cache covers the whole mailbox');
  }

  # ---------------------------------------------------------------------------

  {
    # The new data can continue the last cached email, which is parsed again
    write_binary($mailbox_filename, $first_part);
    Parse($mailbox_filename, 1);
    ReloadCache();

    AppendToMailbox("More text for the last email$nl$nl$second_part");

    my $result = Parse($mailbox_filename, 1);
    is($result->{'implementation'}, 'Cache', 'Last email continued: uses the cache');
    is_deeply($result->{'emails'}, Parse($mailbox_filename, 0)->{'emails'}, 'Last email continued: emails are right');
  }

  # ---------------------------------------------------------------------------

  {
    # The mail server may write the blank line before the new email
    my $no_blank_line = $first_part;
    $no_blank_line =~ s/$nl$nl\z/$nl/;

    write_binary($mailbox_filename, $no_blank_line);
    Parse($mailbox_filename, 1);
    ReloadCache();

    AppendToMailbox("$nl$second_part");

    my $result = Parse($mailbox_filename, 1);
    is($result->{'implementation'}, 'Cache', 'Blank line written with the new email: uses the cache');
    is_deeply($result->{'emails'}, $expected->{'emails'}, 'Blank line written with the new email: emails are right');

    # Without a blank line, the Perl implementation doesn't start a new email
    write_binary($mailbox_filename, $no_blank_line);
    Parse($mailbox_filename, 1);
    ReloadCache();

    AppendToMailbox($second_part);

    $result = Parse($mailbox_filename, 1);
    is($result->{'implementation'}, 'Cache', 'No blank line: uses the cache');
    is_deeply($result->{'emails'}, Parse($mailbox_filename, 0)->{'emails'}, 'No blank line: emails are right');
  }

  # ---------------------------------------------------------------------------

  {
    # An email that was only partly written when it was cached is read again
    # once the rest is written
    write_binary($mailbox_filename, $first_part . substr($second_part, 0, 100));
    Parse($mailbox_filename, 1);
    ReloadCache();

    AppendToMailbox(substr($second_part, 100));

    my $result = Parse($mailbox_filename, 1);
    is($result->{'implementation'}, 'Cache', 'Partly written email: uses the cache');
    is_deeply($result->{'emails'}, $expected->{'emails'}, 'Partly written email: emails are right');

    ReloadCache();

    $result = Parse($mailbox_filename, 1);
    is($result->{'switched'}, 0, 'Partly written email: cache is complete');
    is_deeply($result->{'emails'}, $expected->{'emails'}, 'Partly written email: cached emails are right');
  }

  # ---------------------------------------------------------------------------

  {
    # Shortening an email and appending another one is noticed when the
    # cached emails no longer match the mailbox
    write_binary($mailbox_filename, $first_part);
    Parse($mailbox_filename, 1);
    ReloadCache();

    my @emails = map { $_->[4] } @{ Parse($mailbox_filename, 0)->{'emails'} };
    $emails[1] =~ s/\A([^\n]*\n)[^\n]*\n/$1/ or die;
    write_binary($mailbox_filename,
      $expected->{'prologue'} . join('', @emails) . $second_part);

    my $result = Parse($mailbox_filename, 1);
    is($result->{'implementation'}, 'Cache', 'Shortened email: starts with the cache');
    is($result->{'switched'}, 1, 'Shortened email: switches to Perl');
    is_deeply($result->{'emails'}, Parse($mailbox_filename, 0)->{'emails'}, 'Shortened email: emails are right');

    ReloadCache();

    $result = Parse($mailbox_filename, 1);
    is($result->{'switched'}, 0, 'Shortened email: cache was fixed');
    is_deeply($result->{'emails'}, Parse($mailbox_filename, 0)->{'emails'}, 'Shortened email: fixed cache is right');
  }

  # ---------------------------------------------------------------------------

  {
    # A cached email that doesn't end where the next email starts is noticed,
    # and the Perl implementation takes over
    write_binary($mailbox_filename, $mail);
    Parse($mailbox_filename, 1);
    ReloadCache();

    Mail::Mbox::MessageParser::MetaInfo::_READ_ENTRY($mailbox_filename);
    $Mail::Mbox::MessageParser::MetaInfo::_CACHE->{$mailbox_filename}{'emails'}[2]{'length'}++;

    my $result = Parse($mailbox_filename, 1);
    is($result->{'implementation'}, 'Cache', 'Bad cache entry: starts with the cache');
    is($result->{'switched'}, 1, 'Bad cache entry: switches to Perl');
    is_deeply($result->{'emails'}, $expected->{'emails'}, 'Bad cache entry: emails are right');

    ReloadCache();

    $result = Parse($mailbox_filename, 1);
    is($result->{'implementation'}, 'Cache', 'Bad cache entry: cache was fixed');
    is($result->{'switched'}, 0, 'Bad cache entry: fixed cache covers the mailbox');
    is_deeply($result->{'emails'}, $expected->{'emails'}, 'Bad cache entry: fixed cache is right');
  }

  # ---------------------------------------------------------------------------

  {
    # Same for the last email, which must end at the end of the mailbox
    Mail::Mbox::MessageParser::MetaInfo::_READ_ENTRY($mailbox_filename);
    $Mail::Mbox::MessageParser::MetaInfo::_CACHE->{$mailbox_filename}{'emails'}[-1]{'length'}--;

    my $result = Parse($mailbox_filename, 1);
    is($result->{'switched'}, 1, 'Short last email: switches to Perl');
    is_deeply($result->{'emails'}, $expected->{'emails'}, 'Short last email: emails are right');
  }

  # ---------------------------------------------------------------------------

  {
    # A prologue of the wrong length is noticed before anything is returned, and
    # the mailbox is parsed again
    write_binary($mailbox_filename, $mail);
    Parse($mailbox_filename, 1);
    ReloadCache();

    Mail::Mbox::MessageParser::MetaInfo::_READ_ENTRY($mailbox_filename);
    $Mail::Mbox::MessageParser::MetaInfo::_CACHE->{$mailbox_filename}{'emails'}[0]{'offset'} += 3;

    my $result = Parse($mailbox_filename, 1);
    is($result->{'implementation'}, 'Perl', 'Bad prologue length: parsed again');
    is_deeply($result->{'emails'}, $expected->{'emails'}, 'Bad prologue length: emails are right');
    is($result->{'prologue'}, $expected->{'prologue'}, 'Bad prologue length: prologue is right');

    ReloadCache();

    $result = Parse($mailbox_filename, 1);
    is($result->{'implementation'}, 'Cache', 'Bad prologue length: cache was made again');
    is($result->{'switched'}, 0, 'Bad prologue length: new cache is right');
  }

  # ---------------------------------------------------------------------------

  {
    # A mailbox can be appended to more than once
    write_binary($mailbox_filename, $first_part);
    Parse($mailbox_filename, 1);
    ReloadCache();

    # The mailbox must end with a blank line for the next email to start
    AppendToMailbox("$second_part$nl");
    Parse($mailbox_filename, 1);
    ReloadCache();

    AppendToMailbox($second_part);

    my $result = Parse($mailbox_filename, 1);
    is($result->{'implementation'}, 'Cache', 'Appended twice: uses the cache');
    is_deeply($result->{'emails'}, Parse($mailbox_filename, 0)->{'emails'}, 'Appended twice: emails are right');
  }
}

# ---------------------------------------------------------------------------

# Writes the cache, and reads it back as a new run would
sub ReloadCache
{
  Mail::Mbox::MessageParser::MetaInfo::WRITE_CACHE();
  ReadCache();
}

# ---------------------------------------------------------------------------

# Forgets the cache in memory, so that it is read again from the cache files
sub ReadCache
{
  # Setting up another directory and then this one again starts over
  my $other_directory = File::Temp::tempdir(CLEANUP => 1);
  Mail::Mbox::MessageParser::SETUP_CACHE({'directory' => $other_directory});
  Mail::Mbox::MessageParser::SETUP_CACHE({'directory' => $cache_directory});
}

# ---------------------------------------------------------------------------

sub AppendToMailbox
{
  my $text = shift;

  write_binary($mailbox_filename, read_binary($mailbox_filename) . $text);
}

# ---------------------------------------------------------------------------

# Reads the whole mailbox. Returns the implementation that was chosen, whether
# it switched to another one, the prologue, and each email with its number,
# line number, offset and length.
sub Parse
{
  my $filename = shift;
  my $enable_cache = shift;

  my $folder_reader = Mail::Mbox::MessageParser->new({
    'file_name' => $filename,
    'enable_cache' => $enable_cache,
    'enable_grep' => 0,
  });

  die $folder_reader unless ref $folder_reader;

  my ($implementation) = ref($folder_reader) =~ /(\w+)$/;

  my @emails;

  while (!$folder_reader->end_of_file())
  {
    my $email = $folder_reader->read_next_email();

    push @emails, [ $folder_reader->number, $folder_reader->line_number,
      $folder_reader->offset, $folder_reader->length, $$email ];
  }

  my ($final_implementation) = ref($folder_reader) =~ /(\w+)$/;

  return {
    'implementation' => $implementation,
    'switched' => $final_implementation eq $implementation ? 0 : 1,
    'prologue' => $folder_reader->prologue,
    'emails' => \@emails,
  };
}
