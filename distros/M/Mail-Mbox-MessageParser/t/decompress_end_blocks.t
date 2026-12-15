#!/usr/bin/perl

# Test that decompressing a file handle doesn't run the program's END blocks twice. On systems other than Windows, a
# forked child process feeds the decompressor.

use strict;
use warnings;

use Test::More;

use lib 't';
use Mail::Mbox::MessageParser;
use Test::Utils;

plan skip_all => 'Windows decompresses through a temporary file, not a child process' if $^O eq 'MSWin32';
plan skip_all => 'gzip not available' unless defined $Mail::Mbox::MessageParser::Config{'programs'}{'gzip'};
plan tests => 2;

my $script = <<'EOF_SCRIPT';
use strict;
use warnings;
use FileHandle;
use Mail::Mbox::MessageParser;

# A child process would write its output to the decompressor's pipe, so write to a file
END
{
  open my $log, '>>', $ENV{'END_LOG'} or die "Can't write $ENV{'END_LOG'}: $!";
  print $log "END\n";
  close $log;
}

my $folder_reader = Mail::Mbox::MessageParser->new({
  'file_handle' => FileHandle->new('t/mailboxes/mailarc-2.txt.gz'),
  'enable_cache' => 0,
  'enable_grep' => 0,
});
die $folder_reader unless ref $folder_reader;

my $count = 0;
$count++ while defined $folder_reader->read_next_email();

print "$count emails\n";
EOF_SCRIPT

my @include = map { "-I$_" } @INC;

local $ENV{'END_LOG'} = "$TEMPDIR/end_blocks.log";

open my $output, '-|', $^X, @include, '-e', $script or die "Can't run $^X: $!";
my $result = join '', <$output>;
close $output;

like($result, qr/^\d+ emails$/, 'The mailbox is read');
is(read_text($ENV{'END_LOG'}), "END\n", 'END blocks run once');
