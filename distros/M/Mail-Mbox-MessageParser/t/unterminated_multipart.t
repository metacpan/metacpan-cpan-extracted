#!/usr/bin/perl

# A multipart message without a closing boundary must end at the next email.
# Before, the search for the closing boundary read the rest of the mailbox
# into memory, which stalled on very large mailboxes, and a later email with
# the same boundary took all the emails in between as part of this one.

use strict;
use warnings;

use Test::More;
use File::Spec::Functions qw(catfile);
use lib 't';
use Test::Utils;
use Mail::Mbox::MessageParser;

my $date = 'Mon Jan  1 00:00:00 2018';
my $boundary = '------------060109020902050405070010';

sub plain_email
{
  my $name = shift;
  return "From $name\@example.com $date\nSubject: $name\n\nPlain\n\n";
}

my $unterminated =
  "From a\@example.com $date\nSubject: unterminated\n" .
  "Content-Type: multipart/alternative;\n boundary=\"$boundary\"\n\n" .
  "--$boundary\nContent-Type: text/html; charset=us-ascii\n\n" .
  "<html></html>\n\n";

my $terminated =
  "From z\@example.com $date\nSubject: terminated\n" .
  "Content-Type: multipart/alternative; boundary=\"$boundary\"\n\n" .
  "--$boundary\nContent-Type: text/plain\n\nPart\n--$boundary--\n\n";

my $forwarded_mailbox =
  "From a\@example.com $date\nSubject: forwarded mailbox\n" .
  "Content-Type: multipart/mixed; boundary=\"xyz\"\n\n" .
  "--xyz\nContent-Type: text/plain\n\nTwo emails attached\n\n" .
  "--xyz\nContent-Type: message/rfc822; name=Mailbox\n\n" .
  plain_email('x') . plain_email('y') .
  "--xyz--\n\n";

my %mailboxes = (
  'unterminated, then plain emails' =>
    [$unterminated, map { plain_email("b$_") } 1..5],
  'unterminated, then one with the same boundary' =>
    [$unterminated, (map { plain_email("b$_") } 1..5), $terminated,
      plain_email('c')],
  'unterminated at the end of the mailbox' =>
    [plain_email('b'), $unterminated],
  'unterminated, then one email' =>
    [$unterminated, plain_email('b')],
  'a part holding a mailbox' =>
    [$forwarded_mailbox, plain_email('b')],
);

my @chunk_sizes = (1..40, 64, 65536);

plan tests => 2 * (keys %mailboxes) * @chunk_sizes + 1;

my $mailbox_filename = catfile($TEMPDIR, 'unterminated_multipart.mbox');

my $original_chunk_size = $Mail::Mbox::MessageParser::Config{'read_chunk_size'};
my $original_lookahead =
  $Mail::Mbox::MessageParser::Config{'max_multipart_lookahead'};

# A small lookahead, so that a few emails after an unterminated one are enough
# to end it, but large enough for the mailbox in a part.
$Mail::Mbox::MessageParser::Config{'max_multipart_lookahead'} = 100;

foreach my $name (sort keys %mailboxes)
{
  foreach my $endline ("\n", "\r\n")
  {
    my @emails = map { (my $e = $_) =~ s/\n/$endline/g; $e }
      @{ $mailboxes{$name} };

    write_binary($mailbox_filename, join('', @emails));

    foreach my $chunk_size (@chunk_sizes)
    {
      $Mail::Mbox::MessageParser::Config{'read_chunk_size'} = $chunk_size;

      my $label = $endline eq "\n" ? 'unix' : 'dos';
      is_deeply(read_emails($mailbox_filename), \@emails,
        "$name ($label, chunk size $chunk_size)");
    }
  }
}

$Mail::Mbox::MessageParser::Config{'read_chunk_size'} = $original_chunk_size;
$Mail::Mbox::MessageParser::Config{'max_multipart_lookahead'} =
  $original_lookahead;

# With the default settings, reading the unterminated email must not read
# the rest of a large mailbox.
{
  my @emails = ($unterminated,
    map { plain_email(sprintf 'b%06d', $_) } 1..100_000);
  my $mailbox = join('', @emails);

  write_binary($mailbox_filename, $mailbox);

  my $file_handle = FileHandle::Unget->new($mailbox_filename);
  my $folder_reader = new_reader($mailbox_filename, $file_handle);

  my $email = $folder_reader->read_next_email();
  my $amount_read = tell($file_handle);

  $file_handle->close();

  ok($$email eq $unterminated && $amount_read < length($mailbox) / 2,
    "The rest of a large mailbox is not read (read $amount_read of " .
    length($mailbox) . " bytes)");
}

sub new_reader
{
  my ($filename, $file_handle) = @_;

  my $folder_reader = Mail::Mbox::MessageParser->new({
    'file_name'    => $filename,
    'file_handle'  => $file_handle,
    'enable_cache' => 0,
    'enable_grep'  => 0,
  });
  die $folder_reader unless ref $folder_reader;

  return $folder_reader;
}

sub read_emails
{
  my $filename = shift;

  my $file_handle = FileHandle::Unget->new($filename);
  my $folder_reader = new_reader($filename, $file_handle);

  my @read;
  push @read, ${ $folder_reader->read_next_email() }
    until $folder_reader->end_of_file();

  $file_handle->close();

  return \@read;
}
