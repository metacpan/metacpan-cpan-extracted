#!/usr/bin/perl

# Test that the Content-Length of a multipart email with no closing boundary is counted from the start of the body

use strict;
use warnings;

use Test::More tests => 1;

use lib 't';
use Mail::Mbox::MessageParser;
use Test::Utils;

# A "From " line inside a part, after a blank line, near the end of the body. Content-Length says it's part of the
# email.
my $body = "--B\n" .
  "Content-Type: text/plain\n" .
  "\n" .
  "First part\n" .
  "\n" .
  "From someone Sat Jan  1 00:00:00 2000\n" .
  ("Quoted line\n" x 10) .
  "--B\n" .
  "Content-Type: text/plain\n" .
  "\n" .
  "Second part, with no closing boundary\n";

my $mailbox = "From a\@example.com Sat Jan  1 00:00:00 2000\n" .
  "Subject: Content-Length\n" .
  'X-Padding: ' . ('x' x 300) . "\n" .
  "Content-Type: multipart/mixed; boundary=\"B\"\n" .
  'Content-Length: ' . length($body) . "\n" .
  "\n" .
  $body;

my $file_name = "$TEMPDIR/content_length.txt";
write_binary($file_name, $mailbox);

my $folder_reader = Mail::Mbox::MessageParser->new({
  'file_name' => $file_name,
  'enable_cache' => 0,
  'enable_grep' => 0,
});
die $folder_reader unless ref $folder_reader;

my @emails;
push @emails, ${$folder_reader->read_next_email()} until $folder_reader->end_of_file();

is_deeply(\@emails, [$mailbox], 'The email is read whole');
