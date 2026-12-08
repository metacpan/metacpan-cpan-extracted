#!/usr/bin/perl

# Test that the read buffer doesn't keep growing while multipart emails are
# read. It used to hold all the emails since the last time that the search
# for the start of the next email ran out of data, which made multipart
# emails several times slower to parse.

use strict;
use warnings;

use Test::More tests => 2;
use lib 't';
use Test::Utils;
use Mail::Mbox::MessageParser;
use Mail::Mbox::MessageParser::Config;

my $mailbox_filename = "$TEMPDIR/multipart_buffer_mailbox";

my $mailbox = '';
my $body = join('', map { "Line $_ of the part.\n" } 1..40);

foreach my $number (1..200)
{
  my $boundary = "boundary-$number";

  $mailbox .= <<"EOF";
From user$number\@example.com Mon Dec  7 10:00:00 2026
From: user$number\@example.com
Subject: Message $number
MIME-Version: 1.0
Content-Type: multipart/mixed; boundary="$boundary"

--$boundary
Content-Type: text/plain

$body
--$boundary
Content-Type: text/plain

$body
--$boundary--

EOF
}

write_binary($mailbox_filename, $mailbox);

local $Mail::Mbox::MessageParser::Config{'read_chunk_size'} = 4096;

my $folder_reader = Mail::Mbox::MessageParser->new({
  'file_name' => $mailbox_filename,
  'enable_cache' => 0,
  'enable_grep' => 0,
});

die $folder_reader unless ref $folder_reader;

my $emails = 0;
my $largest_buffer = 0;

while (!$folder_reader->end_of_file())
{
  $folder_reader->read_next_email();
  $emails++;

  my $buffer_length = length($folder_reader->{'READ_BUFFER'});
  $largest_buffer = $buffer_length if $buffer_length > $largest_buffer;
}

is($emails, 200, 'Read all the emails');

# A chunk of returned emails, plus the email being read and the chunk after it
cmp_ok($largest_buffer, '<', 4 * 4096, 'Read buffer stays small');
