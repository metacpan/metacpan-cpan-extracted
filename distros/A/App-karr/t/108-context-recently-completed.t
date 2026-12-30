#!/usr/bin/env perl
# karr context: what the recently-completed section holds (k99) and which cards
# the summary counts (k229). The second was a file of its own (k402).
use strict;
use warnings;
use Test::More;
use lib 't/lib';

#### from t/108-context-recently-completed.t ####
{
  package T108;
  use Test::More;

# Ticket #99: `karr context` built its recently-completed section by grepping
# the terminal statuses out of @active_tasks -- and @active_tasks is defined
# three lines above as the tasks whose status is NOT terminal. The intersection
# is empty by construction, so the section had never produced a single entry on
# any board, with or without the terminal-status work of ticket #67.
#
# kanban-md's buildRecentlyCompletedSection (internal/board/context.go) scans
# the whole task list and bounds it by the completion stamp, which is what karr
# does now. The bound stays day-granular: `completed` is a string here, and an
# interop card can carry it as a bare YYYY-MM-DD, as an RFC3339 stamp in UTC,
# or as one with a local offset.

use Time::Piece;
use JSON::MaybeXS qw( decode_json );

use App::karr::Config;
use App::karr::Task;
use App::karr::Cmd::Context;
use MockStore;

sub mk {
  my (%a) = @_;
  my $t = App::karr::Task->new(
    id       => $a{id},
    title    => $a{title},
    status   => $a{status},
    priority => $a{priority} // 'medium',
    class    => 'standard',
  );
  $t->completed( $a{completed} ) if defined $a{completed};
  return $t;
}

sub render {
  my (%opt) = @_;
  my $tasks = delete $opt{tasks};
  my $ec    = delete $opt{ec};
  my $store = MockStore->new(
    tasks => $tasks,
    ( $ec ? ( ec => $ec ) : () ),
  );
  my $cmd = App::karr::Cmd::Context->new( store => $store, %opt );
  my $buf = '';
  {
    local *STDOUT;
    # Same layer bin/karr installs via enable_std_utf8: reopening STDOUT drops
    # it, and App::karr::Encoding's POD makes putting it back the in-process
    # capturer's job. Without it the em dash in a noted item (ticket #108)
    # prints wide and warns.
    open STDOUT, '>:encoding(UTF-8)', \$buf or die $!;
    $cmd->execute( [], [] );
  }
  return $buf;
}

my $today     = gmtime->datetime . 'Z';
my $yesterday = ( gmtime() - 86400 )->datetime . 'Z';
my $long_ago  = ( gmtime() - 60 * 86400 )->datetime . 'Z';

subtest 'a card finished this week is reported' => sub {
  my $out = render(
    tasks => [
      mk( id => 1, title => 'Finished work', status => 'done', completed => $today ),
      mk( id => 2, title => 'Still going',   status => 'in-progress' ),
    ],
  );

  like( $out, qr/^### Recently Completed$/m, 'the section is rendered at all' )
    or diag("got:\n$out");
  like( $out, qr/\*\*#1\*\* Finished work/, 'with the finished card in it' )
    or diag("got:\n$out");
};

subtest 'the completion stamp is what bounds it' => sub {
  my $out = render(
    tasks => [
      mk( id => 1, title => 'Just now',   status => 'done', completed => $yesterday ),
      mk( id => 2, title => 'Last month', status => 'done', completed => $long_ago ),
      mk( id => 3, title => 'Never stamped', status => 'done' ),
    ],
  );

  like( $out, qr/\*\*#1\*\* Just now/, 'inside the window' ) or diag("got:\n$out");
  unlike( $out, qr/Last month/, 'outside the window' )       or diag("got:\n$out");
  unlike( $out, qr/Never stamped/,
    'and a card with no completion stamp is not "recently" anything' )
    or diag("got:\n$out");
};

subtest '--days widens the window' => sub {
  my $out = render(
    days  => 90,
    tasks => [ mk( id => 2, title => 'Last month', status => 'done', completed => $long_ago ) ],
  );
  like( $out, qr/\*\*#2\*\* Last month/, '--days 90 reaches back far enough' )
    or diag("got:\n$out");
};

subtest 'a bare YYYY-MM-DD stamp counts too' => sub {
  # What kanban-md's compat path accepts, and what karr wrote for `started`
  # before ticket #68.
  my $out = render(
    tasks => [
      mk( id => 1, title => 'Date only', status => 'done',
        completed => gmtime->strftime('%Y-%m-%d') ),
    ],
  );
  like( $out, qr/\*\*#1\*\* Date only/, 'a date-only stamp is inside the window' )
    or diag("got:\n$out");
};

subtest 'archived work is filed away, not recently completed' => sub {
  my $out = render(
    tasks => [
      mk( id => 1, title => 'Put away', status => 'archived', completed => $today ),
    ],
  );
  unlike( $out, qr/Recently Completed/, 'no section for an archived card alone' )
    or diag("got:\n$out");
};

subtest 'the board\'s own final column is what counts as completed' => sub {
  my $out = render(
    ec => {
      %{ App::karr::Config->default_config },
      board    => { name => 'Custom' },
      statuses => [qw( backlog doing shipped archived )],
    },
    tasks => [
      mk( id => 1, title => 'Delivered', status => 'shipped', completed => $today ),
    ],
  );
  like( $out, qr/\*\*#1\*\* Delivered/,
    'a shipped card is completed work on a board that ends in shipped' )
    or diag("got:\n$out");
};

subtest 'the JSON payload carries the section as well' => sub {
  my $out = render(
    json  => 1,
    tasks => [
      mk( id => 1, title => 'Finished work', status => 'done', completed => $today ),
    ],
  );
  my $data = decode_json($out);
  my ($section) = grep { $_->{name} eq 'recently-completed' } @{ $data->{sections} };
  ok( $section, 'recently-completed is in --json output' ) or diag("got:\n$out");
  is( $section->{items}[0]{id}, 1, 'with the finished card' );
  like( $section->{items}[0]{note}, qr/\Acompleted /, 'annotated with its stamp' );
};

subtest '--sections recently-completed selects it' => sub {
  my $out = render(
    sections => 'recently-completed',
    tasks    => [
      mk( id => 1, title => 'Finished work', status => 'done', completed => $today ),
      mk( id => 2, title => 'Still going',   status => 'in-progress' ),
    ],
  );
  like( $out, qr/Recently Completed/, 'the requested section is there' )
    or diag("got:\n$out");
  unlike( $out, qr/In Progress/, 'and nothing else is' ) or diag("got:\n$out");
};
}

#### from t/229-context-only-archived-excluded.t ####
{
  package T229;
  use Test::More;

# t/229-context-only-archived-excluded.t
#
# Ticket #229: `karr context` dropped every terminal card from the list it
# summarises, under a comment that said "Exclude archived from all operations".
# The comment described kanban-md's rule (cmd/context.go filters with
# cfg.IsArchivedStatus, and that is `s == "archived"`); the code carried out a
# wider one, so on the default board `done` disappeared too. The narrowing was
# not a decision: the initial release filtered `$_->status ne 'archived'`, and
# the "use is_terminal_status() throughout" sweep in 85f6e9f widened it while
# claiming only to centralize config knowledge.
#
# One reported value moves with that list -- the header total -- and it is
# pinned here. The values that must NOT move re-test the terminal status
# themselves: active, overdue, the In Progress section, and -- since ticket
# #295 -- the blocked count and section too. A card that reached a terminal
# status is no longer an active blocker (a done card is finished), even though
# it still counts in the total; block_reason stays on the card as provenance.
# All are pinned: this file is only correct if it fails both on the old
# archived-only filter (which dropped `done` from the total) and on a change
# that lets a terminal card back into the blocked count or section.

use Time::Piece;
use JSON::MaybeXS qw( decode_json );

use App::karr::Config;
use App::karr::Task;
use App::karr::Cmd::Context;
use MockStore;

sub mk {
  my (%a) = @_;
  my $t = App::karr::Task->new(
    id       => $a{id},
    title    => $a{title},
    status   => $a{status},
    priority => $a{priority} // 'medium',
    class    => 'standard',
  );
  $t->due( $a{due} )             if defined $a{due};
  $t->completed( $a{completed} ) if defined $a{completed};
  $t->block( $a{blocked} )       if defined $a{blocked};
  return $t;
}

sub run_context {
  my (%opt) = @_;
  my $tasks = delete $opt{tasks};
  my $ec    = delete $opt{ec};
  my $store = MockStore->new(
    tasks => $tasks,
    ( $ec ? ( ec => $ec ) : () ),
  );
  my $cmd = App::karr::Cmd::Context->new( store => $store, %opt );
  my $buf = '';
  {
    local *STDOUT;
    # Same layer bin/karr installs via enable_std_utf8: reopening STDOUT drops
    # it, and App::karr::Encoding's POD makes putting it back the in-process
    # capturer's job. Without it the em dash in a noted item prints wide and
    # warns.
    open STDOUT, '>:encoding(UTF-8)', \$buf or die $!;
    $cmd->execute( [], [] );
  }
  return $buf;
}

# One board, read twice: the Markdown header and the --json summary are
# rendered from the same four numbers, so any disagreement between them is a
# bug in itself.
#
#   #1 backlog                     counted, not active
#   #2 in-progress, overdue        counted, active, overdue, In Progress
#   #3 done, overdue, completed    counted, but none of the three above
#   #4 done and blocked            counted, but NOT an active blocker (#295)
#   #5 archived and blocked        excluded from everything
sub board {
  return [
    mk( id => 1, title => 'Waiting to start', status => 'backlog' ),
    mk( id => 2, title => 'Under way', status => 'in-progress',
      priority => 'high', due => '2000-01-01' ),
    mk( id => 3, title => 'Finished work', status => 'done',
      due => '2000-01-01', completed => gmtime->strftime('%Y-%m-%d') ),
    mk( id => 4, title => 'Finished but stuck', status => 'done',
      blocked => 'waiting on the release' ),
    mk( id => 5, title => 'Put away', status => 'archived',
      blocked => 'nobody cares any more' ),
  ];
}

subtest 'finished cards count in the header total' => sub {
  my $out = run_context( tasks => board() );

  like( $out, qr/^\*\*4 tasks\*\*/m,
    'four of the five cards are summarised -- the two done ones included' )
    or diag("got:\n$out");
  unlike( $out, qr/Put away/,
    'and the archived one is in none of it' ) or diag("got:\n$out");
};

subtest 'a blocked card that reached done is not an active blocker (#295)' => sub {
  my $out = run_context( tasks => board() );

  like( $out, qr/\| 0 blocked \|/,
    'the blocked count no longer sees the terminal card' ) or diag("got:\n$out");
  unlike( $out, qr/^### Blocked$/m,
    'and with nothing to show the Blocked section is not rendered' )
    or diag("got:\n$out");
  unlike( $out, qr/Finished but stuck/,
    'the done-and-blocked card is not listed as blocked' ) or diag("got:\n$out");
  unlike( $out, qr/waiting on the release/,
    'nor is its reason surfaced -- it stays on the card for --status done' )
    or diag("got:\n$out");
  unlike( $out, qr/nobody cares any more/,
    'and the archived card is gone as before' ) or diag("got:\n$out");
};

subtest 'the counts that test the terminal status themselves do not move' => sub {
  my $out = run_context( tasks => board() );

  like( $out, qr/\| 1 active \|/,
    'active is the one non-terminal card past the first status, not three' )
    or diag("got:\n$out");
  like( $out, qr/1 overdue/,
    'a past due date on a done card is not overdue' ) or diag("got:\n$out");
  like( $out, qr/^### Overdue$/m, 'the Overdue section is rendered' )
    or diag("got:\n$out");
  # The em dash between title and note is a UTF-8 sequence in this captured
  # buffer, so the pattern steps over it rather than spelling it.
  like( $out, qr/\*\*#2\*\* Under way \(high\).+due 2000-01-01/,
    'and lists the card still being worked on' ) or diag("got:\n$out");
};

subtest 'the In Progress section stays the span it always was' => sub {
  my $out = run_context( tasks => board(), sections => 'in-progress' );

  like( $out, qr/\*\*#2\*\* Under way/, 'the working card is in it' )
    or diag("got:\n$out");
  unlike( $out, qr/Finished work/, 'a done card is not "in progress"' )
    or diag("got:\n$out");
  unlike( $out, qr/Finished but stuck/, 'nor a done blocked one' )
    or diag("got:\n$out");
  unlike( $out, qr/Waiting to start/, 'nor one in the first status' )
    or diag("got:\n$out");
};

subtest 'recently-completed is unchanged by the wider list' => sub {
  # It has scanned every task rather than this list since ticket #99, so it
  # reported #3 before the fix and reports exactly #3 after it -- not #3 twice,
  # and still not the archived card.
  my $out = run_context( tasks => board(), sections => 'recently-completed' );

  my @lines = grep { /^- / } split /\n/, $out;
  is( scalar @lines, 1, 'one entry, not one per pass over the list' )
    or diag("got:\n$out");
  like( $out, qr/\*\*#3\*\* Finished work/, 'the card finished today' )
    or diag("got:\n$out");
};

subtest '--json reports the same four numbers' => sub {
  my $out  = run_context( tasks => board(), json => 1 );
  my $data = decode_json($out);

  is( $data->{summary}{total_tasks}, 4, 'total_tasks matches the header' );
  is( $data->{summary}{blocked},     0, 'blocked matches the header (#295)' );
  is( $data->{summary}{active},      1, 'active matches the header' );
  is( $data->{summary}{overdue},     1, 'overdue matches the header' );

  my ($blocked) = grep { $_->{name} eq 'blocked' } @{ $data->{sections} };
  ok( !$blocked, 'no blocked section: the only blocked card is terminal (#295)' )
    or diag("got:\n$out");

  my ($overdue) = grep { $_->{name} eq 'overdue' } @{ $data->{sections} };
  is_deeply( [ map { $_->{id} } @{ $overdue->{items} } ], [ 2 ],
    'and the overdue section still skips the done card with a past due date' )
    or diag("got:\n$out");
};

subtest 'the boundary is archived, not whatever this board calls finished' => sub {
  # An imported kanban-md board can name its final column anything (ticket
  # #67). `shipped` is terminal there, so the old filter dropped it; the rule
  # kanban-md applies here is IsArchivedStatus, which is literally
  # `s == "archived"`, so a shipped card is summarised like any other.
  my $out = run_context(
    ec => {
      %{ App::karr::Config->default_config },
      board    => { name => 'Custom' },
      statuses => [qw( backlog doing shipped archived )],
    },
    tasks => [
      mk( id => 1, title => 'Delivered', status => 'shipped' ),
      mk( id => 2, title => 'Delivered but stuck', status => 'shipped',
        blocked => 'customer has not signed off' ),
      mk( id => 3, title => 'Put away', status => 'archived' ),
    ],
  );

  like( $out, qr/^\*\*2 tasks\*\*/m,
    'both shipped cards count, the archived one does not' )
    or diag("got:\n$out");
  unlike( $out, qr/Delivered but stuck/,
    'but a blocked card in a terminal status is not reported blocked (#295)' )
    or diag("got:\n$out");
};
}

done_testing;
