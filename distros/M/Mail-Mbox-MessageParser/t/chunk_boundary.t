#!/usr/bin/perl

# A "From " line that starts just before the end of a read chunk and ends
# after it must still start a new email.
# https://rt.cpan.org/Ticket/Display.html?id=130862

use strict;
use warnings;

use Test::More;
use File::Spec::Functions qw(catfile);
use lib 't';
use Test::Utils;
use Mail::Mbox::MessageParser;

my $chunk_size = $Mail::Mbox::MessageParser::Config{'read_chunk_size'};

my @cases;
foreach my $endline ("\n", "\r\n")
{
  foreach my $leading_email (0, 1)
  {
    foreach my $from_length (60, 150, 400)
    {
      foreach my $start (map { $chunk_size + $_ } -100, -50, -10, -1, 0, 1)
      {
        push @cases, [$endline, $leading_email, $from_length, $start];
      }
    }
  }
}

plan tests => scalar @cases;

my $mailbox_filename = catfile($TEMPDIR, 'chunk_boundary.mbox');

foreach my $case (@cases)
{
  my ($endline, $leading_email, $from_length, $start) = @$case;

  my @emails = Make_Emails($leading_email, $from_length, $start);
  s/\n/$endline/g foreach @emails;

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

  my $name = sprintf "%s line endings, %s, %d-character From line at byte %d",
    ($endline eq "\n" ? 'Unix' : 'DOS'),
    ($leading_email ? 'after another email' : 'second email'),
    $from_length, $start;

  is_deeply(\@read, \@emails, $name);
}

# ---------------------------------------------------------------------------

# Returns the emails of a mailbox whose last email's From line starts at byte
# $start (before any line ending conversion) and is $from_length characters
# long.
sub Make_Emails
{
  my ($leading_email, $from_length, $start) = @_;

  my @emails;

  push @emails, "From a\@example.com Mon Jan  1 00:00:00 2018\n" .
    "Subject: zero\n\nshort\n\n" if $leading_email;

  my $header = "From b\@example.com Mon Jan  1 00:00:00 2018\nSubject: one\n\n";
  my $length_so_far = length(join('', @emails)) + length($header);

  my $body = '';
  $body .= "A line of body text that is not a separator\n"
    while $length_so_far + length($body) < $start;
  $body = substr($body, 0, $start - $length_so_far - 1) . "\n";

  push @emails, "$header$body\n";

  my $address = ('x' x ($from_length - 40)) . '@example.com';
  push @emails, "From $address Mon Jan  1 00:00:00 2018\nSubject: two\n\nbody\n";

  return @emails;
}
