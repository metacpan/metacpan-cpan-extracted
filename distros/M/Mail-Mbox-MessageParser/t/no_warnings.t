#!/usr/bin/perl

# Test that reading the test mailboxes gives no warnings, with each of the
# implementations. Users once saw thousands of "Use of uninitialized value"
# warnings from the grep implementation during the tests (RT 13134).

use strict;
use warnings;

use File::Temp qw(tempfile);
use Test::More;
use lib 't';
use Mail::Mbox::MessageParser;
use Mail::Mbox::MessageParser::Config;
use Test::Utils;
use FileHandle;

eval { require Storable; };

my @files = grep { $_ ne 't/mailboxes/vm-emacs.txt' } <t/mailboxes/*.txt>;

plan (tests => 3 * scalar (@files));

foreach my $filename (@files)
{
  TestImplementation($filename, 0, 0);

  SKIP:
  {
    skip('Storable not installed', 1) unless defined $Storable::VERSION;

    InitializeCache($filename);

    TestImplementation($filename, 1, 0);
  }

  SKIP:
  {
    skip('GNU grep not available', 1)
      unless defined $Mail::Mbox::MessageParser::Config{'programs'}{'grep'};

    TestImplementation($filename, 0, 1);
  }
}

# ---------------------------------------------------------------------------

sub TestImplementation
{
  my $filename = shift;
  my $enable_cache = shift;
  my $enable_grep = shift;

  my @warnings;
  local $SIG{__WARN__} = sub { push @warnings, @_ };

  my $filehandle = FileHandle->new($filename);

  my $cache_fn = File::Temp::tempdir(CLEANUP => 1);
  Mail::Mbox::MessageParser::SETUP_CACHE({'directory' => $cache_fn})
    if $enable_cache;

  my $folder_reader = Mail::Mbox::MessageParser->new( {
    'file_name' => $filename,
    'file_handle' => $filehandle,
    'enable_cache' => $enable_cache,
    'enable_grep' => $enable_grep,
  } );

  die $folder_reader unless ref $folder_reader;

  # Use every accessor, since any of them could warn
  until ($folder_reader->end_of_file())
  {
    my $email = $folder_reader->read_next_email();
    my @info = ($folder_reader->number(), $folder_reader->line_number(),
      $folder_reader->offset(), $folder_reader->length());
  }

  my $implementation = $enable_grep ? 'grep' : $enable_cache ? 'cache' : 'perl';

  is(join('', @warnings), '', "No warnings reading $filename with the $implementation implementation");
}
