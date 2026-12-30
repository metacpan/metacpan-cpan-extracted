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
# t/76-cli-argv-contract.t
{
package P_76_cli_argv_contract;

use strict;
use warnings;
use Test::More;
use lib 't/lib';
use TestGit qw( require_git_c );
use TestShell ();
require_git_c();
use TestKarr qw( run_karr );
use File::Temp qw( tempdir );
use Cwd qw( abs_path );
use Encode qw( encode_utf8 );

# Regression tests for karr board tickets #71, #72, #74 and part of #76 -- four
# defects at the argv/dispatch boundary (MooX::Cmd + MooX::Options).
#
# #71 bin/karr rewrote the dashed command spellings only at $ARGV[0]:
#       $ARGV[0] = 'getrefs' if $ARGV[0] eq 'get-refs';
#     With the documented root option in front, $ARGV[0] is the option, so
#     `karr --dir PATH get-refs REF` exited 2 with "Unknown command: get-refs",
#     and the cmd form `karr get-refs REF --dir PATH` exited 2 with "Unknown
#     option: dir" because the board-less commands never declared --dir at all.
#     Both shapes were unreachable for exactly the caller they exist for: an
#     orchestrator driving karr from outside the target repository.
#
# #72 A bare "--" was not honoured as the end-of-options separator, so an
#     option-shaped positional could only be passed via a named option:
#     `karr create -- "--json"` died "Title is required" (the separator and the
#     escaped title were both swallowed by positional_args) while
#     `karr create --title "--json"` worked.
#
# #74 `karr get-refs missing/ref` printed one empty line, said "Fetched ..." on
#     stderr and exited 0, so `karr get-refs spec.md > spec.md` silently
#     truncated the file it was meant to fill. A consumer could not tell an
#     absent ref from an empty one.
#
# #76 `karr show --last 0` (and any negative) was clamped to 1 and answered
#     with one task at exit 0, indistinguishable from a correct call. ADR 0002
#     classifies an invalid option value as a usage error (2).
#
# Every subtest below was probed against the pre-fix tree first and asserts the
# post-fix contract. Five of the six are RED without the lib/ + bin/ changes;
# the "left alone" subtest is a GREEN pin that has to survive them, since the
# chosen fix (registering the dashed spellings as command names rather than
# rewriting argv) is precisely the one that cannot mangle a payload.

my $ROOT = abs_path('.');

# In-process runner (t/lib/TestKarr.pm): same ($cwd, @argv) signature and
# { exit, stdout, stderr } return as the open3 helper this file used to carry,
# dispatched through the shared App::karr::Dispatch path. Same octet contract
# on both edges as before: App::karr::Encoding's :encoding(UTF-8) layer on
# STDOUT/STDERR still runs inside dispatch, so the non-ASCII assertion below
# is still about octets (t/70's rationale). KARR_TEST_SUBPROC=1 restores the
# old open3 path.
sub _run_karr { return run_karr(@_) }

# A git repo with no remote (so nothing in here waits on transport) and no
# board unless the caller asks for one.
sub _git_repo {
    my $repo = tempdir( CLEANUP => 1 );
    system( 'git', 'init', '-q', $repo ) == 0 or die 'git init failed';
    system( 'git', '-C', $repo, 'config', 'user.email', 'test@example.com' );
    system( 'git', '-C', $repo, 'config', 'user.name',  'Test User' );
    return $repo;
}

sub _board_repo {
    my ($label) = @_;
    my $repo = _git_repo();
    is( _run_karr( $repo, 'init', '--name', "Board $label" )->{exit},
        0, "setup: karr init succeeds for board $label" );
    return $repo;
}

# Every ref outside refs/karr/*, read with plain git so the assertion never
# depends on the discovery path under test.
sub _helper_refs {
    my ($repo) = @_;
    return grep { !m{^refs/karr/} } split /\n/,
        TestShell::capture( 'git', '-C', $repo, 'for-each-ref', '--format=%(refname)' );
}

# --------------------------------------------------------------- ticket #71

subtest '--dir before the subcommand reaches the dashed helper-ref commands' => sub {
    my $A = _board_repo('A');    # cwd for every call: never the target
    my $B = _board_repo('B');

    my $set = _run_karr( $A, '--dir', $B, 'set-refs', 'spec/1234.md', 'payload', 'here' );
    is( $set->{exit}, 0, 'karr --dir B set-refs ... exits 0 (space form)' )
        or diag $set->{stderr};
    like( $set->{stderr}, qr{refs/spec/1234\.md}, 'set-refs names the ref it stored' );

    is_deeply( [ _helper_refs($B) ], ['refs/spec/1234.md'],
        'the helper ref landed in board B, the --dir target' );
    is_deeply( [ _helper_refs($A) ], [],
        'board A -- the process cwd -- got no helper ref at all' );

    my $get = _run_karr( $A, '--dir', $B, 'get-refs', 'spec/1234.md' );
    is( $get->{exit},   0,                 'karr --dir B get-refs REF exits 0' )
        or diag $get->{stderr};
    is( $get->{stdout}, "payload here\n",  'and prints B\'s payload on stdout' );

    my $eq = _run_karr( $A, "--dir=$B", 'get-refs', 'spec/1234.md' );
    is( $eq->{exit},   0,                'the --dir=PATH equals form works too' )
        or diag $eq->{stderr};
    is( $eq->{stdout}, "payload here\n", 'and prints the same payload' );

    my $an = _run_karr( $A, '--dir', $B, 'agent-name' );
    is( $an->{exit}, 0, 'karr --dir B agent-name exits 0' ) or diag $an->{stderr};
    like( $an->{stdout}, qr/\A[a-z0-9]+(?:-[a-z0-9]+)*\n\z/,
        'and prints a claim-safe checkout name, not "Unknown command" (ADR 0005)' );
};

subtest '--dir after the subcommand works on the board-less ref commands' => sub {
    my $A = _board_repo('A2');
    my $B = _board_repo('B2');

    my $set = _run_karr( $A, 'set-refs', 'spec/cmd-form.md', 'cmd', 'form', '--dir', $B );
    is( $set->{exit}, 0, 'karr set-refs REF TEXT --dir B exits 0' ) or diag $set->{stderr};

    is_deeply( [ _helper_refs($B) ], ['refs/spec/cmd-form.md'],
        'the ref landed in B' );
    is_deeply( [ _helper_refs($A) ], [], 'and not in the cwd repo' );

    my $get = _run_karr( $A, 'get-refs', 'spec/cmd-form.md', '--dir', $B );
    is( $get->{exit},   0,             'karr get-refs REF --dir B exits 0' )
        or diag $get->{stderr};
    is( $get->{stdout}, "cmd form\n",  'the --dir tokens stayed out of the payload' );
};

subtest 'a payload or title that merely spells a command alias is left alone' => sub {
    my $repo = _board_repo('Literal');

    # The fix registers the dashed spellings as command names instead of
    # rewriting argv, so nothing downstream of the dispatched command can be
    # mangled into its internal spelling.
    is( _run_karr( $repo, 'set-refs', 'lit/ref', 'set-refs' )->{exit},
        0, 'set-refs can store the literal text "set-refs"' );
    is( _run_karr( $repo, 'get-refs', 'lit/ref' )->{stdout},
        "set-refs\n", 'the payload round-trips verbatim, not as "setrefs"' );

    my $create = _run_karr( $repo, 'create', '--title', 'agent-name' );
    is( $create->{exit}, 0, 'a task may be titled "agent-name"' )
        or diag $create->{stderr};
    like( $create->{stdout}, qr/\bagent-name\b/,
        'and keeps the dashed spelling in its title' );
};

# --------------------------------------------------------------- ticket #72

subtest '-- ends option processing, so an option-shaped positional survives' => sub {
    my $repo = _board_repo('Separator');

    my $create = _run_karr( $repo, 'create', '--', '--json' );
    is( $create->{exit}, 0, 'karr create -- --json exits 0' ) or diag $create->{stderr};
    like( $create->{stdout}, qr/\Q--json\E/, 'the title is the escaped token itself' );

    my $flagish = _run_karr( $repo, 'create', '--', '--dir makes set-refs unreachable' );
    is( $flagish->{exit}, 0, 'an option-shaped sentence survives the separator' )
        or diag $flagish->{stderr};

    my $list = _run_karr( $repo, 'list', '--compact' );
    like( $list->{stdout}, qr/^\S+\s+\S+\s+\Q--json\E$/m,
        'the "--json" task is on the board with its literal title' );
    like( $list->{stdout}, qr/\Q--dir makes set-refs unreachable\E/,
        'and so is the option-shaped sentence' );

    # The separator must not become a positional itself: `show -- 1` is a
    # one-positional call, not two, so it must not trip the surplus-args guard.
    my $show = _run_karr( $repo, 'show', '--', '1' );
    is( $show->{exit}, 0, 'karr show -- 1 exits 0' ) or diag $show->{stderr};
    like( $show->{stdout}, qr/^Task #1:/m, 'and shows task 1' );

    # The separator sits downstream of App::karr::Encoding's decode_argv, so an
    # escaped positional is a character string by the time positional_args sees
    # it. Pinned on bytes: a title that is both option-shaped AND non-ASCII must
    # come back single-encoded, not mojibake and not dropped.
    my $utf8_title = "--json \x{c4}rger \x{2014} gr\x{f6}\x{df}er";
    my $u = _run_karr( $repo, 'create', '--', $utf8_title );
    is( $u->{exit}, 0, 'an option-shaped non-ASCII title survives the separator' )
        or diag $u->{stderr};
    like( $u->{stdout}, qr/\Q@{[ encode_utf8($utf8_title) ]}\E/,
        'and is echoed back as single-encoded UTF-8' );
};

# --------------------------------------------------------------- ticket #74

subtest 'get-refs distinguishes an absent ref from an empty one' => sub {
    my $repo = _board_repo('Refs');

    my $missing = _run_karr( $repo, 'get-refs', 'does/not/exist.md' );
    is( $missing->{exit}, 1, 'a ref that does not exist is a runtime failure (1)' );
    is( $missing->{stdout}, '',
        'and emits NOTHING on stdout -- `karr get-refs X > X` must not truncate' );
    like( $missing->{stderr}, qr/not found/i, 'stderr says the ref was not found' );
    unlike( $missing->{stderr}, qr/^Fetched /m,
        'and does not claim to have fetched it' );

    # A ref that exists but carries an empty payload is a success: the point of
    # the fix is telling the two apart, not rejecting empty content.
    my $rc = system( $^X, "-I$ROOT/lib", '-e',
        'use App::karr::Git; App::karr::Git->new(dir => $ARGV[0])'
            . '->write_ref("refs/empty/payload", "") or die "write_ref failed"',
        $repo );
    is( $rc, 0, 'setup: wrote an existing-but-empty helper ref' );

    my $empty = _run_karr( $repo, 'get-refs', 'empty/payload' );
    is( $empty->{exit}, 0, 'an existing ref with an empty payload still exits 0' )
        or diag $empty->{stderr};
    like( $empty->{stderr}, qr/^Fetched /m, 'and reports the fetch' );
};

# --------------------------------------------------------------- ticket #76

subtest 'show --last rejects a non-positive count with the usage exit code' => sub {
    my $repo = _board_repo('Last');
    is( _run_karr( $repo, 'create', '--title', 'Only Task' )->{exit},
        0, 'setup: one task on the board' );

    for my $bad ( 0, -1 ) {
        my $rv = _run_karr( $repo, 'show', '--last', $bad );
        is( $rv->{exit}, 2, "show --last $bad is a usage error (2), not a clamped success" );
        is( $rv->{stdout}, '', "show --last $bad prints no task" );
        like( $rv->{stderr}, qr/--last/, "show --last $bad names the offending option" );
    }

    my $ok = _run_karr( $repo, 'show', '--last', 1 );
    is( $ok->{exit}, 0, 'show --last 1 still works' ) or diag $ok->{stderr};
    like( $ok->{stdout}, qr/^Task #1: Only Task$/m, 'and shows the task' );
};
}

##############################################################################
# t/21-helper-refs.t
{
package P_21_helper_refs;

use strict;
use warnings;
use Test::More;
use lib 't/lib';
use TestGit qw( require_git_c );
require_git_c();
use TestKarr qw( run_karr run_karr_stdin );
use File::Temp qw( tempdir );
use Encode qw( encode_utf8 );

use App::karr::Git;

sub _git_ok {
    my (@cmd) = @_;
    my $rc = system(@cmd);
    is($rc, 0, "@cmd");
}

sub _init_bare_remote {
    my $bare = tempdir( CLEANUP => 1 );
    _git_ok( 'git', 'init', '--bare', $bare );
    return $bare;
}

sub _init_repo {
    my ( $repo, $email, $name ) = @_;
    _git_ok( 'git', 'init', $repo );
    _git_ok( 'git', '-C', $repo, 'config', 'user.email', $email );
    _git_ok( 'git', '-C', $repo, 'config', 'user.name', $name );
    _git_ok( 'git', '-C', $repo, 'commit', '--allow-empty', '-m', 'init' );
}

sub _default_branch {
    my ($repo) = @_;
    my $branch = `git -C '$repo' rev-parse --abbrev-ref HEAD 2>/dev/null`;
    chomp $branch;
    return $branch;
}

# In-process runner (t/lib/TestKarr.pm): same ($cwd, @argv) / ($cwd, $stdin,
# @argv) signatures and { exit, stdout, stderr } return as the open3 helpers
# this file used to carry, dispatched through the shared App::karr::Dispatch
# path. KARR_TEST_SUBPROC=1 restores the old open3 path.
sub _run_karr { return run_karr(@_) }
sub _run_karr_stdin { return run_karr_stdin(@_) }

subtest 'git helper API normalizes refs and blocks protected namespaces' => sub {
    my $repo = tempdir( CLEANUP => 1 );
    _init_repo( $repo, 'test@example.com', 'Test User' );

    my $git = App::karr::Git->new( dir => $repo );

    can_ok( $git, qw( normalize_ref_name validate_helper_ref push_ref pull_ref ) );
    is(
        $git->normalize_ref_name('superpowers/spec/1234.md'),
        'refs/superpowers/spec/1234.md',
        'bare ref is normalized below refs/'
    );
    is(
        $git->normalize_ref_name('refs/superpowers/spec/1234.md'),
        'refs/superpowers/spec/1234.md',
        'full ref remains unchanged'
    );

    ok(
        eval { $git->validate_helper_ref('refs/superpowers/spec/1234.md'); 1 },
        'non-reserved helper ref is accepted'
    ) or diag $@;

    # Ticket #63: only refs/heads/ was covered here, so deleting any other
    # entry from validate_helper_ref's blocklist -- refs/karr/ included, which
    # would let `karr set-refs` overwrite board state -- left the suite green.
    # Every entry gets its own case.
    for my $blocked (
        'refs/heads/main',
        'refs/tags/v1.0',
        'refs/remotes/origin/main',
        'refs/bisect/bad',
        'refs/replace/abc123',
        'refs/karr/tasks/1/data',
        'refs/karr/config',
        'refs/karr-local/tasks/1/lock',
        'refs/karr-local/deleted/tasks/1/data',
        # Ticket #199: the mirror every pull reconciles against, and the
        # parking lot for the local side of a conflict. A hand-written mirror
        # entry does not corrupt a payload -- it makes the next pull decide
        # the wrong one of its four cases and delete or force-push a card.
        'refs/karr-remote/origin/tasks/1/data',
        'refs/karr-conflict/tasks/1/data',
        'refs/stash',
        'refs/stash/mine',
      )
    {
        ok(
            !eval { $git->validate_helper_ref($blocked); 1 },
            "$blocked is rejected"
        );
        like( $@, qr/protected|blocked/i, "$blocked error is descriptive" );
    }

    # The bare form normalizes to the same protected namespace, so it must be
    # rejected too -- the blocklist is checked after normalize_ref_name.
    ok(
        !eval { $git->validate_helper_ref('karr/tasks/1/data'); 1 },
        'the bare form of a protected ref is rejected as well'
    );

    # Not blocked: a name that merely starts with the same letters.
    ok(
        eval { $git->validate_helper_ref('refs/karrots/notes'); 1 },
        'a namespace that only shares a prefix is still allowed'
    ) or diag $@;
};

subtest 'set-refs and get-refs roundtrip over a remote' => sub {
    my $bare = _init_bare_remote();

    my $repo_a = tempdir( CLEANUP => 1 );
    _init_repo( $repo_a, 'a@test.com', 'Agent A' );
    _git_ok( 'git', '-C', $repo_a, 'remote', 'add', 'origin', $bare );
    my $branch = _default_branch($repo_a);
    _git_ok( 'git', '-C', $repo_a, 'push', 'origin', $branch );

    my $repo_b = tempdir( CLEANUP => 1 );
    _git_ok( 'git', 'clone', $bare, $repo_b );
    _git_ok( 'git', '-C', $repo_b, 'config', 'user.email', 'b@test.com' );
    _git_ok( 'git', '-C', $repo_b, 'config', 'user.name', 'Agent B' );

    my $set = _run_karr( $repo_a, 'set-refs', 'superpowers/spec/1234.md', 'hello', 'world' );
    is( $set->{exit}, 0, 'set-refs exits successfully' );
    is( $set->{stdout}, '', 'set-refs keeps payload off stdout' );
    like( $set->{stderr}, qr{refs/superpowers/spec/1234\.md}, 'set-refs reports target ref on stderr' );

    my $get = _run_karr( $repo_b, 'get-refs', 'superpowers/spec/1234.md' );
    is( $get->{exit}, 0, 'get-refs exits successfully' );
    is( $get->{stdout}, "hello world\n", 'get-refs prints payload to stdout' );
    like( $get->{stderr}, qr{refs/superpowers/spec/1234\.md}, 'get-refs reports fetch/read status on stderr' );
};

subtest 'a multi-line payload goes in on stdin and comes back unchanged' => sub {
    # Ticket #195: the only way to hand set-refs a document was to make it one
    # shell argument. Split across arguments -- a heredoc, an unquoted paste --
    # every newline collapsed into a space and the corrupted payload was stored
    # without a word. Arguments still join with a space; a call with none reads
    # stdin, which is the form that was a usage error before and so cannot have
    # changed anyone's meaning.
    my $repo = tempdir( CLEANUP => 1 );
    _init_repo( $repo, 'test@example.com', 'Test User' );

    my $doc = "# Design\n\nFirst paragraph.\n\nZweiter Absatz: \x{e4}\x{f6}\x{fc}.\n";

    my $set = _run_karr_stdin( $repo, encode_utf8($doc), 'set-refs', 'spec/design.md' );
    is( $set->{exit}, 0, 'set-refs takes the payload from stdin' )
        or diag $set->{stderr};

    my $get = _run_karr( $repo, 'get-refs', 'spec/design.md' );
    is( $get->{exit}, 0, 'get-refs reads the ref back' ) or diag $get->{stderr};
    is( $get->{stdout}, encode_utf8($doc),
        'every newline survived, and the payload is not double-encoded' );

    # The shape every existing caller uses is untouched.
    my $args = _run_karr( $repo, 'set-refs', 'spec/words.md', 'draft', 'ready' );
    is( $args->{exit}, 0, 'the argument form still works' ) or diag $args->{stderr};
    is( _run_karr( $repo, 'get-refs', 'spec/words.md' )->{stdout}, "draft ready\n",
        'arguments still join with a single space' );

    # An empty stdin is a mistake, not an empty payload: storing '' for it would
    # report success for a command that received nothing.
    my $empty = _run_karr_stdin( $repo, '', 'set-refs', 'spec/void.md' );
    isnt( $empty->{exit}, 0, 'an empty stdin is refused' );
    like( $empty->{stderr}, qr/stdin/i, 'and the error names stdin' );
    isnt( _run_karr( $repo, 'get-refs', 'spec/void.md' )->{exit},
        0, 'nothing was stored for it' );
};

subtest 'protected namespaces are rejected from the CLI' => sub {
    my $repo = tempdir( CLEANUP => 1 );
    _init_repo( $repo, 'test@example.com', 'Test User' );

    my $rv = _run_karr( $repo, 'set-refs', 'heads/main', 'nope' );
    isnt( $rv->{exit}, 0, 'set-refs fails for protected namespaces' );
    is( $rv->{stdout}, '', 'error path keeps stdout empty' );
    like( $rv->{stderr}, qr/protected|blocked/i, 'stderr explains why the ref is rejected' );

    # Ticket #199: the sync machinery's own namespaces went through. Asserted
    # end to end rather than only on validate_helper_ref, because the damage is
    # done by the ref existing afterwards -- the next pull reads it as "the OID
    # the remote had at the last sync" and reconciles against a lie.
    for my $ref (
        'refs/karr-remote/origin/tasks/1/data',
        'refs/karr-conflict/tasks/1/data',
      )
    {
        my $sync = _run_karr( $repo, 'set-refs', $ref, 'junk' );
        isnt( $sync->{exit}, 0, "set-refs fails for $ref" );
        like( $sync->{stderr}, qr/protected|blocked/i,
            "stderr explains why $ref is rejected" );
        my $exists = `git -C '$repo' rev-parse --verify --quiet $ref`;
        is( $exists, '', "$ref was not created" );
    }
};
}

done_testing;
