#!/usr/bin/perl

# Test that new() leaves the caller's options alone, so that they can be used again for another mailbox, and that
# missing options are reported as errors

use strict;
use warnings;

use Test::More tests => 6;

use Mail::Mbox::MessageParser;

my %options = (
  'file_name' => 't/mailboxes/mailarc-1.txt',
  'enable_cache' => 0,
  'enable_grep' => 0,
);

my $folder_reader = Mail::Mbox::MessageParser->new(\%options);
die $folder_reader unless ref $folder_reader;

is_deeply([sort keys %options], [qw(enable_cache enable_grep file_name)], 'The options hash is unchanged');
is(ref \%options, 'HASH', 'The options hash is not blessed');

$options{'file_name'} = 't/mailboxes/mailarc-2.txt';

$folder_reader = Mail::Mbox::MessageParser->new(\%options);
die $folder_reader unless ref $folder_reader;

my $email = $folder_reader->read_next_email();

open my $mailbox, '<', 't/mailboxes/mailarc-2.txt' or die "Can't open t/mailboxes/mailarc-2.txt: $!";
my $first_line = <$mailbox>;

is((split /^/, $$email)[0], $first_line, 'The options can be used again for another mailbox');

my @warnings;
local $SIG{'__WARN__'} = sub { push @warnings, @_ };

ok(!ref Mail::Mbox::MessageParser->new({ 'enable_cache' => 0 }), 'new() without a file name or handle fails');
isnt(Mail::Mbox::MessageParser::SETUP_CACHE({}), 'ok', 'SETUP_CACHE() without a directory fails');
is_deeply(\@warnings, [], 'without warnings');
