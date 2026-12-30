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
# t/90-activity-log-coverage.t
{
package P_90_activity_log_coverage;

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
use App::karr::ActivityLog;
use App::karr::Cmd::Create;
use App::karr::Cmd::Move;
use App::karr::Cmd::Edit;
use App::karr::Cmd::Handoff;
use App::karr::Cmd::Archive;
use App::karr::Cmd::Delete;
use App::karr::Cmd::Pick;
use App::karr::Cmd::Log;

# Regression for karr board ticket #64:
#   `grep -rn append_log lib/` found exactly one call site, Cmd/Pick.pm, so the
#   activity log was written by `pick` and by nothing else:
#
#     karr create a; karr move 1 todo; karr edit 1 -a note; karr archive 1
#     karr log   -> "No log entries."
#
#   `karr log`, `karr show --me/--agent` and anything else reading
#   refs/karr/log/* therefore ran on an almost empty log and looked correct
#   while doing it.
#
#   The mechanism is now in the shared write path -- Role::BoardAccess's
#   save_task/delete_task, which every mutating command already funnels
#   through -- so a command is logged because it wrote, not because it
#   remembered to call append_log. This test drives the real command classes
#   so a new mutating command that skips the funnel shows up here.

sub _init_repo {
    my $repo = tempdir( CLEANUP => 1 );
    system( 'git', 'init', '-q', $repo );
    system( 'git', '-C', $repo, 'config', 'user.email', 'dev@example.com' );
    system( 'git', '-C', $repo, 'config', 'user.name', 'Test User' );
    return $repo;
}

sub _run_execute {
    my ( $cmd, @args ) = @_;
    my $out;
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

my $repo = _init_repo();
my $git  = App::karr::Git->new( dir => $repo );
$git->write_ref( 'refs/karr/config', Dump( { version => 1, board => { name => 'T' } } ) );
$git->write_ref( 'refs/karr/meta/next-id', "1\n" );
my $store = App::karr::BoardStore->new( git => $git );

sub _entries {
    return App::karr::ActivityLog->new( git => $git )->entries;
}

sub _actions_for {
    my ($task_id) = @_;
    return map  { $_->{action} }
           grep { ( $_->{task_id} // 0 ) == $task_id } _entries();
}

subtest 'every mutating command writes an entry' => sub {
    my @runs = (
        [ 'create',  App::karr::Cmd::Create->new( store => $store ), 'Alpha' ],
        [ 'create',  App::karr::Cmd::Create->new( store => $store ), 'Beta' ],
        [ 'move',    App::karr::Cmd::Move->new( store => $store ), 1, 'todo' ],
        [ 'edit',    App::karr::Cmd::Edit->new( store => $store, append_body => 'a note' ), 1 ],
        [ 'handoff', App::karr::Cmd::Handoff->new( store => $store, claim => 'reviewer' ), 1 ],
        [ 'archive', App::karr::Cmd::Archive->new( store => $store ), 2 ],
        [ 'delete',  App::karr::Cmd::Delete->new( store => $store, yes => 1 ), 2 ],
    );

    for my $run (@runs) {
        my ( $action, $cmd, @args ) = @$run;
        my ( $err, undef ) = _run_execute( $cmd, @args );
        is( $err, '', "$action executes cleanly" ) or diag("died with: $err");
    }

    is_deeply( [ _actions_for(1) ], [ 'create', 'move', 'edit', 'handoff' ],
        'task 1: create, move, edit and handoff all logged, in order' );
    is_deeply( [ _actions_for(2) ], [ 'create', 'archive', 'delete' ],
        'task 2: create, archive and delete all logged, in order' );
};

subtest 'entries carry the acting agent and the resulting status' => sub {
    my %by_action = map { $_->{action} => $_ } _entries();

    is( $by_action{handoff}{agent}, 'reviewer',
        'a command with --claim is attributed to the claim' );
    is( $by_action{handoff}{detail}, 'review',
        'and records the status the task ended up in' );
    is( $by_action{create}{agent}, 'Test User',
        'a command without --claim falls back to the Git identity' );
    is( $by_action{archive}{detail}, 'archived', 'archive records the new status' );

    ok( ( grep { defined $_->{ts} && length $_->{ts} } _entries() ) == scalar( _entries() ),
        'every entry is timestamped' );
};

subtest 'pick logs its mutation exactly once' => sub {
    # Task 1 is claimed by the handoff above and task 2 is gone, so give pick
    # something unclaimed to find -- in todo, since pick never takes a card
    # out of backlog (ticket k306).
    _run_execute( App::karr::Cmd::Create->new( store => $store, status => 'todo' ), 'Gamma' );

    my $cmd = App::karr::Cmd::Pick->new(
        store => $store,
        claim => 'agent-fox',
        move  => 'in-progress',
    );
    my ( $err, $out ) = _run_execute($cmd);
    is( $err, '', 'pick executes cleanly' ) or diag("died with: $err");
    like( $out, qr/Picked task 3/, 'pick took the free task' );
    is_deeply(
        [ map { $_->id } grep { $_->has_claimed_by && $_->claimed_by eq 'agent-fox' } $store->load_tasks ],
        [3], 'exactly one card is claimed by the picking agent' );

    # Pick saves the task (logged by the shared write path) *and* calls
    # append_log itself; the second must not become a duplicate entry.
    my @picks = grep { ( $_->{action} // '' ) eq 'pick' } _entries();
    is( scalar @picks, 1, 'exactly one pick entry' );
    is( $picks[0]{agent},  'agent-fox',   'attributed to the picking agent' );
    is( $picks[0]{detail}, 'in-progress', 'with the status pick moved it to' );
};

subtest 'karr log renders what the commands wrote' => sub {
    my ( $err, $out ) = _run_execute( App::karr::Cmd::Log->new( store => $store ) );
    is( $err, '', 'log executes cleanly' ) or diag("died with: $err");
    unlike( $out, qr/No log entries/, 'the log is no longer empty' );
    for my $action (qw( create move edit handoff archive delete pick )) {
        like( $out, qr/\b\Q$action\E\b/, "`karr log` shows the $action entry" );
    }
};

subtest 'bulk restore paths stay out of the log' => sub {
    my $before = scalar _entries();
    # import/restore reinstate state verbatim through BoardStore, below the
    # role that logs, so they must not flood the log with one entry per task.
    $store->save_task( $store->find_task(1) );
    is( scalar _entries(), $before, 'a direct BoardStore write is not logged' );
};
}

##############################################################################
# t/89-activity-log-refname.t
{
package P_89_activity_log_refname;

use strict;
use warnings;
use Test::More;
use lib 't/lib';
use TestGit qw( require_git_c );
require_git_c();
use File::Temp qw( tempdir );
use Encode qw( decode );
use YAML::XS qw( Dump );

use App::karr::Git;
use App::karr::BoardStore;
use App::karr::Task;
use App::karr::ActivityLog;
use App::karr::Cmd::Pick;
use App::karr::Lock;

# Regression for karr board ticket #75:
#   ActivityLog sanitized the git email into a ref name with
#   s/[^a-zA-Z0-9._-]/_/g, which is not the grammar git-check-ref-format
#   actually enforces. An ordinary address produced a name libgit2 refuses:
#
#     git config user.email 'a..b@example.com'
#     karr pick --claim x
#       -> the given reference name 'refs/karr/log/user/a..b_example.com'
#          is not valid                                            rc=1
#
#   ...and it died *after* the claim had been written, leaving the task
#   claimed and its lock ref behind. The same mapping also collapsed four
#   distinct addresses (a b@x, a-b@x, a+b@x, a/b@x) onto one log ref, and
#   turned every non-ASCII byte into '_'.
#
#   The identity is now percent-encoded: legal by construction, injective,
#   and reversible via decode_identity.

sub _init_repo {
    my ($email) = @_;
    my $repo = tempdir( CLEANUP => 1 );
    system( 'git', 'init', '-q', $repo );
    system( 'git', '-C', $repo, 'config', 'user.email', $email );
    system( 'git', '-C', $repo, 'config', 'user.name', 'Test User' );
    return $repo;
}

sub _run_execute {
    my ( $cmd, @args ) = @_;
    my $out;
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

sub _log_for {
    my ( $email, %args ) = @_;
    my $log = App::karr::ActivityLog->new( git => undef, %args );
    no warnings 'redefine';
    local *App::karr::ActivityLog::_email = sub { $email };
    return $log->identity;
}

subtest 'addresses git ref names cannot hold are encoded, not mangled' => sub {
    for my $email (
        'a..b@example.com',      # '..' is illegal anywhere in a ref name
        'ab@example.lock',       # a component may not end in '.lock'
        '.leading@example.com',  # a component may not start with '.'
        'trailing.@example.com', # ...nor end with '.'
        'sp ace@example.com',
        'q?uestion@example.com',
        'star*@example.com',
        'tilde~caret^@example.com',
        'colon:@example.com',
        'brack[et@example.com',
        'back\\slash@example.com',
        'at@{brace@example.com',
        '@',
        )
    {
        my $id = _log_for($email);
        ok( Git::Native->reference_name_is_valid("refs/karr/log/$id"),
            "'$email' -> refs/karr/log/$id is a valid ref name" );
        my ( $role, $decoded ) = App::karr::ActivityLog->decode_identity($id);
        is( $decoded, $email, "'$email' round-trips out of the ref name" );
        is( $role, 'user', "'$email' keeps its role component" );
    }
};

subtest 'distinct addresses never share one log ref' => sub {
    my @colliding = ( 'a b@x.com', 'a-b@x.com', 'a+b@x.com', 'a/b@x.com', 'a_b@x.com' );
    my %seen;
    $seen{ _log_for($_) }++ for @colliding;
    is( scalar keys %seen, scalar @colliding,
        'five addresses that used to sanitize to a_b_x.com get five refs' );
};

subtest 'a non-ASCII address survives as UTF-8, not as mojibake' => sub {
    my $octets = "j\xc3\xbcrgen\@example.com";       # what libgit2 hands back
    my $chars  = decode( 'UTF-8', $octets );

    my $from_octets = _log_for($octets);
    my $from_chars  = _log_for($chars);

    is( $from_chars, $from_octets,
        'characters and octets encode to the same ref name' );
    is( $from_octets, 'user/j%C3%BCrgen%40example.com',
        'the UTF-8 octets are percent-encoded, not replaced by _' );
    ok( Git::Native->reference_name_is_valid("refs/karr/log/$from_octets"),
        'and the name is legal' );

    my ( undef, $decoded ) = App::karr::ActivityLog->decode_identity($from_octets);
    is( $decoded, $chars, 'decodes back to the original characters' );
};

subtest 'the role component is encoded too' => sub {
    my $id = _log_for( 'dev@example.com', role => 'weird/role..name' );
    ok( Git::Native->reference_name_is_valid("refs/karr/log/$id"),
        "role 'weird/role..name' still yields a valid ref name" );
    my ($role) = App::karr::ActivityLog->decode_identity($id);
    is( $role, 'weird/role..name', 'role round-trips' );
};

subtest 'pick with an invalid-under-the-old-scheme email completes' => sub {
    my $repo = _init_repo('a..b@example.com');
    my $git  = App::karr::Git->new( dir => $repo );
    $git->write_ref( 'refs/karr/config', Dump( { version => 1, board => { name => 'T' } } ) );
    $git->write_ref( 'refs/karr/meta/next-id', "2\n" );
    my $store = App::karr::BoardStore->new( git => $git );
    $store->save_task(
        App::karr::Task->new(
            id       => 1,
            title    => 'Task 1',
            status   => 'todo',
            priority => 'high',
            class    => 'standard',
        )
    );

    my $cmd = App::karr::Cmd::Pick->new( store => $store, claim => 'agent-test' );
    my ( $err, $out ) = _run_execute($cmd);

    is( $err, '', 'pick does not die on the log write' ) or diag("died with: $err");
    like( $out, qr/Picked task 1/, 'the pick was reported' );
    ok( !$git->ref_exists( App::karr::Lock->LOCK_ROOT . '1/lock' ),
        'the task lock was released rather than left behind' );

    my @entries = App::karr::ActivityLog->new( git => $git )->entries;
    ok( ( grep { ( $_->{action} // '' ) eq 'pick' } @entries ),
        'the pick reached the activity log' );
};

subtest 'refs written under the old naming schemes are still read' => sub {
    my $repo = _init_repo('dev@example.com');
    my $git  = App::karr::Git->new( dir => $repo );

    # Pre-role scheme: bare sanitized email.
    $git->write_ref( 'refs/karr/log/dev_example.com',
        '{"ts":"2026-01-01T00:00:00Z","agent":"old","action":"move","task_id":1}' );
    # Role-qualified scheme with the pre-#75 sanitizer.
    $git->write_ref( 'refs/karr/log/user/dev_example.com',
        '{"ts":"2026-02-01T00:00:00Z","agent":"older","action":"edit","task_id":2}' );

    my $log = App::karr::ActivityLog->new( git => $git );
    $log->log_entry( agent => 'now', action => 'create', task_id => 3,
        ts => '2026-03-01T00:00:00Z' );

    ok( $git->ref_exists('refs/karr/log/user/dev%40example.com'),
        'the new entry went to the percent-encoded ref' );

    my @entries = $log->entries;
    is_deeply( [ map { $_->{task_id} } @entries ], [ 1, 2, 3 ],
        'both legacy refs are merged in ahead of the current one' );

    # ...and nothing is counted twice when a legacy name equals the new one.
    my @again = $log->entries;
    is( scalar @again, 3, 'reading again yields the same three entries' );
};

subtest 'an unwritable log warns instead of killing its caller' => sub {
    my $repo = _init_repo('dev@example.com');
    my $git  = App::karr::Git->new( dir => $repo );
    my $log  = App::karr::ActivityLog->new( git => $git );

    no warnings 'redefine';
    local *App::karr::ActivityLog::_ref = sub { 'refs/karr/log/user/bad..name' };

    my $warning = '';
    my $rc;
    {
        local $SIG{__WARN__} = sub { $warning .= $_[0] };
        $rc = eval { $log->log_entry( action => 'move', task_id => 1 ); 1 };
    }
    ok( $rc, 'log_entry returned rather than died' ) or diag("died with: $@");
    like( $warning, qr/not a valid git ref name/, 'and said so on stderr' );
    ok( !$git->ref_exists('refs/karr/log/user/bad..name'), 'nothing was written' );
};
}

##############################################################################
# t/278-log-since-action.t
{
package P_278_log_since_action;

use strict;
use warnings;
use Test::More;
use lib 't/lib';
use TestGit qw( require_git_c );
require_git_c();
use TestKarr qw( run_karr );
use Cwd qw( abs_path );
use File::Temp qw( tempdir );

# Regression tests for ticket #278 -- `karr log` had no way to ask for a
# period or a kind of action. `--since YYYY-MM-DD` keeps entries timestamped
# on or after the date (string comparison against the RFC3339 ts, matching
# kanban-md's entry.Timestamp.Before(opts.Since)); `--action KIND` keeps one
# action kind, validated against App::karr::ActivityLog/ACTIONS -- the same
# constant the writers' actions are checked against, so the vocabulary cannot
# drift. A bad --since or --action used to be answered with "No log entries."
# and exit 0, which reads as "no activity" when the truth is "no such
# date/action"; both are now usage errors (2, ADR 0002).

my $ROOT = abs_path('.');

sub _run_karr { return run_karr(@_) }

sub _git_repo {
    my $repo = tempdir( CLEANUP => 1 );
    system( 'git', 'init', '-q', $repo ) == 0 or die 'git init failed';
    system( 'git', '-C', $repo, 'config', 'user.email', 'test@example.com' );
    system( 'git', '-C', $repo, 'config', 'user.name',  'Test User' );
    return $repo;
}

# A board whose log holds entries across two dates and two action kinds:
#   move on 2026-01-01 (tasks 1, 2), create on 2026-01-02 (task 3),
#   move on 2026-01-03 (task 4).
sub _build_board_repo_with_log {
    my ($label) = @_;
    my $repo = _git_repo();
    is( _run_karr( $repo, 'init', '--name', "Board $label" )->{exit},
        0, "setup: karr init succeeds for board $label" );

    my @lines = (
        qq({"ts":"2026-01-01T10:00:00Z","agent":"fox-owl","action":"move","task_id":1}),
        qq({"ts":"2026-01-01T11:00:00Z","agent":"fox-owl","action":"move","task_id":2}),
        qq({"ts":"2026-01-02T10:00:00Z","agent":"fox-owl","action":"create","task_id":3}),
        qq({"ts":"2026-01-03T10:00:00Z","agent":"fox-owl","action":"move","task_id":4}),
    );
    my $rc = system(
        $^X, "-I$ROOT/lib", '-e',
        'use App::karr::Git; '
            . 'my $g = App::karr::Git->new(dir => $ARGV[0]); '
            . '$g->write_ref("refs/karr/log/fox-owl", join("\n", @ARGV[1..$#ARGV])) '
            . 'or die "write_ref failed";',
        $repo, @lines,
    );
    is( $rc, 0, 'setup: wrote four log entries to refs/karr/log/fox-owl' );
    return $repo;
}

# k402: the board is built once per distinct argument list and copied for
# every later caller; no test sees the template itself. MSWin32 has no cp and
# builds every board afresh.
my %TEMPLATE_BOARD_REPO_WITH_LOG;

sub _board_repo_with_log {
    return _build_board_repo_with_log(@_) if $^O eq 'MSWin32';
    my $from = $TEMPLATE_BOARD_REPO_WITH_LOG{ '' } //= _build_board_repo_with_log(@_);
    require File::Temp;
    my $copy = File::Temp::tempdir( CLEANUP => 1 );
    system( 'cp', '-Rp', "$from/.", $copy ) == 0 or die "copy the board template: $from";
    return ref $from ? path($copy) : $copy;
}

subtest 'log --since keeps entries on or after the date' => sub {
    my $repo = _board_repo_with_log('Since');

    my $rv = _run_karr( $repo, 'log', '--since', '2026-01-02' );
    is( $rv->{exit}, 0, 'log --since 2026-01-02 exits 0' ) or diag $rv->{stderr};
    my @lines = grep { /\S/ } split /\n/, $rv->{stdout};
    is( scalar @lines, 2, 'log --since 2026-01-02 keeps the two later entries' );
    like( $rv->{stdout}, qr/2026-01-02/, 'keeps the entry from the --since day itself' );
    unlike( $rv->{stdout}, qr/2026-01-01/, 'drops the earlier entries' );
};

subtest 'log --since with a bad date is a usage error' => sub {
    my $repo = _board_repo_with_log('SinceBad');

    for my $bad ( 'bogus', '2026-02-30', '2026-1-1' ) {
        my $rv = _run_karr( $repo, 'log', '--since', $bad );
        is( $rv->{exit}, 2, "log --since $bad is a usage error (2), not an empty log" )
            or diag "stderr: $rv->{stderr}\nstdout: $rv->{stdout}";
        is( $rv->{stdout}, '', "log --since $bad prints no entries" );
        like( $rv->{stderr}, qr/invalid --since date/,
            "log --since $bad names the offending option" );
    }
};

subtest 'log --action keeps one action kind' => sub {
    my $repo = _board_repo_with_log('Action');

    my $rv = _run_karr( $repo, 'log', '--action', 'create' );
    is( $rv->{exit}, 0, 'log --action create exits 0' ) or diag $rv->{stderr};
    my @lines = grep { /\S/ } split /\n/, $rv->{stdout};
    is( scalar @lines, 1, 'log --action create keeps the single create entry' );
    like( $rv->{stdout}, qr/create/, 'the kept entry is the create' );
    unlike( $rv->{stdout}, qr/move/, 'drops the move entries' );
};

subtest 'log --action with an unknown kind is a usage error listing the valid ones' => sub {
    my $repo = _board_repo_with_log('ActionBad');

    my $rv = _run_karr( $repo, 'log', '--action', 'bogus' );
    is( $rv->{exit}, 2, 'log --action bogus is a usage error (2), not an empty log' )
        or diag "stderr: $rv->{stderr}\nstdout: $rv->{stdout}";
    is( $rv->{stdout}, '', 'log --action bogus prints no entries' );
    like( $rv->{stderr}, qr/invalid --action "bogus"/,
        'log --action bogus names the offending value' );
    like( $rv->{stderr}, qr/valid: archive, create, delete, edit, handoff, move, needs, pick/,
        'log --action bogus lists the actions the log can actually hold' );
};

subtest 'log --since and --action combine' => sub {
    my $repo = _board_repo_with_log('Combined');

    my $rv = _run_karr( $repo, 'log', '--since', '2026-01-02', '--action', 'move' );
    is( $rv->{exit}, 0, 'log --since 2026-01-02 --action move exits 0' )
        or diag $rv->{stderr};
    my @lines = grep { /\S/ } split /\n/, $rv->{stdout};
    is( scalar @lines, 1, 'keeps only the move on or after the date' );
    like( $rv->{stdout}, qr/task#4/, 'the kept entry is task 4' );
};

subtest 'log --since --json still filters' => sub {
    my $repo = _board_repo_with_log('SinceJson');

    my $rv = _run_karr( $repo, 'log', '--since', '2026-01-03', '--json' );
    is( $rv->{exit}, 0, 'log --since 2026-01-03 --json exits 0' ) or diag $rv->{stderr};
    like( $rv->{stdout}, qr/"task_id":4/, 'the JSON payload holds only task 4' );
    unlike( $rv->{stdout}, qr/"task_id":1/, 'the JSON payload drops task 1' );
};
}

##############################################################################
# t/151-log-last-range.t
{
package P_151_log_last_range;

use strict;
use warnings;
use Test::More;
use lib 't/lib';
use TestGit qw( require_git_c );
require_git_c();
use TestKarr qw( run_karr );
use Cwd qw( abs_path );
use File::Temp qw( tempdir );

# Regression tests for ticket #151 -- karr log --last 0 and --last -N were
# silently mishandled by a truthiness guard inside App::karr::Cmd::Log:
#   if ($self->last && @entries > $self->last)
# 0 is falsy, so the one option whose job is to bound the output removed the
# bound; a negative passed the guard and sliced an empty range, so the command
# reported an empty log with exit 0 -- indistinguishable from "the board has
# no activity". Same defect, same fix as ticket #76 (Show.pm:161-162,
# Context.pm:97-99), which has already been applied twice in this tree.
# ADR 0002 classifies an invalid option value as a usage error (2).

my $ROOT = abs_path('.');

# In-process runner (t/lib/TestKarr.pm): same ($cwd, @argv) signature and
# { exit, stdout, stderr } return as the open3 helper this file used to carry,
# dispatched through the shared App::karr::Dispatch path. KARR_TEST_SUBPROC=1
# restores the old open3 path.
sub _run_karr { return run_karr(@_) }

sub _git_repo {
    my $repo = tempdir( CLEANUP => 1 );
    system( 'git', 'init', '-q', $repo ) == 0 or die 'git init failed';
    system( 'git', '-C', $repo, 'config', 'user.email', 'test@example.com' );
    system( 'git', '-C', $repo, 'config', 'user.name',  'Test User' );
    return $repo;
}

sub _build_board_repo_with_log {
    my ($label) = @_;
    my $repo = _git_repo();
    is( _run_karr( $repo, 'init', '--name', "Board $label" )->{exit},
        0, "setup: karr init succeeds for board $label" );

    # Six entries is enough to make "--last 0" visibly wrong (unbounded dump)
    # and to keep the test identical in shape to the repro in #151.
    my @lines;
    for my $i ( 1 .. 6 ) {
        my $ts = sprintf '2026-01-01T00:0%d:00Z', $i;
        push @lines,
            qq({"ts":"$ts","agent":"fox-owl","action":"move","task_id":$i});
    }
    my $rc = system(
        $^X, "-I$ROOT/lib", '-e',
        'use App::karr::Git; '
            . 'my $g = App::karr::Git->new(dir => $ARGV[0]); '
            . '$g->write_ref("refs/karr/log/fox-owl", join("\n", @ARGV[1..$#ARGV])) '
            . 'or die "write_ref failed";',
        $repo, @lines,
    );
    is( $rc, 0, 'setup: wrote six log entries to refs/karr/log/fox-owl' );
    return $repo;
}

# k402: the board is built once per distinct argument list and copied for
# every later caller; no test sees the template itself. MSWin32 has no cp and
# builds every board afresh.
my %TEMPLATE_BOARD_REPO_WITH_LOG;

sub _board_repo_with_log {
    return _build_board_repo_with_log(@_) if $^O eq 'MSWin32';
    my $from = $TEMPLATE_BOARD_REPO_WITH_LOG{ '' } //= _build_board_repo_with_log(@_);
    require File::Temp;
    my $copy = File::Temp::tempdir( CLEANUP => 1 );
    system( 'cp', '-Rp', "$from/.", $copy ) == 0 or die "copy the board template: $from";
    return ref $from ? path($copy) : $copy;
}

subtest 'log --last 0 is a usage error, not a silent bound removal' => sub {
    my $repo = _board_repo_with_log('Last0');

    my $rv = _run_karr( $repo, 'log', '--last', 0 );
    is( $rv->{exit}, 2, 'log --last 0 is a usage error (2), not an unbounded dump' )
        or diag "stderr: $rv->{stderr}\nstdout: $rv->{stdout}";
    is( $rv->{stdout}, '', 'log --last 0 prints no entries' );
    like( $rv->{stderr}, qr/--last/, 'log --last 0 names the offending option' );
};

subtest 'log --last -N is a usage error, not an empty log' => sub {
    my $repo = _board_repo_with_log('LastNeg');

    for my $bad ( -1, -3, -10 ) {
        my $rv = _run_karr( $repo, 'log', '--last', $bad );
        is( $rv->{exit}, 2, "log --last $bad is a usage error (2), not an empty log" )
            or diag "stderr: $rv->{stderr}\nstdout: $rv->{stdout}";
        is( $rv->{stdout}, '',
            "log --last $bad prints no entries (no false \"No log entries.\")" );
        like( $rv->{stderr}, qr/--last/,
            "log --last $bad names the offending option" );
    }
};

subtest 'log --last 0 --json still exits 2' => sub {
    # --json must not turn a usage error into a silent success. The pre-fix
    # behaviour printed "[]" with exit 0 (ticket #151), so this pins the
    # ADR-0002 contract that --json is orthogonal to usage-error exit codes.
    my $repo = _board_repo_with_log('Last0Json');

    my $rv = _run_karr( $repo, 'log', '--last', 0, '--json' );
    is( $rv->{exit}, 2, 'log --last 0 --json still exits 2' )
        or diag "stderr: $rv->{stderr}\nstdout: $rv->{stdout}";
    is( $rv->{stdout}, '', 'log --last 0 --json prints no JSON array' );
    like( $rv->{stderr}, qr/--last/, 'names the offending option' );
};

subtest 'log --last 1 still works' => sub {
    # Pin that the range check did not break the normal path -- six entries,
    # --last 1, expect exactly one line.
    my $repo = _board_repo_with_log('Last1');

    my $rv = _run_karr( $repo, 'log', '--last', 1 );
    is( $rv->{exit}, 0, 'log --last 1 exits 0' ) or diag $rv->{stderr};
    my @lines = grep { /\S/ } split /\n/, $rv->{stdout};
    is( scalar @lines, 1, 'log --last 1 prints exactly one entry' );
};
}

##############################################################################
# t/123-context-activity-section.t
{
package P_123_context_activity_section;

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
use App::karr::ActivityLog;
use App::karr::Task;
use App::karr::Cmd::Context;
use MockStore;

# Regression for karr board ticket #92:
#   `Cmd/Context.pm` built its four sections purely from task state and never
#   looked at refs/karr/log/*, even though #64 had already made every mutating
#   command write to it. `karr context` -- the briefing an agent reads before
#   picking up work -- therefore never showed any of the board's activity
#   history.
#
#   The maintainer's decision (ticket #92, 2026-08-10): add the log, but
#   bounded -- the last N entries written by identities *other* than the one
#   invoking `context`, since an agent already knows what it itself just did
#   (`karr show --me` covers that) and the value of a briefing is what
#   everybody else has been doing.

sub _init_repo {
    my $repo = tempdir( CLEANUP => 1 );
    system( 'git', 'init', '-q', $repo );
    system( 'git', '-C', $repo, 'config', 'user.email', 'me@example.com' );
    system( 'git', '-C', $repo, 'config', 'user.name', 'Me' );
    return $repo;
}

sub _run_execute {
    my ( $cmd, @args ) = @_;
    my $out;
    my $err = do {
        local $@;
        eval {
            local *STDOUT;
            # Same layer bin/karr installs via enable_std_utf8: reopening
            # STDOUT drops it, and App::karr::Encoding's POD makes putting it
            # back the in-process capturer's job. Without it the em dash in a
            # noted item (ticket #108) prints wide and warns.
            open STDOUT, '>:encoding(UTF-8)', \$out or die $!;
            $cmd->execute( \@args, [] );
        };
        $@;
    };
    return ( $err, $out );
}

my $repo = _init_repo();
my $git  = App::karr::Git->new( dir => $repo );
$git->write_ref( 'refs/karr/config', Dump( { version => 1, board => { name => 'T' } } ) );
$git->write_ref( 'refs/karr/meta/next-id', "2\n" );
my $store = App::karr::BoardStore->new( git => $git );
$store->save_task(
    App::karr::Task->new(
        id => 1, title => 'Task 1', status => 'todo',
        priority => 'high', class => 'standard',
    )
);

# Two distinct identities sharing this repo's one Git config, disambiguated by
# role the same way App::karr::ActivityLog's own POD describes a human and an
# agent sharing one clone. `context` below always runs as role => 'user', so
# these role => 'agent' entries are "somebody else" to it.
my $other = App::karr::ActivityLog->new( git => $git, role => 'agent' );
$other->log_entry( agent => 'agent-fox', action => 'move', task_id => 1,
    detail => 'in-progress', ts => '2026-01-01T00:00:00Z' );
$other->log_entry( agent => 'agent-fox', action => 'edit', task_id => 1,
    detail => 'in-progress', ts => '2026-01-02T00:00:00Z' );
$other->log_entry( agent => 'agent-owl', action => 'edit', task_id => 1,
    detail => 'in-progress', ts => '2026-01-03T00:00:00Z' );
$other->log_entry( agent => 'agent-owl', action => 'edit', task_id => 1,
    detail => 'in-progress', ts => '2026-01-04T00:00:00Z' );
$other->log_entry( agent => 'agent-owl', action => 'edit', task_id => 1,
    detail => 'in-progress', ts => '2026-01-05T00:00:00Z' );
$other->log_entry( agent => 'agent-owl', action => 'edit', task_id => 1,
    detail => 'in-progress', ts => '2026-01-06T00:00:00Z' );

# This identity's own entry -- context, invoked as role => 'user' below, must
# never show it.
my $mine = App::karr::ActivityLog->new( git => $git, role => 'user' );
$mine->log_entry( agent => 'Me', action => 'create', task_id => 1,
    detail => 'todo', ts => '2026-01-07T00:00:00Z' );

subtest 'the activity section shows other identities, not this one' => sub {
    my $cmd = App::karr::Cmd::Context->new(
        store => $store, git => $git, role => 'user',
        sections => 'activity',
    );
    my ( $err, $out ) = _run_execute($cmd);
    is( $err, '', 'context executes cleanly' ) or diag("died with: $err");

    like( $out, qr/### Recent Activity/, 'the section header is rendered' );
    like( $out, qr/agent-fox/, 'the other identity\'s agent-fox entries show up' )
        or diag("got:\n$out");
    like( $out, qr/agent-owl/, 'and its agent-owl entries too' )
        or diag("got:\n$out");
    unlike( $out, qr/\bcreate\b/, 'but not this identity\'s own create entry' )
        or diag("got:\n$out");
};

subtest 'it is bounded to the last N entries by default (5)' => sub {
    my $cmd = App::karr::Cmd::Context->new(
        store => $store, git => $git, role => 'user',
        sections => 'activity',
    );
    my ( undef, $out ) = _run_execute($cmd);

    my @lines = grep { /^- / } split /\n/, $out;
    is( scalar @lines, 5, 'exactly five entries, not all six' );
    unlike( $out, qr/2026-01-01T00:00:00Z/,
        'the oldest of the six other-agent entries fell off the bound' )
        or diag("got:\n$out");
    like( $out, qr/2026-01-06T00:00:00Z/, 'the newest one is kept' )
        or diag("got:\n$out");
};

subtest '--activity-limit narrows the bound' => sub {
    my $cmd = App::karr::Cmd::Context->new(
        store => $store, git => $git, role => 'user',
        sections => 'activity', activity_limit => 2,
    );
    my ( undef, $out ) = _run_execute($cmd);

    my @lines = grep { /^- / } split /\n/, $out;
    is( scalar @lines, 2, '--activity-limit 2 keeps only two' );
    like( $out, qr/2026-01-06T00:00:00Z/, 'the newest' ) or diag("got:\n$out");
    like( $out, qr/2026-01-05T00:00:00Z/, 'and the second newest' ) or diag("got:\n$out");
};

subtest 'newest first' => sub {
    my $cmd = App::karr::Cmd::Context->new(
        store => $store, git => $git, role => 'user',
        sections => 'activity', activity_limit => 2,
    );
    my ( undef, $out ) = _run_execute($cmd);

    my ($first_ts) = $out =~ /^- (\S+)/m;
    is( $first_ts, '2026-01-06T00:00:00Z', 'the most recent entry leads' )
        or diag("got:\n$out");
};

subtest '--sections omitting activity leaves it out entirely' => sub {
    my $cmd = App::karr::Cmd::Context->new(
        store => $store, git => $git, role => 'user',
        sections => 'blocked',
    );
    my ( undef, $out ) = _run_execute($cmd);
    unlike( $out, qr/Recent Activity/, 'no activity section when not requested' )
        or diag("got:\n$out");
};

subtest '--json carries the section in the same shape as the others' => sub {
    my $cmd = App::karr::Cmd::Context->new(
        store => $store, git => $git, role => 'user',
        sections => 'activity', activity_limit => 3, json => 1,
    );
    my ( $err, $out ) = _run_execute($cmd);
    is( $err, '', 'context --json executes cleanly' ) or diag("died with: $err");

    my $data = decode_json($out);
    is( ref $data->{sections}, 'ARRAY', 'sections is the same top-level array' );
    my ($section) = grep { $_->{name} eq 'activity' } @{ $data->{sections} };
    ok( $section, 'an "activity" section is present, named like the rest' )
        or diag("got:\n$out");
    is( ref $section->{items}, 'ARRAY', 'wrapped in items, like the rest' );
    is( scalar @{ $section->{items} }, 3, 'bounded by --activity-limit' );

    my $item = $section->{items}[0];
    is( $item->{ts}, '2026-01-06T00:00:00Z', 'newest first here too' );
    is( $item->{agent}, 'agent-owl', 'carries the acting agent' );
    is( $item->{action}, 'edit', 'and the action' );
    is( $item->{task_id}, 1, 'and the task id' );
    is( $item->{detail}, 'in-progress', 'and the detail, when present' );
};

subtest '--activity-limit below 1 is a usage error, not a silent surprise' => sub {
    # The bound is the whole point of the section, and the two out-of-range
    # values failed in opposite, equally silent directions: the falsy guard in
    # _recent_activity read 0 as "no bound", pouring the entire log into the
    # briefing the option exists to keep short, and a negative produced an
    # empty section with exit 0 -- indistinguishable from "nobody else acted".
    # `show --last` settled this for count options in ticket #76 / ADR 0002.
    for my $bad ( 0, -3 ) {
        my $cmd = App::karr::Cmd::Context->new(
            store => $store, git => $git, role => 'user',
            sections => 'activity', activity_limit => $bad,
        );
        my ( $err, $out ) = _run_execute($cmd);
        like( $err, qr/^Usage error: --activity-limit must be 1 or greater/,
            "--activity-limit $bad is refused as a usage error" )
            or diag( "got err: $err\nout:\n" . ( $out // '' ) );
        unlike( $out // '', qr/Recent Activity/,
            "--activity-limit $bad renders no section at all" );
    }
};

subtest 'a store double with no git-backed log renders no activity section' => sub {
    # Regression guard: MockStore's git double used to answer every
    # unrecognised call (list_refs, read_ref included) with a bare `1` via
    # AUTOLOAD, which _recent_activity would have tried to decode as a log
    # entry and crashed on ($e->{ts}) against a non-reference. MockStore now
    # stubs list_refs/read_ref explicitly; this exercises that stub through
    # the real command the way t/108 already drives Context.
    my $cmd = App::karr::Cmd::Context->new(
        store => MockStore->new(
            tasks => [ App::karr::Task->new(
                id => 1, title => 'Solo', status => 'todo', priority => 'high',
            ) ],
        ),
    );
    my ( $err, $out ) = _run_execute($cmd);
    is( $err, '', 'context does not die without a real git-backed log' )
        or diag("died with: $err");
    unlike( $out, qr/Recent Activity/, 'and simply omits the section' )
        or diag("got:\n$out");
};
}

##############################################################################
# t/133-boardaccess-write-doors.t
{
package P_133_boardaccess_write_doors;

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
use App::karr::ActivityLog;
use App::karr::Role::BoardAccess;
use App::karr::Cmd::Create;
use App::karr::Cmd::Delete;
use App::karr::Cmd::List;

# Regression for karr board ticket #120 -- the two write doors on
# Role::BoardAccess, both found while documenting the role for #118.
#
# 1. delete_task logged unconditionally. save_task returns early on a write
#    that did not land ("return $wrote unless $wrote") and never logs it;
#    delete_task called log_task_write whatever BoardStore::delete_task
#    answered, so deleting an id that was never there still appended to
#    refs/karr/log/*. Since #64 that log is what `karr log` and
#    `karr show --me` read, so the phantom delete was reported as an action
#    that happened. The entry has no room to say "attempted" -- agent, action,
#    task id -- so the guard belongs on delete_task too, and this file pins it.
#
# 2. save_config on the role was unreachable and would have corrupted the
#    board. Its no-argument fallback handed BoardStore::save_config the
#    `config` attribute from Role::BoardDiscovery, an App::karr::Config OBJECT,
#    where that method wants the plain effective-config hash (it reads
#    $effective->{version} and diffs the whole thing against the defaults).
#    It did not die on the mismatch: it wrote a refs/karr/config with the
#    blessed hash's `data` and `file` keys at the top level, burying the real
#    config -- board.name included -- under `data:`. Nothing called it, which
#    is the only reason no board was lost. The method is gone; config writes go
#    through $self->store->save_config($hash), as Cmd::Config and Cmd::Init do.

sub _board {
    my $repo = tempdir( CLEANUP => 1 );
    system( 'git', 'init', '-q', $repo ) == 0 or die "git init failed";
    system( 'git', '-C', $repo, 'config', 'user.email', 'dev@example.com' ) == 0
        or die "git config failed";
    system( 'git', '-C', $repo, 'config', 'user.name', 'Test User' ) == 0
        or die "git config failed";

    my $git = App::karr::Git->new( dir => $repo );
    $git->write_ref( 'refs/karr/config',
        Dump( { version => 1, board => { name => 'Doors' } } ) );
    $git->write_ref( 'refs/karr/meta/next-id', "1\n" );
    return ( $git, App::karr::BoardStore->new( git => $git ) );
}

sub _run_execute {
    my ( $cmd, @args ) = @_;
    my $out;
    my $err = do {
        local $@;
        eval {
            local ( *STDOUT, *STDERR );
            open STDOUT, '>', \$out  or die $!;
            open STDERR, '>', \my $e or die $!;
            $cmd->execute( \@args, [] );
        };
        $@;
    };
    return ( $err // '', $out );
}

sub _entries {
    my ($git) = @_;
    return App::karr::ActivityLog->new( git => $git )->entries;
}

sub _deletes_of {
    my ( $git, $id ) = @_;
    return grep { $_->{action} eq 'delete' && ( $_->{task_id} // -1 ) == $id }
        _entries($git);
}

subtest 'delete_task on an id that was never there writes no log entry' => sub {
    my ( $git, $store ) = _board();
    my $cmd = App::karr::Cmd::Delete->new( store => $store, yes => 1 );

    my $removed = $cmd->delete_task(999);
    ok( !$removed, 'the store reports that nothing was removed' );
    is( scalar( _entries($git) ), 0,
        'and the activity log stayed empty -- no delete of 999 to report' );
};

subtest 'delete_task logs the delete that did remove something' => sub {
    my ( $git, $store ) = _board();
    my ( $err ) = _run_execute( App::karr::Cmd::Create->new( store => $store ), 'Alpha' );
    is( $err, '', 'a task to delete is created' ) or diag $err;

    my $cmd = App::karr::Cmd::Delete->new( store => $store, yes => 1 );
    ok( $cmd->delete_task(1), 'deleting the task that exists succeeds' );
    is( scalar( _deletes_of( $git, 1 ) ), 1,
        'exactly one delete entry for task 1' );

    # The second call finds nothing left. Without the guard this is the shape
    # the log lied in: two deletes for one task.
    ok( !$cmd->delete_task(1), 'deleting it again removes nothing' );
    is( scalar( _deletes_of( $git, 1 ) ), 1,
        'and adds no second delete entry for the same task' );
};

subtest '`karr delete` on a missing id leaves no trace in the log' => sub {
    # The user-visible half: Cmd::Delete goes through delete_task_guarded, which
    # dies on the missing id before it logs. Pinned here so the two delete paths
    # keep answering alike.
    my ( $git, $store ) = _board();
    my ( $seed ) = _run_execute( App::karr::Cmd::Create->new( store => $store ), 'Alpha' );
    is( $seed, '', 'a task exists so the board is not empty' ) or diag $seed;

    my ( $err ) = _run_execute(
        App::karr::Cmd::Delete->new( store => $store, yes => 1 ), '99' );
    like( $err, qr/1 of 1 ids failed/, 'the batch reports the failure' );

    is( scalar( grep { $_->{action} eq 'delete' } _entries($git) ), 0,
        'no delete entry was written for the id that does not exist' );
};

subtest 'the role offers no config-write door of its own' => sub {
    my ( $git, $store ) = _board();
    my $cmd = App::karr::Cmd::List->new( store => $store );

    ok( !App::karr::Role::BoardAccess->can('save_config'),
        'Role::BoardAccess has no save_config' );
    ok( !$cmd->can('save_config'),
        'so a command composing it does not inherit one either' );
    ok( $store->can('save_config'),
        'the store keeps the single config-write choke point' );

    # Why re-adding the old fallback would be wrong: the two sides disagree on
    # the type. $self->config is the queryable object; save_config wants the
    # hash it was built from.
    isa_ok( $cmd->config, 'App::karr::Config',
        'the config attribute from Role::BoardDiscovery' );
    is( ref( $store->effective_config ), 'HASH',
        'while BoardStore::save_config takes the plain effective-config hash' );
};
}

done_testing;
