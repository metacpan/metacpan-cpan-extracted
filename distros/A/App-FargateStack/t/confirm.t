#!/usr/bin/env perl

use strict;
use warnings;

use English qw(-no_match_vars);
use IO::Select;
use IPC::Open2 qw(open2);
use Test::More;

my @command = (
  $EXECUTABLE_NAME,
  ( map {"-I$_"} grep { !ref } @INC ),
  '-MApp::FargateStack::Builder::Utils=confirm',
  '-e', 'print confirm( "Delete [%s]?", "x" ) ? "yes" : "no"'
);

foreach my $answer (qw(yes no)) {
  my $pid = open2( my $out, my $in, @command );

  # output is a pipe, so the prompt has to be there before it is answered
  my $prompt = q{};
  sysread $out, $prompt, 1024
    if IO::Select->new($out)->can_read(10);

  is( $prompt, 'Delete [x]? [y/n] ', 'prompt is shown first' );

  print {$in} "$answer\n";
  close $in;

  is( do { local $INPUT_RECORD_SEPARATOR = undef; <$out> }, $answer, "answered $answer" );
  waitpid $pid, 0;
}

done_testing;

1;
