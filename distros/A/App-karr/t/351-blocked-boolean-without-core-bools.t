#!/usr/bin/env perl
use strict;
use warnings;
use Test::More;

use App::karr::Task;
use App::karr::Encoding qw( json_encode );

# k350. A card is marked blocked with Perl's !!1. Before perl 5.36 that is a
# plain 1 with no boolean flag, so YAML::XS wrote `blocked: 1` -- go-yaml will
# not read that into kanban-md's bool, and kanban-md skips the whole file
# (ticket #58) -- and JSON::PP turned it into the string "1" for
# `karr board --json`. The same `blocked: 1` came from perl 5.36 with a
# YAML::XS older than its core-boolean support. A newer perl and YAML::XS hid
# all of this, so the value an older perl holds is set here directly: the test
# then fails the same way on every perl.

my $plain_true = 1;    # what !!1 is before perl 5.36

sub _blocked_task {
  my $task = App::karr::Task->new( id => 1, title => 'B' );
  $task->block('upstream outage');
  $task->blocked($plain_true);
  return $task;
}

subtest 'the stored document says blocked: true, not blocked: 1' => sub {
  my $md = _blocked_task()->to_markdown;

  like $md, qr/^blocked: true$/m, 'blocked: true'
    or diag $md;
  unlike $md, qr/^blocked: 1$/m, 'never blocked: 1';
  like $md, qr/^block_reason: upstream outage$/m, 'the reason is untouched';

  my $back = App::karr::Task->from_string($md);
  ok $back->has_blocked && $back->blocked, 'and it reads back as blocked';
};

subtest 'the frontmatter karr board --json prints carries a JSON boolean' => sub {
  my $json = json_encode( _blocked_task()->to_frontmatter );

  like $json, qr/"blocked":true\b/, '"blocked":true'
    or diag $json;
};

subtest 'an unblocked card still writes no blocked key at all' => sub {
  my $task = _blocked_task();
  $task->unblock;

  unlike $task->to_markdown, qr/^blocked:/m, 'no blocked line';
  ok !exists $task->to_frontmatter->{blocked}, 'no blocked key';
};

done_testing;
