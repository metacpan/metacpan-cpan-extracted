#!/usr/bin/env perl
# The task file model and the config model, no repository needed. Each part
# below was a file of its own (k402).
use strict;
use warnings;
use Test::More;
use lib 't/lib';

#### from t/01-task.t ####
{
  package T01;
  use Test::More;

use File::Temp qw( tempdir );
use Path::Tiny;

use App::karr::Task;

subtest 'task creation' => sub {
  my $task = App::karr::Task->new(
    id    => 1,
    title => 'Test Task',
  );
  is $task->id, 1;
  is $task->title, 'Test Task';
  is $task->status, 'backlog';
  is $task->priority, 'medium';
  is $task->class, 'standard';
};

subtest 'slug generation' => sub {
  my $task = App::karr::Task->new(id => 1, title => 'Fix Login Bug');
  is $task->slug, 'fix-login-bug';

  $task = App::karr::Task->new(id => 1, title => 'Hello, World! Test');
  is $task->slug, 'hello-world-test';
};

subtest 'filename' => sub {
  my $task = App::karr::Task->new(id => 3, title => 'My Task');
  is $task->filename, '003-my-task.md';
};

subtest 'save and load' => sub {
  my $dir = tempdir(CLEANUP => 1);
  my $task = App::karr::Task->new(
    id       => 1,
    title    => 'Test Save',
    status   => 'todo',
    priority => 'high',
    tags     => [qw(backend api)],
    body     => 'This is the task body.',
  );
  $task->save($dir);

  my $file = path($dir)->child('001-test-save.md');
  ok $file->exists, 'task file created';

  my $loaded = App::karr::Task->from_file($file);
  is $loaded->id, 1;
  is $loaded->title, 'Test Save';
  is $loaded->status, 'todo';
  is $loaded->priority, 'high';
  is_deeply $loaded->tags, [qw(backend api)];
  is $loaded->body, 'This is the task body.';

  # save with no argument writes back to the file the card was read from.
  $loaded->status('review');
  $loaded->claimed_by('agent-1');
  $loaded->claimed_at('2026-01-01T00:00:00Z');
  $loaded->block('waiting');
  $loaded->save;

  my $after = App::karr::Task->from_file($file);
  is $after->status, 'review', 'status written back';
  is $after->claimed_by, 'agent-1', 'claimed_by written back';
  is $after->claimed_at, '2026-01-01T00:00:00Z', 'claimed_at written back';
  ok $after->blocked, 'blocked flag written back';
  is $after->block_reason, 'waiting', 'with its reason';
  is scalar( path($dir)->children ), 1, 'and no second file appeared';
};

subtest 'to_frontmatter' => sub {
  my $task = App::karr::Task->new(
    id       => 5,
    title    => 'FM Test',
    assignee => 'alice',
  );
  my $fm = $task->to_frontmatter;
  is $fm->{id}, 5;
  is $fm->{assignee}, 'alice';
  ok !exists $fm->{due}, 'no due in frontmatter when not set';
};
}

#### from t/02-config.t ####
{
  package T02;
  use Test::More;

use File::Temp qw( tempdir );
use Path::Tiny;
use YAML::XS qw( DumpFile );

use App::karr::Config;

subtest 'default config' => sub {
  my $config = App::karr::Config->default_config(name => 'Test Board');
  is $config->{board}{name}, 'Test Board';
  ok !exists $config->{next_id}, 'default config no longer persists next_id';
  ok scalar @{$config->{statuses}}, 'has statuses';
  ok scalar @{$config->{priorities}}, 'has priorities';
};

subtest 'statuses parsing' => sub {
  my $dir = tempdir(CLEANUP => 1);
  my $file = path($dir)->child('config.yml');
  DumpFile($file->stringify, App::karr::Config->default_config);

  my $config = App::karr::Config->new(file => $file);
  my @statuses = $config->statuses;
  ok scalar @statuses >= 5, 'at least 5 statuses';
  is $statuses[0], 'backlog';
  is $statuses[2], 'in-progress';
};

subtest 'effective config merges sparse overrides with defaults' => sub {
  my $effective = App::karr::Config->effective_config({
    version => 1,
    board => { name => 'Sparse Board' },
    defaults => { priority => 'high' },
  });

  is $effective->{board}{name}, 'Sparse Board', 'board name override applied';
  is $effective->{defaults}{priority}, 'high', 'nested override applied';
  is $effective->{defaults}{status}, 'backlog', 'missing nested value supplied by defaults';
  is $effective->{claim_timeout}, '1h', 'missing scalar supplied by defaults';
};

subtest 'default config has no wip limits' => sub {
  my $config = App::karr::Config->default_config;
  ok !exists $config->{wip_limits}, 'default config no longer defines wip limits';
  # The class level was the other half (#227): karr shipped wip_limit and
  # bypass_column_wip on the expedite class, validated them, and enforced them
  # nowhere. t/129-config-list-entry-rendering.t owns what that means for a board that still carries them.
  my @with_wip = grep { ref $_ eq 'HASH' && ( exists $_->{wip_limit} || exists $_->{bypass_column_wip} ) }
    @{ $config->{classes} };
  is scalar @with_wip, 0, 'no default class carries a wip limit either';
};
}

#### from t/14-task-parse.t ####
{
  package T14;
  use Test::More;

use File::Temp qw( tempdir );
use Path::Tiny;
use App::karr::Task;

my $content = <<'MD';
---
id: 42
title: Test from_string
status: todo
priority: high
class: standard
created: 2026-03-19T10:00:00Z
updated: 2026-03-19T10:00:00Z
---

This is the body.
MD

# Test from_string
my $task = App::karr::Task->from_string($content);
is $task->id, 42, 'from_string: id';
is $task->title, 'Test from_string', 'from_string: title';
is $task->status, 'todo', 'from_string: status';
is $task->body, 'This is the body.', 'from_string: body';
ok !$task->has_file_path, 'from_string: no file_path';

# Test from_file gives same result
my $dir = tempdir( CLEANUP => 1 );
my $file = path($dir)->child('042-test-from-string.md');
$file->spew_utf8($content);

my $file_task = App::karr::Task->from_file($file);
is $file_task->id, $task->id, 'from_file matches from_string: id';
is $file_task->title, $task->title, 'from_file matches from_string: title';
is $file_task->body, $task->body, 'from_file matches from_string: body';
ok $file_task->has_file_path, 'from_file: has file_path';

# Test content without body
my $no_body = <<'MD';
---
id: 99
title: No body task
status: backlog
priority: low
class: standard
created: 2026-03-19T10:00:00Z
updated: 2026-03-19T10:00:00Z
---
MD

my $nb = App::karr::Task->from_string($no_body);
is $nb->id, 99, 'no-body task: id';
is $nb->body, '', 'no-body task: empty body';
}

#### from t/36-task-clear.t ####
{
  package T36;
  use Test::More;

use App::karr::Task;

# Optional fields are addressed through their predicate everywhere in the code
# base. Clearing one must drop the predicate, not leave it true-but-undef, and
# a cleared field must not be serialized (otherwise a reload re-creates the
# stale predicate). Regression for the release/unblock round trip.

subtest 'clear_X drops the predicate in memory' => sub {
  my $task = App::karr::Task->new( id => 1, title => 'x' );
  $task->claimed_by('agent-a');
  $task->claimed_at('2026-01-01T00:00:00Z');
  $task->blocked('waiting on API');
  ok $task->has_claimed_by, 'claimed_by set';
  ok $task->has_blocked,    'blocked set';

  $task->clear_claimed_by;
  $task->clear_claimed_at;
  $task->clear_blocked;
  ok !$task->has_claimed_by, 'clear_claimed_by drops predicate';
  ok !$task->has_claimed_at, 'clear_claimed_at drops predicate';
  ok !$task->has_blocked,    'clear_blocked drops predicate';
};

subtest 'cleared fields are not serialized and survive a reload' => sub {
  my $task = App::karr::Task->new( id => 2, title => 'y' );
  $task->claimed_by('agent-a');
  $task->claimed_at('2026-01-01T00:00:00Z');
  $task->clear_claimed_by;
  $task->clear_claimed_at;

  my $md = $task->to_markdown;
  unlike $md, qr/^claimed_by:/m, 'claimed_by not written after release';
  unlike $md, qr/^claimed_at:/m, 'claimed_at not written after release';

  my $reloaded = App::karr::Task->from_string($md);
  ok !$reloaded->has_claimed_by, 'reloaded task is unclaimed';
  ok !$reloaded->has_claimed_at, 'reloaded task has no claim timestamp';
};

subtest 'an explicit null in a loaded file is normalized to unset' => sub {
  # Older karr writes and external kanban-md edits may carry explicit nulls.
  my $legacy = App::karr::Task->from_string(<<'MD');
---
id: 3
title: legacy null
status: todo
priority: medium
class: standard
created: 2026-03-19T10:00:00Z
updated: 2026-03-19T10:00:00Z
claimed_by: ~
claimed_at: ~
blocked: ~
---
MD
  ok !$legacy->has_claimed_by, 'null claimed_by loads as unset';
  ok !$legacy->has_claimed_at, 'null claimed_at loads as unset';
  ok !$legacy->has_blocked,    'null blocked loads as unset';
};
}

done_testing;
