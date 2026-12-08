#!/usr/bin/perl

# An email with a very long line, or data with no newlines at all, must not
# make the Perl implementation search the same data again after every read
# chunk. That made the time taken grow with the square of the line's length.

use strict;
use warnings;

use Test::More;
use File::Spec::Functions qw(catfile);
use lib 't';
use Test::Utils;
use Mail::Mbox::MessageParser;

my $line_length = 2_000_000;
my $chunk_size = $Mail::Mbox::MessageParser::Config{'read_chunk_size'};

my @cases;
foreach my $endline ("\n", "\r\n")
{
  # A long body line, a long line just before the next From line, and a
  # prologue that is one long line, which is read with no newline in the buffer
  push @cases, [$endline, $_] foreach qw(body before_from prologue);
}

plan tests => 2 * scalar @cases;

my $mailbox_filename = catfile($TEMPDIR, 'long_line.mbox');

my $chunks_read;
{
  no warnings 'redefine';
  my $read_chunk = \&Mail::Mbox::MessageParser::Perl::_read_chunk;
  *Mail::Mbox::MessageParser::Perl::_read_chunk =
    sub { $chunks_read++; return $read_chunk->(@_) };
}

foreach my $case (@cases)
{
  my ($endline, $where) = @$case;

  my ($prologue, @emails) = Make_Mailbox($where);
  s/\n/$endline/g foreach $prologue, @emails;

  write_binary($mailbox_filename, join('', $prologue, @emails));

  # The prologue is read when the folder reader is made
  $chunks_read = 0;

  my $file_handle = FileHandle::Unget->new($mailbox_filename);
  my $folder_reader = Mail::Mbox::MessageParser->new({
    'file_name'    => $mailbox_filename,
    'file_handle'  => $file_handle,
    'enable_cache' => 0,
    'enable_grep'  => 0,
    # A mailbox that starts with a prologue doesn't look like one
    'force_processing' => ($where eq 'prologue' ? 1 : 0),
  });
  die $folder_reader unless ref $folder_reader;

  my @read;
  push @read, ${ $folder_reader->read_next_email() }
    until $folder_reader->end_of_file();

  $file_handle->close();

  my %descriptions = (
    'body'        => 'long line in the body',
    'before_from' => 'long line just before the next From line',
    'prologue'    => 'one long line of prologue',
  );
  my $name = sprintf "%s line endings, %s",
    ($endline eq "\n" ? 'Unix' : 'DOS'), $descriptions{$where};

  is_deeply(\@read, \@emails, "$name: emails");

  # Reading one chunk at a time would take $line_length / $chunk_size chunks
  cmp_ok($chunks_read, '<', $line_length / $chunk_size / 2,
    "$name: chunks read");
}

# ---------------------------------------------------------------------------

sub Make_Mailbox
{
  my $where = shift;

  my $long_line = 'x' x $line_length;

  my $prologue = $where eq 'prologue' ? "$long_line\n" : '';

  my @emails;

  if ($where eq 'body')
  {
    push @emails, "From a\@example.com Mon Jan  1 00:00:00 2018\n" .
      "Subject: one\n\n$long_line\nmore text\n\n";
  }
  elsif ($where eq 'before_from')
  {
    push @emails, "From a\@example.com Mon Jan  1 00:00:00 2018\n" .
      "Subject: one\n\n$long_line\n\n";
  }

  push @emails, "From b\@example.com Mon Jan  1 00:00:00 2018\n" .
    "Subject: two\n\nbody\n";

  return $prologue, @emails;
}
