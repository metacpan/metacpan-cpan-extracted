#!/usr/bin/perl

# A dos line ending ("\r\n") that is split between two read chunks must still
# be found. Before, the search after reading more data started at the "\n",
# so a header whose blank line started with the "\r" at the end of a chunk
# ran on into the next email, and the two were merged.

use strict;
use warnings;

use Test::More;
use File::Spec::Functions qw(catfile);
use lib 't';
use Test::Utils;
use Mail::Mbox::MessageParser;

my $date = 'Mon Jan  1 00:00:00 2018';

my @emails = map {
  "From $_\@example.com $date\r\nSubject: $_\r\n\r\nBody of $_\r\n\r\n"
} map { "x" x $_ } 1..50;

my @chunk_sizes = (1..100);

plan tests => scalar @chunk_sizes;

my $mailbox_filename = catfile($TEMPDIR, 'dos_chunk_boundary.mbox');
write_binary($mailbox_filename, join('', @emails));

my $original_chunk_size = $Mail::Mbox::MessageParser::Config{'read_chunk_size'};

foreach my $chunk_size (@chunk_sizes)
{
  $Mail::Mbox::MessageParser::Config{'read_chunk_size'} = $chunk_size;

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

  is_deeply(\@read, \@emails, "chunk size $chunk_size");
}

$Mail::Mbox::MessageParser::Config{'read_chunk_size'} = $original_chunk_size;
