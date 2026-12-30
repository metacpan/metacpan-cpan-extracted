#!/usr/bin/env perl
# Merged (k402) from the files named at each block; every block has its own
# package, and what it sets in the environment ends with it.
use strict;
use warnings;
use Test::More;
use lib 't/lib';
use TestGit qw( require_git_c );
use TestKarr ();    # its exit override has to precede any App::karr module
require_git_c();

##############################################################################
# t/79-list-sort-semantics.t
{
package P_79_list_sort_semantics;

use strict;
use warnings;
use Test::More;
use lib 't/lib';
use TestGit qw( require_git_c );
require_git_c();
use TestKarr ();
use File::Temp qw( tempdir );
use Cwd qw( abs_path getcwd );
use YAML::XS qw( Dump );

use App::karr::Git;
use App::karr::BoardStore;
use App::karr::Task;
use App::karr::Cmd::List;

# Ticket #66: `karr list --sort` deviated from kanban-md
# (internal/board/sort.go) in three ways, crashed on an unknown field, and --
# the reason this file exists at all -- used the field name straight from argv
# as a method name (`$a->$field`), so `--sort slug` and `--sort to_markdown`
# executed arbitrary App::karr::Task methods.
#
# Probed against the pre-fix code on a board with statuses
# [backlog todo in-progress review done archived] and priorities
# [low medium high critical]:
#
#   --sort status       backlog, backlog, review, todo   (alphabetical)
#   --sort priority     critical, high, medium, low      (reversed vs config)
#   --sort due          undated first, then 01-01/02-01/03-01
#   --sort bogus        Can't locate object method "bogus" ... List.pm line 204, exit 1
#   --sort slug         exit 0, sorted by App::karr::Task::slug
#   --sort <1 task>     exit 0 -- the comparator never ran, so nothing rejected
#
# Everything below pins the fixed behaviour and fails on all of the above.
#
# Note (ticket #91): the probe's priority row matches the current output again
# in direction, but for the opposite reason -- urgency-first is now deliberate
# (the top of the list is what pick would take) and still read from the config,
# so the hardcoded-table failure mode stays pinned by the reordered-board
# subtest, and the t/110-list-priority-urgency-first.t block below pins the pick agreement.
#
# Note (ticket #237): `title` was the one field of kanban-md's seven that
# @SORT_FIELDS never listed, so `karr list --sort title` was a usage error
# (exit 2) rather than a sort. Its subtests live here, with the rest of the
# per-field semantics, rather than in a file of their own: this file already
# enumerates the accepted set in two places -- the usage-message assertion and
# the "every accepted field" loop -- and a second home for the same statement
# would be one more place to forget.

sub _init_repo {
  my $repo = tempdir( CLEANUP => 1 );
  system( 'git', 'init', '-q', $repo ) == 0 or die "git init failed";
  system( 'git', '-C', $repo, 'config', 'user.email', 'test@example.com' );
  system( 'git', '-C', $repo, 'config', 'user.name',  'Test User' );
  return $repo;
}

# A board whose config can be overridden per test, so "config order" is proven
# to come from the config rather than from a second hardcoded table.
sub _board {
  my (%override) = @_;
  my $repo = _init_repo();
  my $git  = App::karr::Git->new( dir => $repo );
  $git->write_ref( 'refs/karr/config',
    Dump( { version => 1, board => { name => 'Sort Board' }, %override } ) );
  return App::karr::BoardStore->new( git => $git );
}

sub mk {
  my ( $store, %a ) = @_;
  my $t = App::karr::Task->new(
    id       => $a{id},
    title    => $a{title},
    status   => $a{status}   // 'backlog',
    priority => $a{priority} // 'medium',
    class    => 'standard',
  );
  $t->due( $a{due} ) if defined $a{due};
  $store->save_task($t);
  return $t;
}

# Returns the task ids in the order `karr list` rendered them. The capture
# carries the :encoding(UTF-8) layer F<bin/karr> installs
# (App::karr::Encoding::enable_std_utf8), because reopening STDOUT drops it and
# the command prints characters.
sub list_ids {
  my ( $store, %opt ) = @_;
  my $cmd = App::karr::Cmd::List->new( store => $store, %opt );
  my $buf = '';
  {
    local *STDOUT;
    open STDOUT, '>:encoding(UTF-8)', \$buf or die $!;
    $cmd->execute( [], [] );
  }
  return [ $buf =~ /^#(\d+)/mg ];
}

# Runs list and returns the error string instead of the ids.
sub list_error {
  my ( $store, %opt ) = @_;
  my $cmd = App::karr::Cmd::List->new( store => $store, %opt );
  my $buf = '';
  my $ok  = eval {
    local *STDOUT;
    open STDOUT, '>:encoding(UTF-8)', \$buf or die $!;
    $cmd->execute( [], [] );
    1;
  };
  return $ok ? undef : $@;
}

subtest '--sort status follows the config order, not the alphabet' => sub {
  my $store = _board();
  mk( $store, id => 1, title => 'in review',   status => 'review' );
  mk( $store, id => 2, title => 'in backlog',  status => 'backlog' );
  mk( $store, id => 3, title => 'in todo',     status => 'todo' );
  mk( $store, id => 4, title => 'in progress', status => 'in-progress' );

  is_deeply list_ids( $store, sort => 'status' ), [ 2, 3, 4, 1 ],
    'backlog, todo, in-progress, review -- the default config order'
    or diag 'alphabetical would be backlog, in-progress, review, todo';
};

subtest '--sort status honours a board that reorders its statuses' => sub {
  # The three columns under test are followed by done + archived so that none
  # of them is the board's *last* status. Since ticket #67 the last column is
  # the terminal one and `list` hides it by default, so a bare
  # [review todo backlog] would have made `backlog` mean "finished" and drop
  # task 2 from the output -- correctly, but for reasons that have nothing to
  # do with the sort order this subtest is about.
  my $store = _board( statuses => [qw( review todo backlog done archived )] );
  mk( $store, id => 1, title => 'in review',  status => 'review' );
  mk( $store, id => 2, title => 'in backlog', status => 'backlog' );
  mk( $store, id => 3, title => 'in todo',    status => 'todo' );

  is_deeply list_ids( $store, sort => 'status' ), [ 1, 3, 2 ],
    'the board config decides the order, so review sorts first here';
};

subtest '--sort priority is urgency-first, agreeing with pick (ticket #91)' => sub {
  my $store = _board();
  mk( $store, id => 1, title => 'crit', priority => 'critical' );
  mk( $store, id => 2, title => 'low',  priority => 'low' );
  mk( $store, id => 3, title => 'high', priority => 'high' );
  mk( $store, id => 4, title => 'med',  priority => 'medium' );

  is_deeply list_ids( $store, sort => 'priority' ), [ 1, 3, 4, 2 ],
    'critical, high, medium, low -- most urgent first, the config order read backwards'
    or diag 'the #66 ordering produced low, medium, high, critical';

  is_deeply list_ids( $store, sort => 'priority', reverse => 1 ), [ 2, 4, 3, 1 ],
    '--reverse gives least-urgent-first';
};

subtest '--sort priority reads urgency from a reordered board, not a hardcoded table' => sub {
  # Deliberately an order no hardcoded critical..low table can produce, in
  # either direction: the last name in the config list is the most urgent.
  my $store = _board( priorities => [qw( high low critical medium )] );
  mk( $store, id => 1, title => 'crit', priority => 'critical' );
  mk( $store, id => 2, title => 'low',  priority => 'low' );
  mk( $store, id => 3, title => 'high', priority => 'high' );
  mk( $store, id => 4, title => 'med',  priority => 'medium' );

  is_deeply list_ids( $store, sort => 'priority' ), [ 4, 1, 2, 3 ],
    'medium sorts first here -- it is the last name in this board\'s priorities';
};

subtest '--sort due puts tasks without a due date last' => sub {
  my $store = _board();
  mk( $store, id => 1, title => 'march',  due => '2026-03-01' );
  mk( $store, id => 2, title => 'undated' );
  mk( $store, id => 3, title => 'jan',    due => '2026-01-01' );
  mk( $store, id => 4, title => 'feb',    due => '2026-02-01' );

  is_deeply list_ids( $store, sort => 'due' ), [ 3, 4, 1, 2 ],
    'dated tasks ascending, the undated one last (kanban-md compareDue: nil sorts last)'
    or diag 'the old ("" cmp) fallback sorted the undated task first';
};

subtest '--sort created/updated stay chronological' => sub {
  my $store = _board();
  my $t1 = App::karr::Task->new( id => 1, title => 'newer', created => '2026-05-01T00:00:00Z' );
  my $t2 = App::karr::Task->new( id => 2, title => 'older', created => '2026-01-01T00:00:00Z' );
  $t1->updated('2026-05-02T00:00:00Z');
  $t2->updated('2026-01-02T00:00:00Z');
  $store->git->save_task_ref($_) for $t1, $t2;    # keep the stamps we set

  is_deeply list_ids( $store, sort => 'created' ), [ 2, 1 ], 'oldest created first';
  is_deeply list_ids( $store, sort => 'updated' ), [ 2, 1 ], 'oldest updated first';
};

subtest '--sort title is case-insensitive and ascending (ticket #237)' => sub {
  my $store = _board();
  mk( $store, id => 1, title => 'banana' );
  mk( $store, id => 2, title => 'Apple' );
  mk( $store, id => 3, title => 'cherry' );

  # Fixture and expected ids taken from kanban-md's TestSortByTitle /
  # TestSortByTitleReverse (internal/board/sort_test.go), unchanged.
  is_deeply list_ids( $store, sort => 'title' ), [ 2, 1, 3 ],
    'Apple, banana, cherry';
  is_deeply list_ids( $store, sort => 'title', reverse => 1 ), [ 3, 1, 2 ],
    '--reverse gives cherry, banana, Apple -- the order kanban-md prints too';
};

subtest '--sort title lowercases before comparing, so capitals do not group' => sub {
  # The reference fixture above cannot tell `lc cmp lc` from a bare `cmp`: its
  # one capital sits on the alphabetically first title either way. This one
  # can -- under a bare `cmp` every capital sorts ahead of every lowercase
  # letter, which is exactly the shortcut the ticket warned against.
  my $store = _board();
  mk( $store, id => 1, title => 'Zebra' );
  mk( $store, id => 2, title => 'apple' );
  mk( $store, id => 3, title => 'Mango' );

  is_deeply list_ids( $store, sort => 'title' ), [ 2, 3, 1 ],
    'apple, Mango, Zebra -- one alphabet, not upper-case first'
    or diag 'a bare cmp would have given Mango, Zebra, apple';
};

subtest '--sort title breaks ties on id, and --reverse reverses them too' => sub {
  my $store = _board();
  mk( $store, id => 1, title => 'same title' );
  mk( $store, id => 2, title => 'SAME TITLE' );
  mk( $store, id => 3, title => 'Same Title' );
  mk( $store, id => 4, title => 'other' );

  # The `|| $a->id <=> $b->id` tie-break in _sort decides here; the comparator
  # returns 0 for all three. kanban-md leaves ties to sort.SliceStable, whose
  # input is id-ascending, so it prints the same run.
  is_deeply list_ids( $store, sort => 'title' ), [ 4, 1, 2, 3 ],
    'titles equal under lc() come out in id order';

  # --reverse is a `reverse` of the finished list, not a flipped comparator,
  # so the tied run turns around with everything else. kanban-md negates its
  # less() instead, which makes it true in both directions for a tie and walks
  # each equal element to the front of its run in insertionSort -- the same
  # descending id order, reached by a different route.
  is_deeply list_ids( $store, sort => 'title', reverse => 1 ), [ 3, 2, 1, 4 ],
    '--reverse reverses the whole result, tied titles included';
};

subtest '--sort title compares characters, so non-ASCII lands after ASCII' => sub {
  # Titles are characters by the time the comparator sees them, so lc() gets
  # Unicode case rules and U+00C4 folds to U+00E4: the two umlaut titles below
  # compare as the same case. What lc()+cmp does not do is collate -- the
  # order is by codepoint, so every title opening with a non-ASCII letter
  # sorts behind every ASCII one, and "Apfel" does not land next to
  # "\x{c4}pfel". Predictable, not locale-aware, and not claimed to be.
  my $store = _board();
  mk( $store, id => 1, title => "\x{c4}pfelkuchen" );
  mk( $store, id => 2, title => "\x{e4}pfel" );
  mk( $store, id => 3, title => 'zzz' );

  is_deeply list_ids( $store, sort => 'title' ), [ 3, 2, 1 ],
    'zzz first (ASCII), then the umlaut pair case-insensitively'
    or diag 'a bare cmp would have given zzz, then the capital umlaut first';
};

subtest 'an unknown --sort field is a usage error, not a method call' => sub {
  my $store = _board();
  mk( $store, id => 1, title => 'one' );
  mk( $store, id => 2, title => 'two' );

  my $err = list_error( $store, sort => 'bogus' );
  ok defined $err, '--sort bogus dies';
  like $err, qr/^Usage: karr list --sort /,
    'the message is a Usage: line (bin/karr maps that to exit 2, ADR 0002)';
  like $err, qr/\Qid|title|status|priority|created|updated|due\E/,
    'it lists the accepted fields';
  like $err, qr/\Qbogus\E/, 'it echoes the rejected value';
  unlike $err, qr/Can't locate object method/,
    'no raw Perl method-resolution error reaches the user';
  unlike $err, qr/List\.pm line \d+/,
    'no karr source location leaks into the message';
};

subtest 'a --sort field naming a real Task method is refused before it is called' => sub {
  my $store = _board();
  mk( $store, id => 1, title => 'one' );
  mk( $store, id => 2, title => 'two' );

  # A sentinel method: if the comparator ever turns argv into a method name
  # again, this fires and the assertions below fail with its message instead
  # of the usage error.
  no warnings 'once';
  local *App::karr::Task::karr_sort_sentinel = sub { die "argv reached a method call\n" };

  for my $field (qw( karr_sort_sentinel slug to_markdown to_frontmatter )) {
    my $err = list_error( $store, sort => $field );
    like $err, qr/^Usage: karr list --sort /,
      "--sort $field is rejected as a usage error";
    unlike $err, qr/argv reached a method call/,
      "--sort $field never invoked the method";
  }
};

subtest 'an unknown --sort field is rejected even when the comparator would never run' => sub {
  for my $count ( 0, 1 ) {
    my $store = _board();
    mk( $store, id => 1, title => 'solo' ) if $count;
    my $err = list_error( $store, sort => 'bogus' );
    like $err, qr/^Usage: karr list --sort /,
      "rejected on a $count-task board too (the old code only crashed with >= 2 tasks)";
  }
};

subtest 'every accepted field is still accepted' => sub {
  my $store = _board();
  mk( $store, id => 1, title => 'one', due => '2026-01-01' );
  mk( $store, id => 2, title => 'two' );

  for my $field (qw( id title status priority created updated due )) {
    is list_error( $store, sort => $field ), undef, "--sort $field works";
  }
  is_deeply list_ids($store), [ 1, 2 ], 'the default sort is still by id';
};

subtest 'the CLI exits 2 on a bad --sort value (ADR 0002)' => sub {
  my $ROOT = abs_path('.');
  my $repo = _init_repo();

  # In-process (t/lib/TestKarr.pm). The refusal below also goes to a real
  # bin/karr once, for the process's own exit status (k402).
  my $run = sub { return TestKarr::run_karr( $repo, @_ ) };

  is $run->( 'init', '--name', 'Sort Board' )->{exit}, 0, 'setup: karr init exits 0';
  is $run->( 'create', '--title', 'one' )->{exit}, 0, 'setup: first task created';
  is $run->( 'create', '--title', 'two' )->{exit}, 0, 'setup: second task created';

  my $bad = TestKarr::run_karr_subproc( $repo, 'list', '--sort', 'bogus' );
  is $bad->{exit}, 2, 'karr list --sort bogus exits 2, not 1'
    or diag "stderr: $bad->{stderr}";
  like $bad->{stderr}, qr/^Usage: karr list --sort /m, 'stderr is the usage line';
  unlike $bad->{stderr}, qr/ at \S+ line \d+/, 'stderr carries no file:line suffix';

  my $good = $run->( 'list', '--sort', 'priority' );
  is $good->{exit}, 0, 'a valid --sort still exits 0';

  # The ticket's own repro: this was the usage error, seen from the CLI rather
  # than from the comparator table.
  my $titled = $run->( 'list', '--sort', 'title' );
  is $titled->{exit}, 0, 'karr list --sort title exits 0 (ticket #237)'
    or diag "stderr: $titled->{stderr}";
  is_deeply [ $titled->{stdout} =~ /^#(\d+)/mg ], [ 1, 2 ],
    '...and sorts by it: "one" before "two"';
};
}

##############################################################################
# t/110-list-priority-urgency-first.t
{
package P_110_list_priority_urgency_first;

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
use App::karr::Cmd::List;
use App::karr::Cmd::Pick;

# Ticket #91: `karr list --sort priority` and `karr pick` disagreed about
# which end of the list is urgent. The #66 fix had made the list follow the
# config's priority order ascending, like kanban-md's compareTasks
# (internal/board/sort.go:29 -- PriorityIndex(a) < PriorityIndex(b)), so with
# the default priorities [low medium high critical] the least urgent task sat
# on top, while pick ranks critical first via App::karr::Config->
# priority_order. Both were defensible alone; together they were a trap.
#
# karr now deliberately deviates from kanban-md here: the list reads the
# config's priority list most-urgent-last and sorts descending, so its top
# line is the task pick would hand out. This file pins that agreement and
# fails on the pre-#91 comparator, which answered [2 4 3 1] below.

sub _init_repo {
  my $repo = tempdir( CLEANUP => 1 );
  system( 'git', 'init', '-q', $repo ) == 0 or die "git init failed";
  system( 'git', '-C', $repo, 'config', 'user.email', 'test@example.com' );
  system( 'git', '-C', $repo, 'config', 'user.name',  'Test User' );
  return $repo;
}

# A default board -- the store's merged defaults supply the priorities
# [low medium high critical] -- holding one open task per priority, with ids
# deliberately not in urgency order.
sub _board {
  my $repo = _init_repo();
  my $git  = App::karr::Git->new( dir => $repo );
  $git->write_ref( 'refs/karr/config',
    Dump( { version => 1, board => { name => 'T' } } ) );
  my $store = App::karr::BoardStore->new( git => $git );
  my %prio = ( 1 => 'critical', 2 => 'low', 3 => 'high', 4 => 'medium' );
  for my $id ( sort { $a <=> $b } keys %prio ) {
    $store->save_task(
      App::karr::Task->new(
        id       => $id,
        title    => "$prio{$id} task",
        status   => 'todo',
        priority => $prio{$id},
        class    => 'standard',
      )
    );
  }
  return $store;
}

# The ids in the order `karr list` rendered them. Same capture as
# t/79-list-sort-semantics.t: the :encoding(UTF-8) layer bin/karr installs
# (App::karr::Encoding::enable_std_utf8), because reopening STDOUT drops it.
sub list_ids {
  my ( $store, %opt ) = @_;
  my $cmd = App::karr::Cmd::List->new( store => $store, %opt );
  my $buf = '';
  {
    local *STDOUT;
    open STDOUT, '>:encoding(UTF-8)', \$buf or die $!;
    $cmd->execute( [], [] );
  }
  return [ $buf =~ /^#(\d+)/mg ];
}

subtest 'pick takes the tasks in exactly the list order' => sub {
  my $store = _board();
  my @picked;
  for my $round ( 1 .. 4 ) {
    my $cmd = App::karr::Cmd::Pick->new( store => $store, claim => 'agent-test' );
    my $buf = '';
    my $err = do {
      local $@;
      eval {
        local *STDOUT;
        open STDOUT, '>', \$buf or die $!;
        $cmd->execute( [], [] );
      };
      $@;
    };
    is $err, '', "pick round $round does not die" or diag "died with: $err";
    my ($id) = $buf =~ /^Picked task (\d+):/m;
    push @picked, $id;
  }
  is_deeply \@picked, [ 1, 3, 4, 2 ],
    'pick order is the list order: the top line is what pick would take'
    or diag 'pre-#91 the list opened with task 2 (low) while pick took task 1 (critical)';
};
}

##############################################################################
# t/252-list-filter-limit-options.t
{
package P_252_list_filter_limit_options;

use strict;
use warnings;
use Test::More;
use lib 't/lib';
use TestGit qw( require_git_c );
require_git_c();
use TestKarr ();
use File::Temp qw( tempdir );
use Cwd qw( abs_path getcwd );
use YAML::XS qw( Dump );

use App::karr::Git;
use App::karr::BoardStore;
use App::karr::Task;
use App::karr::Cmd::List;

# Ticket #252: the scope decision on kanban-md's list filter set. Three of the
# four options the maintainer accepted are pinned here -- --limit/-n, --class
# and --blocked/--not-blocked. The fourth, --unclaimed, landed after these and
# is pinned in a block of t/198-pick-rules-shared.t: its
# one hard requirement was to reuse App::karr::Role::PickRules/pickable's claim
# test rather than spell a second one, and that test was not reachable on its
# own until it was lifted into App::karr::Role::ClaimTimeout/claim_held.
# Nothing here asserts anything about --unclaimed, which is why this file did
# not have to change when it landed.
#
# Probed against the pre-change code on a default board:
#
#   karr list --limit 2      Unknown option: limit          (exit 2)
#   karr list -n 2           Unknown option: n              (exit 2)
#   karr list --class expedite   Unknown option: class      (exit 2)
#   karr list --blocked      Unknown option: blocked        (exit 2)
#
# The interesting assertions are not "the option exists" but the three
# decisions taken with it: the cut happens after the sort and on every output
# form, an unknown class is a usage error rather than an empty list, and
# --blocked with --not-blocked is refused instead of silently resolved.

sub _init_repo {
  my $repo = tempdir( CLEANUP => 1 );
  system( 'git', 'init', '-q', $repo ) == 0 or die "git init failed";
  system( 'git', '-C', $repo, 'config', 'user.email', 'test@example.com' );
  system( 'git', '-C', $repo, 'config', 'user.name',  'Test User' );
  return $repo;
}

# A board whose config can be overridden per test, so "the board's classes"
# is proven to come from the board rather than from a hardcoded default list.
sub _board {
  my (%override) = @_;
  my $repo = _init_repo();
  my $git  = App::karr::Git->new( dir => $repo );
  $git->write_ref( 'refs/karr/config',
    Dump( { version => 1, board => { name => 'Filter Board' }, %override } ) );
  return App::karr::BoardStore->new( git => $git );
}

sub mk {
  my ( $store, %a ) = @_;
  my $t = App::karr::Task->new(
    id       => $a{id},
    title    => $a{title},
    status   => $a{status}   // 'backlog',
    priority => $a{priority} // 'medium',
    class    => $a{class}    // 'standard',
  );
  $t->block( $a{block_reason} ) if $a{blocked};
  $store->save_task($t);
  return $t;
}

# Returns the task ids in the order `karr list` rendered them, from whichever
# output form the options ask for. The capture carries the :encoding(UTF-8)
# layer F<bin/karr> installs (App::karr::Encoding::enable_std_utf8), because
# reopening STDOUT drops it and the command prints characters.
sub list_out {
  my ( $store, %opt ) = @_;
  my $cmd = App::karr::Cmd::List->new( store => $store, %opt );
  my $buf = '';
  {
    local *STDOUT;
    open STDOUT, '>:encoding(UTF-8)', \$buf or die $!;
    $cmd->execute( [], [] );
  }
  return $buf;
}

sub list_ids {
  my ( $store, %opt ) = @_;
  return [ list_out( $store, %opt ) =~ /^#(\d+)/mg ];
}

# JSON goes through the same capture; the ids are read out of the payload
# rather than off a rendered line, so --limit is proven on the machine-readable
# form and not just on the two text ones.
sub list_json_ids {
  my ( $store, %opt ) = @_;
  my $out = list_out( $store, %opt, json => 1 );
  return [ $out =~ /"id":(\d+)/g ];
}

sub list_error {
  my ( $store, %opt ) = @_;
  my $cmd = App::karr::Cmd::List->new( store => $store, %opt );
  my $buf = '';
  my $ok  = eval {
    local *STDOUT;
    open STDOUT, '>:encoding(UTF-8)', \$buf or die $!;
    $cmd->execute( [], [] );
    1;
  };
  return $ok ? undef : $@;
}

#### --limit / -n

subtest '--limit cuts the result, and 0 means no limit' => sub {
  my $store = _board();
  mk( $store, id => $_, title => "task $_" ) for 1 .. 5;

  is_deeply list_ids( $store, limit => 2 ), [ 1, 2 ], '--limit 2 keeps the first two';
  is_deeply list_ids( $store, limit => 0 ), [ 1 .. 5 ],
    '--limit 0 is the whole board, not an empty list (kanban-md: `if Limit > 0`)';
  is_deeply list_ids($store), [ 1 .. 5 ], 'the default is 0, so no limit';
  is_deeply list_ids( $store, limit => 99 ), [ 1 .. 5 ],
    'a limit larger than the result set is not an error and cuts nothing';
  is_deeply list_ids( $store, limit => 1 ), [1], 'a limit of one keeps exactly one';
};

subtest '--limit cuts after the sort, not before it' => sub {
  # The whole reason the cut is the last stage. Ids ascend while urgency
  # descends, so a limit applied before the sort would keep tasks 1 and 2 --
  # the two least urgent -- and then order those two. kanban-md's board.List
  # runs Filter, Sort, then the slice for the same reason.
  my $store = _board();
  mk( $store, id => 1, title => 'lowest',  priority => 'low' );
  mk( $store, id => 2, title => 'medium',  priority => 'medium' );
  mk( $store, id => 3, title => 'high',    priority => 'high' );
  mk( $store, id => 4, title => 'crit',    priority => 'critical' );

  is_deeply list_ids( $store, sort => 'priority', limit => 2 ), [ 4, 3 ],
    'the two most urgent, not the two lowest ids put in order'
    or diag 'cutting before the sort would have given 1, 2';

  is_deeply list_ids( $store, sort => 'priority', reverse => 1, limit => 2 ), [ 1, 2 ],
    '--reverse is applied before the cut too, so the head is the other end';
};

subtest '--limit cuts after the filters, so the N are N matches' => sub {
  # Filtering after the cut would take the first three ids and then keep only
  # the high ones among them -- two tasks, not three.
  my $store = _board();
  mk( $store, id => 1, title => 'a', priority => 'high' );
  mk( $store, id => 2, title => 'b', priority => 'low' );
  mk( $store, id => 3, title => 'c', priority => 'high' );
  mk( $store, id => 4, title => 'd', priority => 'high' );

  is_deeply list_ids( $store, priority => 'high', limit => 3 ), [ 1, 3, 4 ],
    'three high tasks, not the high ones among the first three';
};

subtest '--limit applies to --json and --compact as well as the table' => sub {
  my $store = _board();
  mk( $store, id => $_, title => "task $_" ) for 1 .. 4;

  is_deeply list_json_ids( $store, limit => 2 ), [ 1, 2 ], '--json is cut';
  is_deeply list_ids( $store, compact => 1, limit => 2 ), [ 1, 2 ], '--compact is cut';
  is_deeply list_ids( $store, limit => 2 ), [ 1, 2 ], 'the table is cut';

  # The footer counts what was printed, not what matched: it names the rows
  # above it, and a table of two rows saying "4 task(s)" would be reporting a
  # number the reader cannot see.
  like list_out( $store, limit => 2 ), qr/^2 task\(s\)$/m,
    'the footer counts the rows shown';
};

subtest 'a negative --limit is a usage error, not silently unlimited' => sub {
  # kanban-md's `if opts.Limit > 0` swallows a negative back into "no limit",
  # so `--limit -1` prints the whole board. karr answers the way `show --last`
  # and `log --last` answer theirs (#76, #151, ADR 0002). Note the asymmetry
  # those two do not have: 0 is legal here, because 0 means "all of them".
  my $store = _board();
  mk( $store, id => 1, title => 'one' );

  my $err = list_error( $store, limit => -1 );
  ok defined $err, '--limit -1 dies';
  like $err, qr/^Usage error: --limit must be 0 or greater \(got -1\)/,
    'the message carries the Usage error: marker bin/karr maps to exit 2';
  is list_error( $store, limit => 0 ), undef, '--limit 0 is still accepted';
};

#### --class

subtest '--class filters on the class of service' => sub {
  my $store = _board();
  mk( $store, id => 1, title => 'normal',   class => 'standard' );
  mk( $store, id => 2, title => 'urgent',   class => 'expedite' );
  mk( $store, id => 3, title => 'deadline', class => 'fixed-date' );
  mk( $store, id => 4, title => 'also urgent', class => 'expedite' );

  is_deeply list_ids( $store, class => 'expedite' ), [ 2, 4 ], 'only the expedite cards';
  is_deeply list_ids( $store, class => 'standard' ), [1],      'only the standard card';
  is_deeply list_ids($store), [ 1 .. 4 ], 'without --class every class is listed';
};

subtest '--class narrows alongside the other filters, it does not replace them' => sub {
  my $store = _board();
  mk( $store, id => 1, title => 'urgent low',  class => 'expedite', priority => 'low' );
  mk( $store, id => 2, title => 'urgent high', class => 'expedite', priority => 'high' );
  mk( $store, id => 3, title => 'plain high',  class => 'standard', priority => 'high' );

  is_deeply list_ids( $store, class => 'expedite', priority => 'high' ), [2],
    'class AND priority, as every other filter pair here combines';
};

subtest 'an unknown --class is a usage error naming the board classes' => sub {
  # The deliberate divergence from kanban-md, whose filter is a bare string
  # equality (internal/board/filter.go): there `--class bogus` prints an empty
  # list, which reads as "no such work" when the truth is "no such class".
  my $store = _board();
  mk( $store, id => 1, title => 'one', class => 'expedite' );

  my $err = list_error( $store, class => 'bogus' );
  ok defined $err, '--class bogus dies instead of printing nothing';
  like $err, qr/^Usage error: invalid class "bogus"/,
    'the message carries the Usage error: marker (exit 2, ADR 0002)';
  like $err, qr/valid: .*expedite/, 'it names the classes the board has';
  unlike $err, qr/List\.pm line \d+/, 'no karr source location leaks out';
};

subtest 'the classes named are the board\'s own, not a default list' => sub {
  # Same guarantee pick_rank makes: a board imported from kanban-md can name
  # anything, and the rejection has to talk about that board.
  my $store = _board( classes => [qw( routine rush )] );
  mk( $store, id => 1, title => 'one', class => 'rush' );

  is_deeply list_ids( $store, class => 'rush' ), [1], 'a board-specific class filters';

  my $err = list_error( $store, class => 'expedite' );
  like $err, qr/valid: routine, rush/,
    'expedite is rejected on a board that does not list it, and the two it does are named';
};

subtest 'an empty --class is refused rather than matching nothing' => sub {
  my $store = _board();
  mk( $store, id => 1, title => 'one' );

  my $err = list_error( $store, class => '' );
  like $err, qr/^Usage error: invalid class/,
    'the empty string is not a class, so it is a usage error (#243)';
};

#### --blocked / --not-blocked

subtest '--blocked and --not-blocked split the board' => sub {
  # Fixture from kanban-md's makeTasksWithBlocked (internal/board/filter_test.go),
  # with its TestFilterBlocked / TestFilterNotBlocked / TestFilterBlockedNil
  # expectations.
  my $store = _board();
  mk( $store, id => 1, title => 'Normal',       status => 'backlog' );
  mk( $store, id => 2, title => 'Blocked',      status => 'in-progress',
      blocked => 1, block_reason => 'waiting' );
  mk( $store, id => 3, title => 'Also blocked', status => 'todo',
      blocked => 1, block_reason => 'dependency' );
  mk( $store, id => 4, title => 'Not blocked',  status => 'in-progress' );

  is_deeply list_ids( $store, blocked     => 1 ), [ 2, 3 ], '--blocked keeps the two blocked cards';
  is_deeply list_ids( $store, not_blocked => 1 ), [ 1, 4 ], '--not-blocked keeps the other two';
  is_deeply list_ids($store), [ 1 .. 4 ], 'neither flag leaves all four in place';
};

subtest '--blocked reads the same flag the meta column prints' => sub {
  # Task::_normalize_blocked guarantees has_blocked is true exactly when the
  # card is blocked, so the filter and the rendered "blocked" cannot disagree
  # (ticket #58). A `blocked: false` document is the case that used to be able
  # to say one thing and show another.
  my $store = _board();
  $store->save_task(
    App::karr::Task->from_string(
      "---\nid: 1\ntitle: says false\nstatus: backlog\npriority: medium\n"
        . "class: standard\nblocked: false\nblock_reason: stale\n"
        . "created: 2026-01-01T00:00:00Z\nupdated: 2026-01-01T00:00:00Z\n---\n"
    )
  );
  mk( $store, id => 2, title => 'really blocked', blocked => 1, block_reason => 'why' );

  is_deeply list_ids( $store, blocked => 1 ), [2],
    '`blocked: false` is not blocked, however the reason field reads';
  is_deeply list_ids( $store, not_blocked => 1 ), [1], '...and it lands on the other side';

  my $out = list_out($store);
  like $out,   qr/^#2 .*\[.*blocked.*\]/m, 'the card the filter keeps is the card that renders blocked';
  unlike $out, qr/^#1 .*\bblocked\b/m,     'and the other one renders no blocked marker';
};

subtest '--blocked with --not-blocked is a usage error, not a silent winner' => sub {
  # kanban-md tests `if blocked` first and lets it win without a word
  # (cmd/list.go). karr refuses the pair, as it does for edit --claim/--release
  # and move --next/--prev (ticket #235): nobody types both on purpose.
  my $store = _board();
  mk( $store, id => 1, title => 'open' );
  mk( $store, id => 2, title => 'stuck', blocked => 1, block_reason => 'why' );

  my $err = list_error( $store, blocked => 1, not_blocked => 1 );
  ok defined $err, 'the pair dies';
  like $err, qr/^Usage error: cannot use --blocked and --not-blocked together/,
    'the message names both flags and carries the exit-2 marker';
  unlike $err, qr/List\.pm line \d+/, 'no karr source location leaks out';

  # The refusal is decided before anything is read, so nothing was printed
  # first -- a half-rendered table followed by an error is the shape ADR 0002
  # exists to avoid.
  is list_error( $store, blocked => 1 ),     undef, 'each flag alone is still fine';
  is list_error( $store, not_blocked => 1 ), undef, '...both of them';
};

#### the CLI, where the exit codes live

subtest 'the CLI wires all three options and their exit codes (ADR 0002)' => sub {
  my $ROOT = abs_path('.');
  my $repo = _init_repo();

  # In-process (t/lib/TestKarr.pm). The refusal below also goes to a real
  # bin/karr once, for the process's own exit status (k402).
  my $run = sub { return TestKarr::run_karr( $repo, @_ ) };

  is $run->( 'init', '--name', 'Filter Board' )->{exit}, 0, 'setup: karr init exits 0';
  is $run->( 'create', '--title', 'one', '--priority', 'low' )->{exit}, 0, 'setup: task 1';
  is $run->( 'create', '--title', 'two', '--priority', 'critical', '--class', 'expedite' )->{exit},
    0, 'setup: task 2';
  is $run->( 'create', '--title', 'three', '--priority', 'high' )->{exit}, 0, 'setup: task 3';
  is $run->( 'edit', '3', '--block', 'waiting' )->{exit}, 0, 'setup: task 3 blocked';

  my $limited = $run->( 'list', '--sort', 'priority', '-n', '2' );
  is $limited->{exit}, 0, '-n is accepted as the short form of --limit';
  is_deeply [ $limited->{stdout} =~ /^#(\d+)/mg ], [ 2, 3 ],
    'the two most urgent, in urgency order';

  my $classed = $run->( 'list', '--class', 'expedite' );
  is $classed->{exit}, 0, '--class is accepted';
  is_deeply [ $classed->{stdout} =~ /^#(\d+)/mg ], [2], 'and filters';

  my $blocked = $run->( 'list', '--blocked' );
  is $blocked->{exit}, 0, '--blocked is accepted';
  is_deeply [ $blocked->{stdout} =~ /^#(\d+)/mg ], [3], 'and filters';

  my $unblocked = $run->( 'list', '--not-blocked' );
  is $unblocked->{exit}, 0, '--not-blocked is accepted in its dashed spelling';
  is_deeply [ $unblocked->{stdout} =~ /^#(\d+)/mg ], [ 1, 2 ], 'and filters';

  my $bad_class = TestKarr::run_karr_subproc( $repo, 'list', '--class', 'bogus' );
  is $bad_class->{exit}, 2, 'karr list --class bogus exits 2, not 0 with an empty list'
    or diag "stderr: $bad_class->{stderr}";
  like $bad_class->{stderr}, qr/^Usage error: invalid class "bogus"/m, 'stderr names the value';
  is $bad_class->{stdout}, '', 'and nothing was printed on stdout';

  my $neg = $run->( 'list', '--limit', '-1' );
  is $neg->{exit}, 2, 'a negative --limit exits 2';
  like $neg->{stderr}, qr/--limit must be 0 or greater/, 'stderr says why';

  # Written --not-blocked first on purpose. MooX::Options rewrites a dashed
  # long option to its underscore name in a pre-pass over @ARGV, but a
  # preceding flag swallows the next argv element as its own value before that
  # pre-pass reaches it -- so `--blocked --not-blocked` reports "Unknown
  # option: not-blocked" instead. Same exit code, wrong sentence, and it is not
  # this option's bug: `karr list --json --claimed-by NAME` has always failed
  # the same way. Filed separately (#256); this asserts the message karr owns.
  my $both = $run->( 'list', '--not-blocked', '--blocked' );
  is $both->{exit}, 2, 'both blocked flags together exit 2';
  like $both->{stderr}, qr/cannot use --blocked and --not-blocked together/,
    'stderr refuses the pair rather than picking one';
};
}

##############################################################################
# t/275-list-claim-and-hidden-footer.t
{
package P_275_list_claim_and_hidden_footer;

use strict;
use warnings;
use Test::More;
use lib 't/lib';
use TestGit qw( require_git_c );
require_git_c();
use File::Temp qw( tempdir );
use Time::Piece;
use YAML::XS qw( Dump );
use JSON::MaybeXS qw( decode_json );

use App::karr::Git;
use App::karr::BoardStore;
use App::karr::Task;
use App::karr::Cmd::List;
use App::karr::Cmd::Board;

# Ticket #275: `karr list` showed no claim holder, and its footer said
# "0 task(s)" on a board whose every card was done -- the count was true and
# the silence hid that 263 finished cards sat behind the default filter.
#
# Two things are pinned here:
#
#   * the table shows a live claim as @name in the meta bracket, using the
#     same test --unclaimed and pick apply (App::karr::Role::ClaimTimeout/
#     claim_held) and the CONTEXT.md rule that a claim on a terminal card is
#     provenance, not a lease: an expired claim is not shown, and neither is
#     one on a finished card;
#
#   * the footer names what the default filter hid, with the same count
#     `karr board`'s footer prints -- computed by the same helper
#     (App::karr::Board), so the two commands cannot drift.

sub _init_repo {
  my $repo = tempdir( CLEANUP => 1 );
  system( 'git', 'init', '-q', $repo ) == 0 or die "git init failed";
  system( 'git', '-C', $repo, 'config', 'user.email', 'test@example.com' );
  system( 'git', '-C', $repo, 'config', 'user.name',  'Test User' );
  return $repo;
}

# A board whose config can be overridden per test, so the claim window and the
# final column are the board's and not a default that happens to agree.
sub _board {
  my (%override) = @_;
  my $repo = _init_repo();
  my $git  = App::karr::Git->new( dir => $repo );
  $git->write_ref( 'refs/karr/config',
    Dump( { version => 1, board => { name => 'Claim Board' }, %override } ) );
  return App::karr::BoardStore->new( git => $git );
}

sub ago {
  my ($secs) = @_;
  return gmtime( time - $secs )->datetime . 'Z';
}

sub mk {
  my ( $store, %a ) = @_;
  my $t = App::karr::Task->new(
    id       => $a{id},
    title    => $a{title},
    status   => $a{status}   // 'todo',
    priority => $a{priority} // 'medium',
    class    => 'standard',
  );
  $t->claimed_by( $a{claimed_by} ) if $a{claimed_by};
  $t->claimed_at( $a{claimed_at} ) if $a{claimed_at};
  $store->save_task($t);
  return $t;
}

sub list_out {
  my ( $store, %opt ) = @_;
  my $cmd = App::karr::Cmd::List->new( store => $store, %opt );
  my $buf = '';
  {
    local *STDOUT;
    open STDOUT, '>:encoding(UTF-8)', \$buf or die $!;
    $cmd->execute( [], [] );
  }
  return $buf;
}

sub board_out {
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

#### the claim in the meta bracket

subtest 'a live claim shows as @name in the meta bracket' => sub {
  my $store = _board();
  mk( $store, id => 1, title => 'held', claimed_by => 'agent-fox', claimed_at => ago(60) );
  mk( $store, id => 2, title => 'free' );

  my $out = list_out($store);
  like $out, qr/^#1\s+todo held \[medium, \@agent-fox\]$/m,
    'the live claim renders as @name in the meta bracket';
  unlike $out, qr/^#2\s+todo free \[\@/m,
    'a card nobody holds gets no @name';
};

subtest 'an expired claim is not shown -- the test is claim_held, not the field' => sub {
  my $store = _board();
  mk( $store, id => 1, title => 'stale', claimed_by => 'agent-gone', claimed_at => ago( 3 * 3600 ) );

  my $out = list_out($store);
  unlike $out, qr/\@agent-gone/,
    'a claim past the board timeout is not shown, though the name is still on the card';
};

subtest 'a claim with no stamp cannot expire, so it shows' => sub {
  my $store = _board();
  mk( $store, id => 1, title => 'undated', claimed_by => 'agent-nostamp' );

  like list_out($store), qr/^#1\s+todo undated \[medium, \@agent-nostamp\]$/m,
    'a claim with no claimed_at is held, exactly as --unclaimed and pick read it';
};

subtest 'a claim on a finished card is provenance, not a lease -- not shown' => sub {
  my $store = _board();
  mk( $store, id => 1, title => 'finished', status => 'done',
      claimed_by => 'agent-fox', claimed_at => ago(60) );

  my $out = list_out( $store, status => 'done' );
  like $out, qr/^#1\s+done finished \[medium\]$/m, 'the done card itself is listed with --status done';
  unlike $out, qr/\@agent-fox/,
    'but its claim is not rendered -- the terminal-card rule from CONTEXT.md';

  # The same card's --json still carries the field, as provenance -- the detail
  # views keep it, only the board-style renderings drop it.
  my $json = decode_json( list_out( $store, status => 'done', json => 1 ) );
  is $json->[0]{claimed_by}, 'agent-fox', '--json keeps claimed_by on a finished card';
};

subtest '--compact stays claim-free, matching board --compact' => sub {
  my $store = _board();
  mk( $store, id => 1, title => 'held', claimed_by => 'agent-fox', claimed_at => ago(60) );

  my $out = list_out( $store, compact => 1 );
  like $out, qr/^#1\s+todo held$/m, 'the compact line is the task line, no @name';
  unlike $out, qr/\@agent-fox/, 'no claim token in compact output';
};

#### the footer's hidden-done hint

subtest 'the footer names what the default filter hid' => sub {
  my $store = _board();
  mk( $store, id => 1, title => 'open one' );
  mk( $store, id => 2, title => 'open two' );
  mk( $store, id => 3, title => 'done one', status => 'done' );
  mk( $store, id => 4, title => 'done two', status => 'done' );

  my $out = list_out($store);
  like $out, qr/^2 task\(s\) \(2 done hidden; --status done to include\)$/m,
    'the footer counts the visible tasks and names the hidden column';
};

subtest 'the hidden count is the same one board prints -- shared computation' => sub {
  my $store = _board();
  mk( $store, id => 1, title => 'open' );
  mk( $store, id => 2, title => 'done', status => 'done' );

  my $list  = list_out($store);
  my $board = board_out($store);
  like $list,  qr/\(1 done hidden; --status done to include\)/m, 'list names 1 done hidden';
  like $board, qr/^2 tasks \(1 done hidden\)/m,                   'board names the same 1';
};

subtest 'no hint when nothing was hidden' => sub {
  my $store = _board();
  mk( $store, id => 1, title => 'open' );

  my $out = list_out($store);
  like $out, qr/^1 task\(s\)$/m, 'plain footer';
  unlike $out, qr/hidden/, 'no hint when the default filter hid nothing';
};

subtest 'no hint when --status or --archived replaced the default filter' => sub {
  my $store = _board();
  mk( $store, id => 1, title => 'open' );
  mk( $store, id => 2, title => 'done', status => 'done' );

  unlike list_out( $store, status => 'todo' ), qr/hidden/,
    '--status asks for a set by name, so nothing was hidden by the default filter';
  unlike list_out( $store, archived => 1 ), qr/hidden/,
    '--archived is a status filter too, and the hint would be a lie there';
};

subtest 'a board whose final column is shipped names shipped in the hint' => sub {
  my $store = _board( statuses => [qw( todo shipped archived )] );
  mk( $store, id => 1, title => 'open' );
  mk( $store, id => 2, title => 'shipped one', status => 'shipped' );

  my $out = list_out($store);
  like $out, qr/^1 task\(s\) \(1 shipped hidden; --status shipped to include\)$/m,
    'the hint names the board\'s own final column, not a hardcoded done';
};

subtest 'the hint survives --limit: it counts what the filter hid, not the cut' => sub {
  my $store = _board();
  mk( $store, id => 1, title => 'open one' );
  mk( $store, id => 2, title => 'open two' );
  mk( $store, id => 3, title => 'done', status => 'done' );

  my $out = list_out( $store, limit => 1 );
  like $out, qr/^1 task\(s\) \(1 done hidden; --status done to include\)$/m,
    'the visible count is the cut, the hidden count is the filter\'s';
};
}

##############################################################################
# t/279-group-by.t
{
package P_279_group_by;

use strict;
use warnings;
use Test::More;
use lib 't/lib';
use TestGit qw( require_git_c );
require_git_c();
use TestKarr ();
use File::Temp qw( tempdir );
use Cwd qw( abs_path getcwd );
use YAML::XS qw( Dump );
use JSON::MaybeXS qw( decode_json );

use App::karr::Git;
use App::karr::BoardStore;
use App::karr::Task;
use App::karr::Cmd::List;
use App::karr::Cmd::Board;

# Ticket #279: `karr list --group-by` and `karr board --group-by`, the
# kanban-md feature karr did not have. The group keys and their order follow
# kanban-md's GroupBy (internal/board/group.go): assignee falls back to
# "(unassigned)", a task without tags to "(untagged)" -- and one with several
# tags appears in each of them -- class to the board's default, and priority
# and status to their own values; status, priority and class groups follow the
# board config's own order, assignee and tag are alphabetical.
#
# The rendering is karr's own, not kanban-md's GroupedTable (which prints
# per-group status counts): a heading per group with the same rows below, so
# the grouped view and the flat view cannot drift. Grouping is a rendering
# concern -- --json and --compact win over it, exactly as --tags changes only
# the table.

sub _init_repo {
  my $repo = tempdir( CLEANUP => 1 );
  system( 'git', 'init', '-q', $repo ) == 0 or die "git init failed";
  system( 'git', '-C', $repo, 'config', 'user.email', 'test@example.com' );
  system( 'git', '-C', $repo, 'config', 'user.name',  'Test User' );
  return $repo;
}

# A board whose config can be overridden per test, so "the board's order" is
# proven to come from the board rather than from a hardcoded table.
sub _board {
  my (%override) = @_;
  my $repo = _init_repo();
  my $git  = App::karr::Git->new( dir => $repo );
  $git->write_ref( 'refs/karr/config',
    Dump( { version => 1, board => { name => 'Group Board' }, %override } ) );
  return App::karr::BoardStore->new( git => $git );
}

sub mk {
  my ( $store, %a ) = @_;
  my $t = App::karr::Task->new(
    id       => $a{id},
    title    => $a{title},
    status   => $a{status}   // 'todo',
    priority => $a{priority} // 'medium',
    class    => $a{class}    // 'standard',
  );
  $t->assignee( $a{assignee} ) if $a{assignee};
  $t->tags( $a{tags} )         if $a{tags};
  $store->save_task($t);
  return $t;
}

sub list_out {
  my ( $store, %opt ) = @_;
  my $cmd = App::karr::Cmd::List->new( store => $store, %opt );
  my $buf = '';
  {
    local *STDOUT;
    open STDOUT, '>:encoding(UTF-8)', \$buf or die $!;
    $cmd->execute( [], [] );
  }
  return $buf;
}

sub list_error {
  my ( $store, %opt ) = @_;
  my $cmd = App::karr::Cmd::List->new( store => $store, %opt );
  my $buf = '';
  my $ok  = eval {
    local *STDOUT;
    open STDOUT, '>:encoding(UTF-8)', \$buf or die $!;
    $cmd->execute( [], [] );
    1;
  };
  return $ok ? undef : $@;
}

sub board_out {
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

sub board_error {
  my ( $store, %opt ) = @_;
  local $ENV{NO_COLOR} = 1;
  my $cmd = App::karr::Cmd::Board->new( store => $store, %opt );
  my $buf = '';
  my $ok  = eval {
    local *STDOUT;
    open STDOUT, '>', \$buf or die $!;
    $cmd->execute( [], [] );
    1;
  };
  return $ok ? undef : $@;
}

# The group headings in display order and the task ids under each, read off the
# rendered output -- so the tests pin the rendering, not a data structure.
sub list_groups {
  my ($out) = @_;
  my (@order, %groups, $current);
  for my $line ( split /\n/, $out ) {
    if ( $line =~ /^## (.+)$/ ) {
      $current = $1;
      push @order, $current;
      $groups{$current} //= [];
    } elsif ( $line =~ /^#(\d+)/ ) {
      push @{ $groups{$current} }, $1;
    }
  }
  return ( \@order, \%groups );
}

sub board_groups {
  my ($out) = @_;
  my (@order, %groups, $current);
  for my $line ( split /\n/, $out ) {
    if ( $line =~ /^## (.+)$/ ) {
      $current = $1;
      push @order, $current;
      $groups{$current} //= [];
    } elsif ( $line =~ /^- (\d+) \|/ ) {
      push @{ $groups{$current} }, $1;
    }
  }
  return ( \@order, \%groups );
}

#### list --group-by

subtest 'list --group-by status groups in board config order' => sub {
  my $store = _board();
  mk( $store, id => 1, title => 'in review',  status => 'review' );
  mk( $store, id => 2, title => 'in backlog',  status => 'backlog' );
  mk( $store, id => 3, title => 'in todo',     status => 'todo' );
  mk( $store, id => 4, title => 'in progress', status => 'in-progress' );

  my ( $order, $groups ) = list_groups( list_out( $store, group_by => 'status' ) );
  is_deeply $order, [qw( backlog todo in-progress review )],
    'backlog, todo, in-progress, review -- the default config order, not the alphabet';
  is_deeply $groups->{backlog}, [2], 'each group holds its own cards';
  is_deeply $groups->{review},  [1], '...and the rows are the same ones the flat view prints';
};

subtest 'list --group-by status honours a board that reorders its statuses' => sub {
  my $store = _board( statuses => [qw( review todo backlog done archived )] );
  mk( $store, id => 1, title => 'in review',  status => 'review' );
  mk( $store, id => 2, title => 'in backlog',  status => 'backlog' );
  mk( $store, id => 3, title => 'in todo',     status => 'todo' );

  my ( $order ) = list_groups( list_out( $store, group_by => 'status' ) );
  is_deeply $order, [qw( review todo backlog )],
    'the board config decides the order, so review groups first here';
};

subtest 'list --group-by assignee: (unassigned) group, alphabetical order' => sub {
  my $store = _board();
  mk( $store, id => 1, title => 'bob\'s',   assignee => 'bob' );
  mk( $store, id => 2, title => 'alice\'s', assignee => 'alice' );
  mk( $store, id => 3, title => 'nobody\'s' );

  my ( $order, $groups ) = list_groups( list_out( $store, group_by => 'assignee' ) );
  is_deeply $order, [ '(unassigned)', 'alice', 'bob' ],
    'the unassigned group first, then the names alphabetically';
  is_deeply $groups->{'(unassigned)'}, [3], 'the card without an assignee lands in (unassigned)';
  is_deeply $groups->{alice}, [2], 'alice\'s card under alice';
  is_deeply $groups->{bob},   [1], 'bob\'s card under bob';
};

subtest 'list --group-by tag: one group per tag, multi-tag cards in each' => sub {
  my $store = _board();
  mk( $store, id => 1, title => 'bug only',  tags => [qw( bug )] );
  mk( $store, id => 2, title => 'both',      tags => [qw( bug claims )] );
  mk( $store, id => 3, title => 'no tags' );

  my ( $order, $groups ) = list_groups( list_out( $store, group_by => 'tag' ) );
  is_deeply $order, [ '(untagged)', 'bug', 'claims' ],
    'the untagged group first, then the tags alphabetically';
  is_deeply $groups->{'(untagged)'}, [3], 'the card without tags lands in (untagged)';
  is_deeply $groups->{bug},    [ 1, 2 ], 'the multi-tag card appears in the bug group';
  is_deeply $groups->{claims}, [2],      '...and in the claims group';
};

subtest 'list --group-by priority follows the config order, low first' => sub {
  my $store = _board();
  mk( $store, id => 1, title => 'high',     priority => 'high' );
  mk( $store, id => 2, title => 'low',      priority => 'low' );
  mk( $store, id => 3, title => 'critical', priority => 'critical' );

  my ( $order, $groups ) = list_groups( list_out( $store, group_by => 'priority' ) );
  is_deeply $order, [qw( low high critical )],
    'low, high, critical -- the config list forward, where --sort priority reads it backwards';
  is_deeply $groups->{low},      [2], 'each priority holds its own cards';
  is_deeply $groups->{critical}, [3], '...critical last';
};

subtest 'list --group-by class follows the config order' => sub {
  my $store = _board();
  mk( $store, id => 1, title => 'expedite',   class => 'expedite' );
  mk( $store, id => 2, title => 'standard',   class => 'standard' );
  mk( $store, id => 3, title => 'intangible', class => 'intangible' );

  my ( $order ) = list_groups( list_out( $store, group_by => 'class' ) );
  is_deeply $order, [qw( expedite standard intangible )],
    'expedite, standard, intangible -- the default classes in board order';
};

subtest 'rows within a group keep the --sort order' => sub {
  my $store = _board();
  mk( $store, id => 1, title => 'banana', priority => 'high' );
  mk( $store, id => 2, title => 'Apple',  priority => 'high' );
  mk( $store, id => 3, title => 'cherry', priority => 'low' );

  my ( $order, $groups ) = list_groups(
    list_out( $store, group_by => 'priority', sort => 'title' ) );
  is_deeply $order, [qw( low high )], 'the groups keep the config order';
  is_deeply $groups->{high}, [ 2, 1 ],
    'within the group the rows keep the sort: Apple before banana';
  is_deeply $groups->{low}, [3], '...and the low group holds its one card';
};

subtest 'the grouped view keeps the footer and its hidden-done hint' => sub {
  my $store = _board();
  mk( $store, id => 1, title => 'open' );
  mk( $store, id => 2, title => 'done', status => 'done' );

  my $out = list_out( $store, group_by => 'status' );
  like $out, qr/^1 task\(s\) \(1 done hidden; --status done to include\)$/m,
    'the footer is the flat view\'s footer, hidden-done hint included';
};

subtest 'an unknown --group-by field is a usage error' => sub {
  my $store = _board();
  mk( $store, id => 1, title => 'one' );

  my $err = list_error( $store, group_by => 'bogus' );
  ok defined $err, '--group-by bogus dies';
  like $err, qr/^Usage: karr list --group-by /,
    'the message is a Usage: line (bin/karr maps that to exit 2, ADR 0002)';
  like $err, qr/\Qassignee|tag|class|priority|status\E/,
    'it lists the accepted fields';
  like $err, qr/\Qbogus\E/, 'it echoes the rejected value';
  unlike $err, qr/List\.pm line \d+/, 'no karr source location leaks into the message';
};

subtest '--json and --compact win over --group-by' => sub {
  my $store = _board();
  mk( $store, id => 1, title => 'one', assignee => 'bob' );
  mk( $store, id => 2, title => 'two' );

  my $json = list_out( $store, group_by => 'assignee', json => 1 );
  unlike $json, qr/^## /m, 'no group headings in the json payload';
  my $data = decode_json($json);
  is scalar @$data, 2, 'the payload is the flat array, grouping is a rendering concern';

  my $compact = list_out( $store, group_by => 'assignee', compact => 1 );
  unlike $compact, qr/^## /m, 'no group headings in compact output';
  like $compact, qr/^#1\s+todo one$/m, 'the compact lines are the flat view\'s';
};

#### board --group-by

subtest 'board --group-by assignee: one section per assignee, same card rows' => sub {
  my $store = _board();
  mk( $store, id => 1, title => 'bob\'s',   assignee => 'bob',   status => 'in-progress' );
  mk( $store, id => 2, title => 'alice\'s', assignee => 'alice', status => 'todo' );
  mk( $store, id => 3, title => 'nobody\'s', status => 'backlog' );

  my ( $order, $groups ) = board_groups( board_out( $store, group_by => 'assignee' ) );
  is_deeply $order, [ '(unassigned)', 'alice', 'bob' ],
    'the same key rules and order as list --group-by assignee';
  is_deeply $groups->{'(unassigned)'}, [3], 'the unassigned card under (unassigned)';
  is_deeply $groups->{bob}, [1], 'bob\'s card under bob';

  my $out = board_out( $store, group_by => 'assignee' );
  like $out, qr/^- 1 \| bob's$/m, 'the card rows are the board\'s own rows';
  like $out, qr/^3 tasks/m,       'the footer is still there';
};

subtest 'board --group-by status groups in config order, done still hidden' => sub {
  my $store = _board();
  mk( $store, id => 1, title => 'in backlog', status => 'backlog' );
  mk( $store, id => 2, title => 'in todo',    status => 'todo' );
  mk( $store, id => 3, title => 'done',       status => 'done' );

  my ( $order, $groups ) = board_groups( board_out( $store, group_by => 'status' ) );
  is_deeply $order, [qw( backlog todo )], 'backlog, todo -- done hidden by default';
  is_deeply $groups->{backlog}, [1], 'each group holds its own cards';
  is_deeply $groups->{todo},    [2], '...and the rows are the board\'s own';

  my $out = board_out( $store, group_by => 'status' );
  like $out, qr/^3 tasks \(1 done hidden\)/m, 'the footer and its hint are unchanged';
};

subtest 'board --group-by status --done reveals the finished group' => sub {
  my $store = _board();
  mk( $store, id => 1, title => 'in backlog', status => 'backlog' );
  mk( $store, id => 2, title => 'done',       status => 'done' );

  my ( $order, $groups ) = board_groups( board_out( $store, group_by => 'status', done => 1 ) );
  is_deeply $order, [qw( backlog done )], '--done adds the finished group';
  is_deeply $groups->{done}, [2], '...with its cards';

  my $out = board_out( $store, group_by => 'status', done => 1 );
  unlike $out, qr/hidden/, 'and the hidden-count hint is gone, as in the flat view';
};

subtest 'board --group-by tag: multi-tag cards in each group, --tags still works' => sub {
  my $store = _board();
  mk( $store, id => 1, title => 'both', tags => [qw( bug claims )] );
  mk( $store, id => 2, title => 'no tags' );

  my ( $order, $groups ) = board_groups( board_out( $store, group_by => 'tag' ) );
  is_deeply $order, [ '(untagged)', 'bug', 'claims' ], 'the same key rules as list';
  is_deeply $groups->{bug}, [1], 'the multi-tag card appears in the bug group';
  is_deeply $groups->{claims}, [1], '...and in the claims group';

  my $out = board_out( $store, group_by => 'tag', tags => 1 );
  like $out, qr/^\s+#bug #claims$/m, '--tags still adds its line under the card';
};

subtest 'an unknown --group-by field is a usage error for board too' => sub {
  my $store = _board();
  mk( $store, id => 1, title => 'one' );

  my $err = board_error( $store, group_by => 'bogus' );
  ok defined $err, '--group-by bogus dies';
  like $err, qr/^Usage: karr board --group-by /,
    'the message is a Usage: line (bin/karr maps that to exit 2, ADR 0002)';
  like $err, qr/\Qassignee|tag|class|priority|status\E/, 'it lists the accepted fields';
  unlike $err, qr/Board\.pm line \d+/, 'no karr source location leaks into the message';
};

subtest 'board --json and --compact win over --group-by' => sub {
  my $store = _board();
  mk( $store, id => 1, title => 'one', assignee => 'bob' );
  mk( $store, id => 2, title => 'two' );

  my $json = board_out( $store, group_by => 'assignee', json => 1 );
  unlike $json, qr/^## /m, 'no group headings in the json payload';
  my $data = decode_json($json);
  ok $data->{columns}, 'the payload is the flat board shape, grouping is a rendering concern';

  my $compact = board_out( $store, group_by => 'assignee', compact => 1 );
  unlike $compact, qr/^## /m, 'no group headings in compact output';
  like $compact, qr/^backlog\(0\): -$/m, 'the compact lines are the flat view\'s';
};

#### the CLI, where the exit codes live

subtest 'the CLI exits 2 on a bad --group-by value (ADR 0002)' => sub {
  my $ROOT = abs_path('.');
  my $repo = _init_repo();

  # In-process (t/lib/TestKarr.pm). The refusal below also goes to a real
  # bin/karr once, for the process's own exit status (k402).
  my $run = sub { return TestKarr::run_karr( $repo, @_ ) };

  is $run->( 'init', '--name', 'Group Board' )->{exit}, 0, 'setup: karr init exits 0';
  is $run->( 'create', '--title', 'one' )->{exit}, 0, 'setup: first task created';

  for my $cmd ( 'list', 'board' ) {
    my $bad = TestKarr::run_karr_subproc( $repo, $cmd, '--group-by', 'bogus' );
    is $bad->{exit}, 2, "karr $cmd --group-by bogus exits 2, not 1"
      or diag "stderr: $bad->{stderr}";
    like $bad->{stderr}, qr/^Usage: karr $cmd --group-by /m, 'stderr is the usage line';
    unlike $bad->{stderr}, qr/ at \S+ line \d+/, 'stderr carries no file:line suffix';
  }

  my $good = $run->( 'list', '--group-by', 'status' );
  is $good->{exit}, 0, 'a valid --group-by still exits 0';
  like $good->{stdout}, qr/^## backlog$/m, '...and groups the output';
};
}

##############################################################################
# t/42-list-archived.t
{
package P_42_list_archived;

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
use App::karr::Cmd::List;

# Ticket #7: `karr list --status archived` returns nothing (--json => []) even
# though archived tasks exist and `karr show ID` displays them fine. Root
# cause under investigation is App::karr::Cmd::List::_filter (lib/App/karr/Cmd/List.pm):
# it unconditionally strips terminal statuses (done + archived, per
# App::karr::Config->is_terminal_status) *before* applying an explicit
# --status filter, so any explicit --status request for a terminal status
# filters against an already-emptied list. This file pins:
#   (a) default `list` (no --status) hides both done and archived - GREEN today
#   (b) `--status archived` surfaces archived tasks - RED today (bug)
#   (c) `--status done,archived` surfaces both terminal groups - RED today
#   (d) --json is consistent with plain output for both of the above
#   (e) --status archived combined with --tag/--sort still works
#
# Uses an isolated temp git repo/refs, never the real board (see
# the board-render block of t/98-terminal-status-config.t for the same in-process Cmd-driving pattern).

sub _init_repo {
  my $repo = tempdir( CLEANUP => 1 );
  system( 'git', 'init', '-q', $repo );
  system( 'git', '-C', $repo, 'config', 'user.email', 'test@example.com' );
  system( 'git', '-C', $repo, 'config', 'user.name', 'Test User' );
  return $repo;
}

my $repo  = _init_repo();
my $git   = App::karr::Git->new( dir => $repo );
$git->write_ref( 'refs/karr/config', Dump( { version => 1, board => { name => 'Archive Board' } } ) );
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
  $t->tags( $a{tags} ) if $a{tags};
  $store->save_task($t);
}

mk( id => 1, title => 'Open todo',        status => 'todo' );
mk( id => 2, title => 'In flight',        status => 'in-progress' );
mk( id => 3, title => 'Shipped feature',  status => 'done' );
mk( id => 4, title => 'Retired ticket',   status => 'archived', tags => ['legacy'] );
mk( id => 5, title => 'Old cleanup task', status => 'archived', tags => ['legacy', 'chore'] );

sub run_list {
  my (%opt) = @_;
  my $cmd = App::karr::Cmd::List->new( store => $store, %opt );
  my $buf = '';
  {
    local *STDOUT;
    open STDOUT, '>', \$buf or die $!;
    $cmd->execute( [], [] );
  }
  return $buf;
}

sub titles_of {
  my ($data) = @_;
  return { map { $_->{title} => 1 } @$data };
}

subtest 'default list hides archived and done (current, intended behaviour)' => sub {
  my $out = run_list();
  like $out, qr/Open todo/,          'todo task listed';
  like $out, qr/In flight/,          'in-progress task listed';
  unlike $out, qr/Shipped feature/,  'done task hidden by default (pinned intended behaviour)';
  unlike $out, qr/Retired ticket/,   'archived task hidden by default';
  unlike $out, qr/Old cleanup task/, 'second archived task hidden by default';
  like $out, qr/^2 task\(s\) \(1 done hidden; --status done to include\)$/m,
    'footer counts the 2 non-terminal tasks and names the done card the default filter hid (ticket #275)';
};

subtest '--status archived surfaces archived tasks (BUG: currently empty)' => sub {
  my $out = run_list( status => 'archived' );
  like $out, qr/Retired ticket/,     'explicit --status archived includes first archived task'
    or diag "got:\n$out";
  like $out, qr/Old cleanup task/,   'explicit --status archived includes second archived task'
    or diag "got:\n$out";
  unlike $out, qr/Open todo/,        '--status archived excludes non-archived tasks';
  unlike $out, qr/Shipped feature/,  '--status archived excludes done tasks';
  like $out, qr/^2 task\(s\)$/m,     'footer counts the 2 archived tasks'
    or diag "got:\n$out";
};

subtest '--status done,archived surfaces both terminal groups (BUG: currently empty)' => sub {
  my $out = run_list( status => 'done,archived' );
  like $out, qr/Shipped feature/,    'done task included'
    or diag "got:\n$out";
  like $out, qr/Retired ticket/,     'first archived task included'
    or diag "got:\n$out";
  like $out, qr/Old cleanup task/,   'second archived task included'
    or diag "got:\n$out";
  unlike $out, qr/Open todo/,        'non-terminal tasks excluded';
  like $out, qr/^3 task\(s\)$/m,     'footer counts all 3 terminal tasks'
    or diag "got:\n$out";
};

subtest '--json is consistent: default excludes archived, explicit --status includes it' => sub {
  my $out_default = run_list( json => 1 );
  my $data_default = decode_json($out_default);
  my $titles_default = titles_of($data_default);
  ok( !$titles_default->{'Retired ticket'}, 'default --json omits archived task' )
    or diag "got:\n$out_default";
  ok( $titles_default->{'Open todo'}, 'default --json still includes open task' );

  my $out_archived = run_list( json => 1, status => 'archived' );
  my $data_archived = decode_json($out_archived);
  is( scalar @$data_archived, 2, '--status archived --json returns both archived tasks' )
    or diag "got:\n$out_archived";
  my $titles_archived = titles_of($data_archived);
  ok( $titles_archived->{'Retired ticket'},   '--json payload contains first archived task' )
    or diag "got:\n$out_archived";
  ok( $titles_archived->{'Old cleanup task'}, '--json payload contains second archived task' )
    or diag "got:\n$out_archived";
  is_deeply(
    [ sort grep { $_ } map { $_->{status} } @$data_archived ],
    [ 'archived', 'archived' ],
    'every task in the --status archived --json payload actually has status archived'
  ) or diag "got:\n$out_archived";
};

subtest '--status archived combined with --tag still filters correctly' => sub {
  my $out = run_list( status => 'archived', tag => 'chore' );
  unlike $out, qr/Retired ticket/,   '--tag chore excludes the archived task without that tag'
    or diag "got:\n$out";
  like $out, qr/Old cleanup task/,   '--tag chore keeps the archived task that has it'
    or diag "got:\n$out";
  like $out, qr/^1 task\(s\)$/m,     'footer counts just the one matching archived task'
    or diag "got:\n$out";
};

subtest '--status archived combined with --sort/--reverse still orders correctly' => sub {
  my $out = run_list( status => 'archived', sort => 'id', reverse => 1 );
  my ($first_id) = $out =~ /^#(\d+)/m;
  is( $first_id, 5, '--reverse on --status archived puts the higher id first' )
    or diag "got:\n$out";
};
}

##############################################################################
# t/394-zero-filters.t
{
package P_394_zero_filters;

use strict;
use warnings;
use Test::More;
use lib 't/lib';
use TestGit qw( require_git_c );
require_git_c();
use TestKarr qw( run_karr );
use File::Temp qw( tempdir );
use App::karr::Encoding qw( from_octets json_decode );
use App::karr::Git;
use App::karr::BoardStore;

sub cmd {
  my ( $repo, @args ) = @_;
  return run_karr( $repo, '--dir', $repo, @args );
}

sub _build_board {
  my $repo = tempdir( CLEANUP => 1 );
  system( 'git', 'init', '-q', $repo ) == 0 or BAIL_OUT('git init');
  system( 'git', '-C', $repo, 'config', 'user.email', 'test@example.com' ) == 0 or BAIL_OUT('git email');
  system( 'git', '-C', $repo, 'config', 'user.name', 'Test User' ) == 0 or BAIL_OUT('git name');
  my $init = cmd( $repo, 'init', '--name', 'Zero filters' );
  is( $init->{exit}, 0, 'board initialized' ) or diag $init->{stderr};
  for my $args (
    [ 'First', '--status', 'todo' ],
    [ 'Second', '--status', 'todo', '--tags', '0,other', '--assignee', '0' ],
  ) {
    my $rv = cmd( $repo, 'create', @$args );
    is( $rv->{exit}, 0, 'fixture created' ) or diag $rv->{stderr};
  }
  return $repo;
}

# k402: the board is built once per distinct argument list and copied for
# every later caller; no test sees the template itself. MSWin32 has no cp and
# builds every board afresh.
my %TEMPLATE_BOARD;

sub board {
    return _build_board(@_) if $^O eq 'MSWin32';
    my $from = $TEMPLATE_BOARD{ join( "\0", @_ ) } //= _build_board(@_);
    require File::Temp;
    my $copy = File::Temp::tempdir( CLEANUP => 1 );
    system( 'cp', '-Rp', "$from/.", $copy ) == 0 or die "copy the board template: $from";
    return $copy;
}

sub json_cmd {
  my ( $repo, @args ) = @_;
  my $rv = cmd( $repo, @args, '--json' );
  is( $rv->{exit}, 0, "@args succeeds" ) or diag $rv->{stderr};
  my $data = eval { json_decode( from_octets( $rv->{stdout} ) ) };
  ok( defined $data, "@args emits JSON" ) or diag $rv->{stdout};
  return $data;
}

sub picked_log_ids {
  my ($repo) = @_;
  my $log = json_cmd( $repo, 'log', '--action', 'pick' );
  return [ map { 0 + $_->{task_id} } @{ ref $log eq 'ARRAY' ? $log : [] } ];
}

subtest 'list filters retain literal zero in JSON and text' => sub {
  my $repo = board();
  local $ENV{KARR_CLAIM};
  delete $ENV{KARR_CLAIM};
  my $all = json_cmd( $repo, 'list' );
  is_deeply( [ map { 0 + $_->{id} } @$all ], [1, 2], 'unfiltered order unchanged' );
  my $unlimited = json_cmd( $repo, 'list', '--limit', '0' );
  is_deeply( [ map { 0 + $_->{id} } @$unlimited ], [1, 2], 'numeric limit zero remains unlimited' );
  for my $args (
    [ '--tag', '0' ],
    [ '--assignee', '0' ],
    [ '--search', '0' ],
    [ '--tag', '0', '--assignee', '0', '--search', '0' ],
  ) {
    my $rows = json_cmd( $repo, 'list', @$args );
    is_deeply( [ map { 0 + $_->{id} } @{ ref $rows eq 'ARRAY' ? $rows : [] } ], [2], join( ' ', @$args ) . ' selects only Second' );
    my $text = cmd( $repo, 'list', @$args );
    is( $text->{exit}, 0, 'text ' . join( ' ', @$args ) . ' succeeds' ) or diag $text->{stderr};
    like( $text->{stdout}, qr/Second/, 'matching title shown' );
    unlike( $text->{stdout}, qr/First/, 'other title excluded' );
  }
  my $none = json_cmd( $repo, 'list', '--tag', '0', '--assignee', 'nobody' );
  is_deeply( $none, [], 'combined no-match filter returns empty list' );
};

for my $format ( 'json', 'text', 'comma' ) {
  subtest "pick zero tag ($format) claims only matching card" => sub {
    my $repo = board();
    my @filter = ( '--tags', $format eq 'comma' ? '0,absent' : '0' );
    if ( $format eq 'text' ) {
      my $rv = cmd( $repo, 'pick', @filter, '--claim', 'tester' );
      is( $rv->{exit}, 0, 'text pick succeeds' ) or diag $rv->{stderr};
      like( $rv->{stdout}, qr/Second/, 'text identifies matching card' );
      unlike( $rv->{stdout}, qr/First/, 'text excludes first card' );
    } else {
      my $picked = json_cmd( $repo, 'pick', @filter, '--claim', 'tester' );
      is( $picked->{id}, 2, 'JSON identifies matching card' );
    }
    my $first = json_cmd( $repo, 'show', 1 );
    my $second = json_cmd( $repo, 'show', 2 );
    ok( !defined $first->{claimed_by} || $first->{claimed_by} eq '', 'first stored card remains unclaimed' );
    is( $second->{claimed_by}, 'tester', 'second stored card has claim' );
    is_deeply( picked_log_ids($repo), [2], 'activity records only matching pick' );
  };
}

subtest 'no matching zero tag never claims or logs a pick' => sub {
  my $repo = board();
  my $edit = cmd( $repo, 'edit', 2, '--remove-tag', '0' );
  is( $edit->{exit}, 0, 'remove matching tag' ) or diag $edit->{stderr};
  my $picked = json_cmd( $repo, 'pick', '--tags', '0', '--claim', 'tester' );
  is_deeply( $picked, { picked => undef }, 'empty pick JSON' );
  for my $id (1, 2) {
    my $task = json_cmd( $repo, 'show', $id );
    ok( !defined $task->{claimed_by} || $task->{claimed_by} eq '', "task $id remains unclaimed" );
  }
  is_deeply( picked_log_ids($repo), [], 'no pick recorded in activity' );
};

subtest 'custom status and priority zero are real filters' => sub {
  my $repo = board();
  my $store = App::karr::BoardStore->new( git => App::karr::Git->new( dir => $repo ) );
  my $config = $store->effective_config;
  $config->{statuses} = [ 'backlog', 'todo', '0', 'done', 'archived' ];
  $config->{priorities} = [ '0', 'medium', 'high' ];
  $store->save_config($config);
  my $create = cmd( $repo, 'create', 'Zero custom', '--status', '0', '--priority', '0' );
  is( $create->{exit}, 0, 'custom card created' ) or diag $create->{stderr};
  my $done = cmd( $repo, 'create', 'Finished card', '--status', 'done' );
  is( $done->{exit}, 0, 'done card created' ) or diag $done->{stderr};
  my $default = cmd( $repo, 'list' );
  is( $default->{exit}, 0, 'default list succeeds' ) or diag $default->{stderr};
  like( $default->{stdout}, qr/1 done hidden/, 'default footer reports the hidden done card' );
  my $zero = cmd( $repo, 'list', '--status', '0' );
  is( $zero->{exit}, 0, 'status zero list succeeds' ) or diag $zero->{stderr};
  like( $zero->{stdout}, qr/^1 task\(s\)\s*$/m, 'status zero footer has the filtered count only' );
  unlike( $zero->{stdout}, qr/done hidden/, 'explicit status does not report default hidden-card hint' );
  for my $args ( [ '--status', '0' ], [ '--priority', '0' ], [ '--status', '0', '--priority', '0' ] ) {
    my $rows = json_cmd( $repo, 'list', @$args );
    is_deeply( [ map { 0 + $_->{id} } @{ ref $rows eq 'ARRAY' ? $rows : [] } ], [3], join( ' ', @$args ) . ' selects custom card' );
    my $text = cmd( $repo, 'list', @$args );
    is( $text->{exit}, 0, 'text ' . join( ' ', @$args ) . ' succeeds' );
    like( $text->{stdout}, qr/Zero custom/, 'custom card shown' );
    unlike( $text->{stdout}, qr/First|Second/, 'other cards excluded' );
  }
  my $picked = json_cmd( $repo, 'pick', '--status', '0', '--claim', 'tester' );
  is( $picked->{id}, 3, 'pick selects custom status zero' );
  my $moved = json_cmd( $repo, 'pick', '--status', 'todo', '--tags', '0', '--move', '0', '--claim', 'tester' );
  is( $moved->{id}, 2, 'pick --move 0 selects the tagged todo card' );
  my $stored = json_cmd( $repo, 'show', 2 );
  is( $stored->{status}, '0', 'pick --move 0 persists custom status zero' );
};
}

done_testing;
