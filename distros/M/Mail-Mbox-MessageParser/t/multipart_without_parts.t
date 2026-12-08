#!/usr/bin/perl

# A message whose Content-Type says multipart, but which has no parts, must
# not swallow the emails after it.
# https://rt.cpan.org/Ticket/Display.html?id=19817

use strict;
use warnings;

use Test::More;
use File::Spec::Functions qw(catfile);
use lib 't';
use Test::Utils;
use Mail::Mbox::MessageParser;

my $date = 'Mon Jan  1 00:00:00 2018';

my %mailboxes = (
  'multipart without parts' => [
    "From a\@example.com $date\nSubject: one\n" .
      "Content-Type: Multipart/Mixed; boundary=\"xyz\"\n\nNo parts here\n\n",
    "From b\@example.com $date\nSubject: two\n\nPlain\n\n",
  ],
  'multipart without parts, then one with the same boundary' => [
    "From a\@example.com $date\nSubject: one\n" .
      "Content-Type: Multipart/Mixed; boundary=\"xyz\"\n\nNo parts here\n\n",
    "From b\@example.com $date\nSubject: two\n\nPlain\n\n",
    "From c\@example.com $date\nSubject: three\n" .
      "Content-Type: multipart/mixed; boundary=\"xyz\"\n\n" .
      "--xyz\nContent-Type: text/plain\n\nPart\n--xyz--\n\n",
    "From d\@example.com $date\nSubject: four\n\nPlain\n",
  ],
  'multipart with a From line inside a part' => [
    "From a\@example.com $date\nSubject: one\n" .
      "Content-Type: multipart/mixed; boundary=\"xyz\"\n\n" .
      "This is a multi-part message in MIME format.\n\n" .
      "--xyz\nContent-Type: message/rfc822\n\n" .
      "From x\@example.com $date\nSubject: inner\n\nInner\n\n" .
      "--xyz--\n\n",
    "From b\@example.com $date\nSubject: two\n\nPlain\n",
  ],
);

plan tests => scalar keys %mailboxes;

my $mailbox_filename = catfile($TEMPDIR, 'multipart_without_parts.mbox');

foreach my $name (sort keys %mailboxes)
{
  my @emails = @{ $mailboxes{$name} };

  write_binary($mailbox_filename, join('', @emails));

  my $file_handle = FileHandle::Unget->new($mailbox_filename);
  my $folder_reader = Mail::Mbox::MessageParser->new({
    'file_name'    => $mailbox_filename,
    'file_handle'  => $file_handle,
    'enable_cache' => 0,
    'enable_grep'  => 0,
  });
  die $folder_reader unless ref $folder_reader;

  my @read;
  push @read, ${ $folder_reader->read_next_email() }
    until $folder_reader->end_of_file();

  $file_handle->close();

  is_deeply(\@read, \@emails, $name);
}
