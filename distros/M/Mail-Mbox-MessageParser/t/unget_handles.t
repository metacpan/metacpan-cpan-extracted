#!/usr/bin/perl

# Mailboxes read the same through a plain file handle, a pipe and a FileHandle::Unget. The parser pushes back what it
# reads to find a mailbox's type and line ending: with perl's own ungetc from 5.10 on, and with FileHandle::Unget
# before that or when given one.

use strict;
use warnings;

use FileHandle;
use Test::More;
use Mail::Mbox::MessageParser;

my $mailbox = 't/mailboxes/mailarc-1.txt';

# The emails of a mailbox, read with the Perl implementation
sub read_emails
{
  my $file_handle = shift;

  my $reader = Mail::Mbox::MessageParser->new({
    'file_name' => $mailbox,
    'file_handle' => $file_handle,
    'enable_cache' => 0,
    'enable_grep' => 0,
  });

  die $reader unless ref $reader;

  my @emails;
  push @emails, ${$reader->read_next_email()} until $reader->end_of_file();

  return \@emails;
}

my $expected = read_emails(FileHandle->new($mailbox));
ok(scalar @$expected > 1, 'a plain file handle reads the emails');

# In binary mode, so that Windows doesn't turn the line endings into CRLF
my $pipe = FileHandle->new(qq{"$^X" -e "binmode STDIN; binmode STDOUT; print while <STDIN>" < "$mailbox" |});
is_deeply(read_emails($pipe), $expected, 'a pipe reads the same emails');

SKIP:
{
  skip('FileHandle::Unget is not installed', 1) unless eval { require FileHandle::Unget; 1 };

  is_deeply(read_emails(FileHandle::Unget->new($mailbox)), $expected, 'a FileHandle::Unget reads the same emails');
}

done_testing();
