#!/usr/bin/env perl
# Merged (k402) from the files named at each block; every block has its own
# package, and what it sets in the environment ends with it.
use strict;
use warnings;
use Test::More;
use lib 't/lib';
use TestGit qw( require_git_c );
require_git_c();

##############################################################################
# t/98-terminal-status-config.t
{
package P_98_terminal_status_config;

# t/98-terminal-status-config.t
#
# Ticket #67: "which status means finished" was hardcoded to done + archived.
# That is right for the default board and wrong for every other one. karr's
# `statuses` are not settable from the CLI -- `karr config set statuses ...`
# answers "Key 'statuses' is read-only" -- so a custom status list only ever
# arrives through `karr import` of a kanban-md config.yml, which is precisely
# the interop path this matters on. On a board whose columns run
# backlog / doing / shipped / archived:
#
#   karr move 1 shipped ; karr pick --claim a
#     -> "Picked task 1: t1 (claimed by a)"    # hands a finished card back out
#   karr list --compact
#     -> "#1 shipped t1"                       # and does not hide it either
#
# The rule is now kanban-md's, from Config.IsTerminalStatus: the last configured
# status is terminal, or the one before it when the last is `archived`, and
# `archived` is terminal whether or not the board lists it.
#
# The class-method form keeps answering done + archived, because it has no board
# to ask -- App::karr::Task::update_timestamps calls it that way.
use strict;
use warnings;
use Test::More;
use lib 't/lib';
use TestGit qw( require_git_c );
require_git_c();
use File::Temp qw( tempdir );
use JSON::MaybeXS qw( decode_json );
use YAML::XS qw( Dump );

use App::karr::Config;
use App::karr::Git;
use App::karr::BoardStore;
use App::karr::Task;
use App::karr::Cmd::List;
use App::karr::Cmd::Pick;

sub cfg {
  my (@statuses) = @_;
  return App::karr::Config->from_merged( { statuses => \@statuses } );
}

subtest 'the class method still answers for the default board' => sub {
  is_deeply( [ App::karr::Config->terminal_statuses ], [ 'done', 'archived' ],
    'terminal_statuses called on the class is done + archived' );
  ok( App::karr::Config->is_terminal_status('done'),     'done is terminal' );
  ok( App::karr::Config->is_terminal_status('archived'), 'archived is terminal' );
  ok( !App::karr::Config->is_terminal_status('backlog'), 'backlog is not' );
  ok( !App::karr::Config->is_terminal_status('shipped'),
    'a status the default board has never heard of is not terminal' );
};

subtest 'an instance derives the terminal statuses from its own list' => sub {
  my $custom = cfg(qw( backlog doing shipped archived ));
  is_deeply( [ $custom->terminal_statuses ], [ 'shipped', 'archived' ],
    'last-but-archived is the final column' );
  ok( $custom->is_terminal_status('shipped'),  'shipped is terminal here' );
  ok( $custom->is_terminal_status('archived'), 'archived always is' );
  ok( !$custom->is_terminal_status('doing'),   'doing is not' );
  ok( !$custom->is_terminal_status('done'),
    'done is not terminal on a board without a done column' );
};

subtest 'a board that does not list archived' => sub {
  # kanban-md short-circuits on the archived name before consulting the list,
  # so it stays terminal even when the board has no such column.
  my $no_archive = cfg(qw( backlog doing finished ));
  is_deeply( [ $no_archive->terminal_statuses ], [ 'finished', 'archived' ],
    'the last status is terminal, and archived comes along' );
  ok( $no_archive->is_terminal_status('finished'), 'finished is terminal' );
  ok( $no_archive->is_terminal_status('archived'), 'archived still is' );
};

subtest 'degenerate status lists' => sub {
  is_deeply( [ cfg()->terminal_statuses ], [],
    'a board with no statuses has no terminal status (kanban-md returns false)' );
  ok( !cfg()->is_terminal_status('archived'),
    'not even archived, with an empty status list' );

  is_deeply( [ cfg('archived')->terminal_statuses ], ['archived'],
    'a single archived column is terminal and is not doubled up' );
};

subtest 'the mapping form of a status entry is understood' => sub {
  my $mapped = App::karr::Config->from_merged(
    { statuses => [ 'backlog', { name => 'doing', require_claim => 1 }, 'shipped' ] }
  );
  is_deeply( [ $mapped->terminal_statuses ], [ 'shipped', 'archived' ],
    'statuses given as mappings resolve to their names' );
};

sub board {
  my (@statuses) = @_;
  my $repo = tempdir( CLEANUP => 1 );
  system( 'git', 'init', '-q', $repo ) == 0 or BAIL_OUT('git init failed');
  system( 'git', '-C', $repo, 'config', 'user.email', 'test@example.com' ) == 0
    or BAIL_OUT('git config failed');
  system( 'git', '-C', $repo, 'config', 'user.name', 'Test User' ) == 0
    or BAIL_OUT('git config failed');
  my $git = App::karr::Git->new( dir => $repo );
  $git->write_ref(
    'refs/karr/config',
    Dump(
      { version  => 1,
        board    => { name => 'Custom' },
        statuses => [@statuses],
      }
    )
  );
  $git->write_ref( 'refs/karr/meta/next-id', "9\n" );
  return App::karr::BoardStore->new( git => $git );
}

sub add_task {
  my ( $store, $id, $title, $status ) = @_;
  $store->save_task(
    App::karr::Task->new(
      id       => $id,
      title    => $title,
      status   => $status,
      priority => 'high',
      class    => 'standard',
    )
  );
}

sub run_execute {
  my ( $cmd, @args ) = @_;
  my $out = '';
  my $err = do {
    local $@;
    eval {
      local *STDOUT;
      open STDOUT, '>', \$out or die $!;
      $cmd->execute( \@args, [] );
    };
    $@;
  };
  return ( $err, $out );
}

subtest 'the store asks the board, not the class' => sub {
  my $store = board(qw( backlog doing shipped archived ));
  ok( $store->is_terminal_status('shipped'),
    'BoardStore derives shipped from refs/karr/config' );
  ok( $store->is_terminal_status('archived'), 'archived is terminal' );
  ok( !$store->is_terminal_status('doing'),   'doing is not' );
  ok( !$store->is_terminal_status('done'),
    'done is not terminal on this board' );
};

subtest 'pick does not hand out a card in the board\'s final column' => sub {
  my $store = board(qw( backlog doing shipped archived ));
  add_task( $store, 1, 't1', 'shipped' );

  my $cmd = App::karr::Cmd::Pick->new( store => $store, claim => 'a' );
  my ( $err, $out ) = run_execute($cmd);

  is( $err, '', 'pick does not die' ) or diag("died with: $err");
  like( $out, qr/No available tasks to pick/,
    'a shipped card is finished work and is not picked' )
    or diag("got:\n$out");

  my ($task) = $store->load_tasks;
  ok( !$task->has_claimed_by, 'and nothing was claimed' );
};

subtest 'pick still takes work from the columns before it' => sub {
  my $store = board(qw( backlog doing shipped archived ));
  add_task( $store, 1, 'open', 'doing' );

  my $cmd = App::karr::Cmd::Pick->new( store => $store, claim => 'a' );
  my ( $err, $out ) = run_execute($cmd);

  is( $err, '', 'pick does not die' ) or diag("died with: $err");
  like( $out, qr/Picked task 1: open/, 'a doing card is still pickable' )
    or diag("got:\n$out");
};

subtest 'list hides the board\'s final column by default' => sub {
  my $store = board(qw( backlog doing shipped archived ));
  add_task( $store, 1, 'still-open', 'doing' );
  add_task( $store, 2, 'delivered',  'shipped' );
  add_task( $store, 3, 'retired',    'archived' );

  my ( $err, $out ) = run_execute(
    App::karr::Cmd::List->new( store => $store, compact => 1 ) );
  is( $err, '', 'list does not die' ) or diag("died with: $err");
  like( $out, qr/still-open/, 'open work is listed' );
  unlike( $out, qr/delivered/, 'the shipped card is hidden' ) or diag("got:\n$out");
  unlike( $out, qr/retired/,   'the archived card is hidden' );

  # ... and an explicit request still surfaces it, as with done on a default
  # board (the t/42-list-archived.t block of t/79-list-sort-semantics.t).
  ( $err, $out ) = run_execute(
    App::karr::Cmd::List->new(
      store => $store, compact => 1, status => 'shipped' ) );
  is( $err, '', 'list --status shipped does not die' );
  like( $out, qr/delivered/, '--status shipped surfaces the finished card' )
    or diag("got:\n$out");
};

subtest 'list --archived shows the archive and only the archive' => sub {
  my $store = board(qw( backlog doing shipped archived ));
  add_task( $store, 1, 'still-open', 'doing' );
  add_task( $store, 2, 'delivered',  'shipped' );
  add_task( $store, 3, 'retired',    'archived' );

  my ( $err, $out ) = run_execute(
    App::karr::Cmd::List->new( store => $store, compact => 1, archived => 1 ) );
  is( $err, '', 'list --archived does not die' ) or diag("died with: $err");
  like( $out, qr/retired/, 'the archived card is shown' ) or diag("got:\n$out");
  unlike( $out, qr/still-open/, 'open work is not' );
  unlike( $out, qr/delivered/,  'and neither is the shipped card' );

  # kanban-md's --archived replaces the status filtering rather than narrowing
  # it (cmd/list.go), so it wins over --status.
  ( $err, $out ) = run_execute(
    App::karr::Cmd::List->new(
      store => $store, compact => 1, archived => 1, status => 'doing' ) );
  is( $err, '', 'list --archived --status doing does not die' );
  like( $out, qr/retired/, '--archived overrides --status' ) or diag("got:\n$out");
  unlike( $out, qr/still-open/, 'the --status value is not applied as well' );

  # --archived replaces the status filtering and nothing else, so the other
  # filters still narrow what comes back.
  add_task( $store, 4, 'retired-too', 'archived' );
  ( $err, $out ) = run_execute(
    App::karr::Cmd::List->new(
      store => $store, compact => 1, archived => 1, search => 'retired-too' ) );
  is( $err, '', 'list --archived -s does not die' );
  like( $out, qr/retired-too/, '--search still applies on top of --archived' )
    or diag("got:\n$out");
  unlike( $out, qr/#3/, 'the other archived card is filtered out by --search' )
    or diag("got:\n$out");

  ( $err, $out ) = run_execute(
    App::karr::Cmd::List->new( store => $store, archived => 1, json => 1 ) );
  is( $err, '', 'list --archived --json does not die' );
  my $data = eval { decode_json($out) };
  ok( $data, '--json output decodes' ) or diag("decode failed: $@\ngot:\n$out");
  is_deeply(
    [ sort map { $_->{title} } @$data ],
    [ 'retired', 'retired-too' ],
    '--json carries the archived tasks and only those'
  );
};

subtest 'the default board is untouched by any of this' => sub {
  my $store = board(
    'backlog', 'todo',
    { name => 'in-progress', require_claim => 1 },
    { name => 'review',      require_claim => 1 },
    'done', 'archived'
  );
  add_task( $store, 1, 'open',      'todo' );
  add_task( $store, 2, 'finished',  'done' );
  add_task( $store, 3, 'retired',   'archived' );

  ok( $store->is_terminal_status('done'),     'done is terminal' );
  ok( $store->is_terminal_status('archived'), 'archived is terminal' );
  ok( !$store->is_terminal_status('review'),  'review is not' );

  my ( $err, $out ) = run_execute(
    App::karr::Cmd::List->new( store => $store, compact => 1 ) );
  is( $err, '', 'list does not die' ) or diag("died with: $err");
  like( $out, qr/open/, 'open work listed' );
  unlike( $out, qr/finished/, 'done still hidden by default' );
  unlike( $out, qr/retired/,  'archived still hidden by default' );

  ( $err, $out ) = run_execute(
    App::karr::Cmd::Pick->new( store => $store, claim => 'a' ) );
  is( $err, '', 'pick does not die' ) or diag("died with: $err");
  like( $out, qr/Picked task 1: open/, 'pick takes the todo card' )
    or diag("got:\n$out");
};
}

##############################################################################
# t/107-completed-stamp-terminal-status.t
{
package P_107_completed_stamp_terminal_status;

# t/107-completed-stamp-terminal-status.t
#
# Ticket #98, second half: App::karr::Task::update_timestamps asked
# App::karr::Config->is_terminal_status on the *class*, which has no board to
# consult and so answers for the default one -- the literal `done` and
# `archived`. Ticket #67 had already derived the real terminal statuses from
# the board's own config (last configured status, or the one before it when the
# last is `archived`), but this one caller never got the board handed to it.
#
# On a board whose columns run backlog / doing / shipped / archived:
#
#   karr move 1 shipped
#     -> started: 2026-...Z      # the first-status rule worked
#     -> (no completed key)      # nothing was ever recorded as finished
#
# Which silently emptied everything built on that stamp -- `karr context`'s
# recently-completed section (ticket #99) and the cycle-time arithmetic
# `karr metrics` is meant to do.
#
# The one caller this did not go through -- App::karr::Cmd::Pick, which calls
# update_timestamps directly for `karr pick --move` -- got the same config
# under ticket #101; the t/111-pick-move-terminal-status.t block below covers that path.

use strict;
use warnings;
use Test::More;
use lib 't/lib';
use TestGit qw( require_git_c );
require_git_c();
use File::Temp qw( tempdir );
use YAML::XS qw( Dump );

use App::karr::Config;
use App::karr::Git;
use App::karr::BoardStore;
use App::karr::Task;
use App::karr::Cmd::Move;
use App::karr::Cmd::Edit;

my @CUSTOM = qw( backlog doing shipped archived );

sub task {
  return App::karr::Task->new(
    id       => 1,
    title    => 'Ship me',
    status   => 'backlog',
    priority => 'medium',
    class    => 'standard',
  );
}

sub board {
  my (@statuses) = @_;
  my $repo = tempdir( CLEANUP => 1 );
  system( 'git', 'init', '-q', $repo ) == 0 or BAIL_OUT('git init failed');
  system( 'git', '-C', $repo, 'config', 'user.email', 'test@example.com' ) == 0
    or BAIL_OUT('git config failed');
  system( 'git', '-C', $repo, 'config', 'user.name', 'Test User' ) == 0
    or BAIL_OUT('git config failed');
  my $git = App::karr::Git->new( dir => $repo );
  $git->write_ref(
    'refs/karr/config',
    Dump(
      { version  => 1,
        board    => { name => 'Custom' },
        statuses => [@statuses],
      }
    )
  );
  $git->write_ref( 'refs/karr/meta/next-id', "9\n" );
  my $store = App::karr::BoardStore->new( git => $git );
  $store->save_task( task() );
  return $store;
}

sub run_execute {
  my ( $cmd, @args ) = @_;
  my $out = '';
  my $err = do {
    local $@;
    eval {
      local *STDOUT;
      open STDOUT, '>', \$out or die $!;
      $cmd->execute( \@args, [] );
    };
    $@;
  };
  return ( $err, $out );
}

subtest 'the board decides which move counts as finishing' => sub {
  my $config = App::karr::Config->from_merged( { statuses => [@CUSTOM] } );

  my $t = task();
  $t->update_timestamps( 'doing', 'shipped', 'backlog', $config );
  ok( $t->has_completed, 'a move into the board\'s final column is completion' );
  like( $t->completed, qr/\A\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}Z\z/,
    'stamped as a full timestamp, like created/updated' );

  my $reopened = task();
  $reopened->update_timestamps( 'doing', 'shipped', 'backlog', $config );
  $reopened->started('2026-01-01T00:00:00Z');
  $reopened->update_timestamps( 'shipped', 'doing', 'backlog', $config );
  ok( !$reopened->has_completed, 'and reopening out of it clears the stamp' );
  is( $reopened->started, '2026-01-01T00:00:00Z',
    'while started is deliberately kept' );
};

subtest 'a status that is only terminal on the default board is not' => sub {
  my $config = App::karr::Config->from_merged( { statuses => [@CUSTOM] } );
  my $t = task();
  # `done` is not a column this board has at all.
  $t->update_timestamps( 'doing', 'done', 'backlog', $config );
  ok( !$t->has_completed, 'done does not finish work on a board without it' );
};

subtest 'without a config the default board still decides' => sub {
  # The documented fallback, and what every caller that has no board to hand
  # keeps getting.
  my $t = task();
  $t->update_timestamps( 'todo', 'done', 'backlog' );
  ok( $t->has_completed, 'done completes on the default board' );

  my $u = task();
  $u->update_timestamps( 'doing', 'shipped', 'backlog' );
  ok( !$u->has_completed, 'shipped does not, with no board to ask' );
};

subtest 'karr move records the completion on a custom board' => sub {
  my $store = board(@CUSTOM);
  my ( $err ) = run_execute(
    App::karr::Cmd::Move->new( store => $store ), 1, 'shipped' );
  is( $err, '', 'move does not die' ) or diag("died with: $err");

  my ($task) = $store->load_tasks;
  is( $task->status, 'shipped', 'the card is in the final column' );
  ok( $task->has_completed, 'and it carries a completion stamp' );
  ok( $task->has_started,   'plus the start it was dragged past' );
};

subtest 'karr edit --status records it too' => sub {
  # edit --status goes through the same one status-change path (ticket #55),
  # so it must not disagree with move about what finishing means.
  my $store = board(@CUSTOM);
  my ( $err ) = run_execute(
    App::karr::Cmd::Edit->new( store => $store, status => 'shipped' ), 1 );
  is( $err, '', 'edit does not die' ) or diag("died with: $err");

  my ($task) = $store->load_tasks;
  ok( $task->has_completed, 'edit --status shipped completes the card' );
};

subtest 'the default board is unchanged' => sub {
  my $store = board(qw( backlog todo done archived ));
  my ( $err ) = run_execute(
    App::karr::Cmd::Move->new( store => $store ), 1, 'done' );
  is( $err, '', 'move does not die' ) or diag("died with: $err");

  my ($task) = $store->load_tasks;
  ok( $task->has_completed, 'done still completes where done is the last column' );
};

subtest 'reopening through the command path clears it again' => sub {
  my $store = board(@CUSTOM);
  run_execute( App::karr::Cmd::Move->new( store => $store ), 1, 'shipped' );
  my ($shipped) = $store->load_tasks;
  ok( $shipped->has_completed, 'there is a stamp to clear in the first place' );

  my ( $err ) = run_execute(
    App::karr::Cmd::Move->new( store => $store ), 1, 'doing' );
  is( $err, '', 'move back does not die' ) or diag("died with: $err");

  my ($task) = $store->load_tasks;
  ok( !$task->has_completed, 'a reopened card is not completed any more' );
};
}

##############################################################################
# t/111-pick-move-terminal-status.t
{
package P_111_pick_move_terminal_status;

# t/111-pick-move-terminal-status.t
#
# Ticket #101: the last leftover of the #67 terminal-status sweep. Every other
# status-change path hands the board's own config to
# App::karr::Task::update_timestamps -- move, edit --status, archive and
# handoff all go through Role::TaskMutation::apply_status_change, which got
# the config under #98. Pick does not use that path (it has its own
# compare-and-swap loop, see EXCLUSIVITY in App::karr::Cmd::Pick), and its
# direct call kept the three-argument form, so the terminal question was still
# answered for the default board -- the literal done + archived.
#
# On a board whose columns run backlog / doing / shipped / archived:
#
#   karr pick --claim agent-x --move shipped
#     -> status: shipped
#     -> started: 2026-...Z
#     -> (no completed key)      # shipped is not terminal on the default board
#
# so a card picked straight into the board's final column was never recorded
# as finished, and everything built on that stamp (karr context's
# recently-completed, the cycle times karr metrics is meant to report) stayed
# empty for it.

use strict;
use warnings;
use Test::More;
use lib 't/lib';
use TestGit qw( require_git_c );
require_git_c();
use File::Temp qw( tempdir );
use YAML::XS qw( Dump );

use App::karr::Git;
use App::karr::BoardStore;
use App::karr::Task;
use App::karr::Cmd::Pick;

# The card starts in the first column, and pick never takes a card out of
# backlog (ticket k306) -- so the first column here is `ready`, the kanban-md
# board this is about minus the one column pick leaves alone.
my @CUSTOM = qw( ready doing shipped archived );

sub board {
  my (@statuses) = @_;
  my $repo = tempdir( CLEANUP => 1 );
  system( 'git', 'init', '-q', $repo ) == 0 or BAIL_OUT('git init failed');
  system( 'git', '-C', $repo, 'config', 'user.email', 'test@example.com' ) == 0
    or BAIL_OUT('git config failed');
  system( 'git', '-C', $repo, 'config', 'user.name', 'Test User' ) == 0
    or BAIL_OUT('git config failed');
  my $git = App::karr::Git->new( dir => $repo );
  $git->write_ref(
    'refs/karr/config',
    Dump(
      { version  => 1,
        board    => { name => 'Custom' },
        statuses => [@statuses],
      }
    )
  );
  $git->write_ref( 'refs/karr/meta/next-id', "9\n" );
  my $store = App::karr::BoardStore->new( git => $git );
  $store->save_task(
    App::karr::Task->new(
      id       => 1,
      title    => 'Ship me',
      status   => $statuses[0],
      priority => 'medium',
      class    => 'standard',
    )
  );
  return $store;
}

sub run_execute {
  my ( $cmd, @args ) = @_;
  my $out = '';
  my $err = do {
    local $@;
    eval {
      local *STDOUT;
      open STDOUT, '>', \$out or die $!;
      $cmd->execute( \@args, [] );
    };
    $@;
  };
  return ( $err, $out );
}

subtest 'pick --move into the board final column stamps completed' => sub {
  my $store = board(@CUSTOM);
  my ( $err ) = run_execute(
    App::karr::Cmd::Pick->new(
      store => $store, claim => 'agent-x', move => 'shipped' ) );
  is( $err, '', 'pick does not die' ) or diag("died with: $err");

  my ($task) = $store->load_tasks;
  is( $task->status,     'shipped', 'the card is in the final column' );
  is( $task->claimed_by, 'agent-x', 'and carries the claim' );
  ok( $task->has_started, 'started is stamped' );
  ok( $task->has_completed, 'completed is stamped too' );
};

subtest 'pick --move to a working column does not stamp completed' => sub {
  my $store = board(@CUSTOM);
  my ( $err ) = run_execute(
    App::karr::Cmd::Pick->new(
      store => $store, claim => 'agent-x', move => 'doing' ) );
  is( $err, '', 'pick does not die' ) or diag("died with: $err");

  my ($task) = $store->load_tasks;
  is( $task->status, 'doing', 'the card moved' );
  ok( $task->has_started, 'started is stamped (left the first column)' );
  ok( !$task->has_completed, 'but a working column is not a finish' );
};

subtest 'the default board is unchanged' => sub {
  my $store = board(qw( todo in-progress review done archived ));
  my ( $err ) = run_execute(
    App::karr::Cmd::Pick->new(
      store => $store, claim => 'agent-x', move => 'done' ) );
  is( $err, '', 'pick does not die' ) or diag("died with: $err");

  my ($task) = $store->load_tasks;
  ok( $task->has_completed, 'done still completes where done is the last column' );
};
}

##############################################################################
# t/112-handoff-derived-target.t
{
package P_112_handoff_derived_target;

# t/112-handoff-derived-target.t
#
# Ticket #102: karr handoff moved the task to the literal status `review`,
# whatever the board configures. kanban-md's handoff targets `review` too, but
# it checks the board first and refuses one without that column
# (cmd/handoff.go:105-110: "board has no 'review' status; add one to use
# handoff"). karr's handoff goes through apply_status_change, whose
# validate_status turns the same situation into an invalid-status usage error
# -- so on a board whose columns do not include review, handoff was simply
# unusable.
#
# The target is now derived from the board config: `review` whenever the board
# configures it (kanban-md's own behavior, so every board kanban-md can hand
# off on behaves exactly the same), otherwise the column a card sits in right
# before it is finished -- the last non-terminal status, per the same
# terminal-status rule ticket #67 took from kanban-md's IsTerminalStatus.

use strict;
use warnings;
use Test::More;
use lib 't/lib';
use TestGit qw( require_git_c );
require_git_c();
use File::Temp qw( tempdir );
use YAML::XS qw( Dump );

use App::karr::Config;
use App::karr::Git;
use App::karr::BoardStore;
use App::karr::Task;
use App::karr::Cmd::Handoff;

# backlog todo doing shipped archived: terminal is shipped + archived, so the
# derived handoff target is doing -- a visible move for a card sitting in todo.
my @CUSTOM = qw( backlog todo doing shipped archived );

sub cfg {
  my (@statuses) = @_;
  return App::karr::Config->from_merged( { statuses => \@statuses } );
}

sub board {
  my (@statuses) = @_;
  my $repo = tempdir( CLEANUP => 1 );
  system( 'git', 'init', '-q', $repo ) == 0 or BAIL_OUT('git init failed');
  system( 'git', '-C', $repo, 'config', 'user.email', 'test@example.com' ) == 0
    or BAIL_OUT('git config failed');
  system( 'git', '-C', $repo, 'config', 'user.name', 'Test User' ) == 0
    or BAIL_OUT('git config failed');
  my $git = App::karr::Git->new( dir => $repo );
  $git->write_ref(
    'refs/karr/config',
    Dump(
      { version  => 1,
        board    => { name => 'Custom' },
        statuses => [@statuses],
      }
    )
  );
  $git->write_ref( 'refs/karr/meta/next-id', "9\n" );
  my $store = App::karr::BoardStore->new( git => $git );
  $store->save_task(
    App::karr::Task->new(
      id         => 1,
      title      => 'Review me',
      status     => 'todo',
      priority   => 'medium',
      class      => 'standard',
      claimed_by => 'agent-x',
    )
  );
  return $store;
}

sub run_execute {
  my ( $cmd, @args ) = @_;
  my $out = '';
  my $err = do {
    local $@;
    eval {
      local *STDOUT;
      open STDOUT, '>', \$out or die $!;
      $cmd->execute( \@args, [] );
    };
    $@;
  };
  return ( $err, $out );
}

subtest 'the target is derived from the board config' => sub {
  is( App::karr::Config->handoff_status, 'review',
    'asked on the class, the default board answers review' );
  is( cfg(qw( backlog todo in-progress review done archived ))->handoff_status,
    'review', 'and so does an explicit default-shaped board' );
  is( cfg(@CUSTOM)->handoff_status, 'doing',
    'a board without review hands off to its last non-terminal column' );
  is( cfg(qw( backlog review doing shipped ))->handoff_status, 'review',
    'a configured review wins even when it is not the last working column' );
};

subtest 'a board with no working column at all cannot hand off' => sub {
  my $err = do {
    local $@;
    eval { cfg(qw( done archived ))->handoff_status; 1 } ? undef : $@;
  };
  like( $err, qr/^Usage error: /, 'dies as a usage error' );
  like( $err, qr/no .*review/i, 'and names the missing column' );
};

subtest 'handoff lands on the derived column' => sub {
  my $store = board(@CUSTOM);
  my ( $err, $out ) = run_execute(
    App::karr::Cmd::Handoff->new( store => $store, claim => 'agent-x' ), 1 );
  is( $err, '', 'handoff does not die' ) or diag("died with: $err");
  like( $out, qr/Handed off task 1 -> doing/, 'and says where the card went' );

  my ($task) = $store->load_tasks;
  is( $task->status, 'doing', 'the card is in the derived column' );
  is( $task->claimed_by, 'agent-x', 'with the claim refreshed, not lost' );
  ok( !$task->has_completed, 'and no completion was recorded for it' );
};

subtest 'the default board still hands off to review' => sub {
  my $store = board(qw( backlog todo in-progress review done archived ));
  my ( $err, $out ) = run_execute(
    App::karr::Cmd::Handoff->new( store => $store, claim => 'agent-x' ), 1 );
  is( $err, '', 'handoff does not die' ) or diag("died with: $err");
  like( $out, qr/Handed off task 1 -> review/, 'same message as before' );

  my ($task) = $store->load_tasks;
  is( $task->status, 'review', 'review is still the target where it exists' );
};
}

##############################################################################
# t/234-board-archived-and-terminal.t
{
package P_234_board_archived_and_terminal;

# t/234-board-archived-and-terminal.t
#
# Ticket #234, two findings in App::karr::Cmd::Board that shared one root.
#
# 1. Archived cards were loaded, grouped, counted and rendered like any other
#    card: the footer total and the `blocked` count included them, and the
#    `archived` column showed up as soon as it was non-empty. kanban-md drops
#    them before anything happens (cmd/board.go filters with IsArchivedStatus,
#    board.Summary iterates cfg.BoardStatuses()), and karr now does too --
#    stated in the comment above the filter, because `board` is a view and not
#    the interop contract that settled the same question for `context` (#229).
#    The archive leaves all three output modes: no column, no card, no count.
#
# 2. Two places asked `$status eq 'done'` instead of the board's own terminal
#    status, so on a board imported from kanban-md whose last column is named
#    `shipped` nothing was hidden and `--done` did nothing at all.
#
# Both directions are pinned here: this file has to fail on the old code AND on
# a fix that overshoots into hiding live blocked or finished work.

use strict;
use warnings;
use Test::More;
use lib 't/lib';
use TestGit qw( require_git_c );
require_git_c();
use File::Temp qw( tempdir );
use YAML::XS qw( Dump );
use JSON::MaybeXS qw( decode_json );

use App::karr::Git;
use App::karr::BoardStore;
use App::karr::Task;
use App::karr::Cmd::Board;

sub _store {
  my ( $name, $statuses ) = @_;
  my $repo = tempdir( CLEANUP => 1 );
  system( 'git', 'init', '-q', $repo ) == 0 or BAIL_OUT('git init failed');
  system( 'git', '-C', $repo, 'config', 'user.email', 'test@example.com' ) == 0
    or BAIL_OUT('git config failed');
  system( 'git', '-C', $repo, 'config', 'user.name', 'Test User' ) == 0
    or BAIL_OUT('git config failed');
  my $git = App::karr::Git->new( dir => $repo );
  my %config = ( version => 1, board => { name => $name } );
  $config{statuses} = $statuses if $statuses;
  $git->write_ref( 'refs/karr/config', Dump( \%config ) );
  return App::karr::BoardStore->new( git => $git );
}

sub _mk {
  my ( $store, %a ) = @_;
  my $t = App::karr::Task->new(
    id       => $a{id},
    title    => $a{title},
    status   => $a{status},
    priority => $a{priority} // 'medium',
    class    => 'standard',
  );
  $t->claimed_by( $a{claimed_by} ) if $a{claimed_by};
  # Through block(), not blocked(): the boolean-plus-reason shape is the one
  # every reader relies on (ticket #58).
  $t->block( $a{blocked} )         if $a{blocked};
  $store->save_task($t);
  return $t;
}

sub _render {
  my ( $store, %opt ) = @_;
  local $ENV{NO_COLOR} = 1;
  my $cmd = App::karr::Cmd::Board->new( store => $store, %opt );
  my $buf = '';
  {
    local *STDOUT;
    open STDOUT, '>', \$buf or die $!;
    $cmd->execute( [], [] );
  }
  return $buf;
}

# A default board carrying two archived cards, one of them blocked and
# claimed, plus live work that must keep counting.
sub _default_board {
  my $store = _store('Archive Board');
  _mk( $store, id => 1, title => 'Open one',      status => 'todo' );
  _mk( $store, id => 2, title => 'Open two',      status => 'todo', blocked => 'waiting on review' );
  _mk( $store, id => 3, title => 'Under way',     status => 'in-progress', claimed_by => 'alice' );
  _mk( $store, id => 4, title => 'Shipped it',    status => 'done', claimed_by => 'bob' );
  _mk( $store, id => 5, title => 'Filed away',    status => 'archived' );
  _mk( $store, id => 6, title => 'Filed blocked', status => 'archived',
       blocked => 'stale', claimed_by => 'carol' );
  return $store;
}

subtest 'archived cards leave the default rendering and every footer count' => sub {
  my $out = _render( _default_board() );

  unlike $out, qr/^## Archived$/m,  'no Archived section even though two cards are archived';
  unlike $out, qr/Filed away/,      'archived card title is not rendered';
  unlike $out, qr/Filed blocked/,   'archived blocked card title is not rendered either';

  like $out, qr/^- 1 \| Open one$/m,   'live card still renders';
  like $out, qr/^- 2 \| Open two \| blocked:waiting on review$/m, 'live blocked card still renders';

  # 4 cards on the board (1,2,3,4), not 6: the archive is not on it.
  like $out, qr/^4 tasks \(1 done hidden\)/m,
    'footer totals the board without its archive, done still counted and announced';
  # 1 blocked, not 2 -- and not 0: a live blocked card must still count.
  like $out, qr/\b1 blocked\b/,  'blocked counts the live card only';
  # alice only: bob holds a claim on a finished card, carol on an archived one.
  like $out, qr/\b1 claimed\b/,  'claimed counts the live claim only';
};

subtest '--compact and --json drop the archived column, not the done one' => sub {
  my $store = _default_board();

  my $compact = _render( $store, compact => 1 );
  unlike $compact, qr/^archived\(/m, 'no archived line in --compact';
  like $compact, qr/^done\(1\): 4$/m, 'done column still listed in --compact';
  like $compact, qr/^todo\(2\): 1,2$/m, 'live column unchanged';

  my $json = decode_json( _render( $store, json => 1 ) );
  is $json->{total}, 4, 'json total leaves the archive out';
  my @columns = map { $_->{status} } @{ $json->{columns} };
  is scalar( grep { $_ eq 'archived' } @columns ), 0, 'no archived column in json';
  ok scalar( grep { $_ eq 'done' } @columns ), 'done column is still there';
  unlike _render( $store, json => 1 ), qr/Filed away|Filed blocked/,
    'no archived payload anywhere in the json';

  my $json_done = decode_json( _render( $store, json => 1, done => 1 ) );
  is $json_done->{total}, 4, '--done does not bring the archive back into the total';
  is scalar( grep { $_->{status} eq 'archived' } @{ $json_done->{columns} } ), 0,
    '--done does not bring the archived column back';
};

# A board imported from kanban-md whose final column is named `shipped`.
sub _shipped_board {
  my $store = _store( 'Imported Board', [
    'backlog',
    'todo',
    { name => 'in-progress', require_claim => 1 },
    { name => 'review',      require_claim => 1 },
    'shipped',
    'archived',
  ] );
  _mk( $store, id => 1, title => 'Still open', status => 'todo' );
  _mk( $store, id => 2, title => 'Went out',   status => 'shipped', claimed_by => 'alice' );
  _mk( $store, id => 3, title => 'Old news',   status => 'archived' );
  return $store;
}

subtest 'a board ending in `shipped` hides that column and --done reveals it' => sub {
  my $store = _shipped_board();

  my $out = _render($store);
  unlike $out, qr/^## Shipped$/m, 'the board final column is hidden by default';
  unlike $out, qr/Went out/,      'its card is not rendered';
  unlike $out, qr/^## Archived$/m, 'archived stays out of an imported board too';
  like $out, qr/^- 1 \| Still open$/m, 'open work renders';
  like $out, qr/^2 tasks \(1 shipped hidden\)/m,
    'footer names the column it withheld and counts the board without its archive';

  my $done = _render( $store, done => 1 );
  like $done, qr/^## Shipped$/m,          '--done renders the final column';
  like $done, qr/^- 2 \| Went out$/m,     '--done renders its card';
  unlike $done, qr/hidden/,               '--done drops the hidden-count hint';
  unlike $done, qr/^## Archived$/m,       '--done still leaves the archive out';
};

subtest 'json on a `shipped` board hides and reveals the same column' => sub {
  my $store = _shipped_board();

  my $json = decode_json( _render( $store, json => 1 ) );
  my ($shipped) = grep { $_->{status} eq 'shipped' } @{ $json->{columns} };
  ok $shipped, 'shipped column is present';
  is $shipped->{count}, 1, 'with its real count';
  is_deeply $shipped->{tasks}, [], 'but no payload without --done';
  is $json->{total}, 2, 'total leaves the archived card out';

  my $json_done = decode_json( _render( $store, json => 1, done => 1 ) );
  my ($revealed) = grep { $_->{status} eq 'shipped' } @{ $json_done->{columns} };
  is scalar @{ $revealed->{tasks} }, 1, '--done fills the final column in';
  is $revealed->{tasks}[0]{title}, 'Went out', 'with the card that is in it';
};

subtest 'a card filed as archived counts nowhere, even with no archived column' => sub {
  # kanban-md's IsArchivedStatus also requires the board to configure the
  # column; karr answers that question once, in Config, and `archived` is
  # archived either way -- the same deliberate divergence #229 records.
  my $store = _store( 'No Archive Column', [ 'backlog', 'todo', 'done' ] );
  _mk( $store, id => 1, title => 'Live card',  status => 'todo' );
  _mk( $store, id => 2, title => 'Stray card', status => 'archived', blocked => 'why' );

  my $out = _render($store);
  unlike $out, qr/Stray card/, 'the stray archived card renders nowhere';
  like $out, qr/^1 tasks$/m,   'and is not in the total';
  unlike $out, qr/blocked/,    'nor in the blocked count';
};
}

##############################################################################
# t/37-board-render.t
{
package P_37_board_render;

use strict;
use warnings;
use Test::More;
use lib 't/lib';
use TestGit qw( require_git_c );
require_git_c();
use File::Temp qw( tempdir );
use YAML::XS qw( Dump );
use JSON::MaybeXS qw( decode_json );

use App::karr::Git;
use App::karr::BoardStore;
use App::karr::Task;
use App::karr::Cmd::Board;

sub _init_repo {
  my $repo = tempdir( CLEANUP => 1 );
  system( 'git', 'init', '-q', $repo );
  system( 'git', '-C', $repo, 'config', 'user.email', 'test@example.com' );
  system( 'git', '-C', $repo, 'config', 'user.name', 'Test User' );
  return $repo;
}

my $repo  = _init_repo();
my $git   = App::karr::Git->new( dir => $repo );
$git->write_ref( 'refs/karr/config', Dump( { version => 1, board => { name => 'My Board' } } ) );
my $store = App::karr::BoardStore->new( git => $git );

sub mk {
  my (%a) = @_;
  my $t = App::karr::Task->new(
    id       => $a{id},
    title    => $a{title},
    status   => $a{status},
    priority => $a{priority} // 'medium',
    class    => 'standard',
  );
  $t->due( $a{due} )               if $a{due};
  $t->claimed_by( $a{claimed_by} ) if $a{claimed_by};
  $t->blocked( $a{blocked} )       if $a{blocked};
  $t->tags( $a{tags} )             if $a{tags};
  $store->save_task($t);
}

mk( id => 1, title => 'Write documentation', status => 'todo',        priority => 'high', due => '2026-07-01' );
mk( id => 2, title => 'Review pull requests', status => 'in-progress', claimed_by => 'getty' );
mk( id => 3, title => 'Fix sync race',        status => 'in-progress', priority => 'critical',
    claimed_by => 'alice', blocked => 'waiting on libgit2' );
mk( id => 4, title => 'Ship v0.301',          status => 'done' );
mk( id => 5, title => 'Tagged task',          status => 'todo', tags => [qw( docs urgent )] );

sub render {
  my (%opt) = @_;
  local $ENV{NO_COLOR} = 1;
  my $target_store = delete $opt{store} // $store;
  my $cmd = App::karr::Cmd::Board->new( store => $target_store, %opt );
  my $buf = '';
  {
    local *STDOUT;
    open STDOUT, '>', \$buf or die $!;
    $cmd->execute( [], [] );
  }
  return $buf;
}

subtest 'default kanban-style rendering' => sub {
  my $out = render();

  like $out, qr/^# My Board$/m,                        'board name as h1';
  like $out, qr/^## Todo$/m,                            'status header title-cased';
  like $out, qr/^## In Progress$/m,                     'kebab status -> "In Progress"';
  # CHANGED for ticket #10 (2026-07-02): done tasks are no longer shown by
  # default; this used to assert the opposite ('## Done' always rendered).
  # See the dedicated 'done tasks are hidden by default' subtest below.
  unlike $out, qr/^## Done$/m,                          'Done section omitted by default';

  like $out, qr/^- 1 \| Write documentation \| priority:high \| due:2026-07-01$/m,
    'task line: id | title | priority | due';
  like $out, qr/^- 2 \| Review pull requests \| \@getty$/m,
    'claimed task shows @owner and omits default priority';
  unlike $out, qr/priority:medium/,                     'medium (default) priority is suppressed';
  like $out, qr/^- 3 \| Fix sync race \| priority:critical \| \@alice \| blocked:waiting on libgit2$/m,
    'blocked task shows reason';

  unlike $out, qr/#docs|#urgent/,                       'tags hidden without --tags';

  like $out, qr/^5 tasks/m,                             'footer counts tasks';
  like $out, qr/\bclaimed\b/,                           'footer mentions claimed';
  like $out, qr/\bblocked\b/,                           'footer mentions blocked';
};

subtest '--tags adds an extra tag line' => sub {
  my $out = render( tags => 1 );
  like $out, qr/^- 5 \| Tagged task$/m,                 'tagged task line unchanged';
  like $out, qr/^\s+#docs #urgent$/m,                   'tags on their own indented line';
  unlike $out, qr/Ship v0\.301/,                        'done task stays hidden under --tags too';
};

subtest 'archived empty section is skipped' => sub {
  my $out = render();
  unlike $out, qr/^## Archived$/m, 'empty archived not shown';
};

# --- Ticket #10: hide done tasks by default, add --done to show them -----

subtest 'done tasks hidden by default, footer shows a hidden-count hint' => sub {
  my $out = render();

  unlike $out, qr/^## Done$/m,        'Done section is omitted entirely';
  unlike $out, qr/Ship v0\.301/,      'done task title is not rendered anywhere';
  like $out, qr/^5 tasks \(1 done hidden\)/m,
    'footer pins "N tasks (M done hidden)" with the correct hidden count';
};

subtest '--done renders the Done section as before, no hidden-count hint' => sub {
  my $out = render( done => 1 );

  like $out, qr/^## Done$/m,                       'Done section is rendered with --done';
  like $out, qr/^- 4 \| Ship v0\.301$/m,           'done task line renders like any other status';
  unlike $out, qr/done hidden/,                    'no hidden-count hint when nothing is hidden';
  unlike $out, qr/^5 tasks \(/m,                   'footer count has no parenthetical with --done';
};

subtest 'empty done section: no hint, output unchanged from today' => sub {
  my $repo2  = _init_repo();
  my $git2   = App::karr::Git->new( dir => $repo2 );
  $git2->write_ref( 'refs/karr/config', Dump( { version => 1, board => { name => 'No Done Board' } } ) );
  my $store2 = App::karr::BoardStore->new( git => $git2 );
  $store2->save_task( App::karr::Task->new(
    id => 1, title => 'Only task', status => 'todo', priority => 'medium', class => 'standard',
  ) );

  my $out = render( store => $store2 );
  unlike $out, qr/^## Done$/m,     'empty done section stays hidden, same as today';
  unlike $out, qr/done hidden/,    'no hidden-count hint when there is nothing to hide';
  like $out, qr/^1 tasks$/m,       'footer unaffected when done is empty';
};

subtest 'json board output: same filtering, --done includes done tasks' => sub {
  my $out = render( json => 1 );
  unlike $out, qr/Ship v0\.301/, 'default JSON payload does not leak the done task';

  my $data = decode_json($out);
  ok( $data->{columns}, 'json payload has a columns array' );

  my $out_done = render( json => 1, done => 1 );
  like $out_done, qr/Ship v0\.301/, '--done JSON payload includes the done task';

  my $data_done  = decode_json($out_done);
  my ($done_col) = grep { $_->{status} eq 'done' } @{ $data_done->{columns} };
  ok( $done_col, 'done column is present in the json structure with --done' );
  ok( ( grep { $_->{title} eq 'Ship v0.301' } @{ $done_col->{tasks} // [] } ),
    'done task appears inside the done column with --done' );
};
}

done_testing;
