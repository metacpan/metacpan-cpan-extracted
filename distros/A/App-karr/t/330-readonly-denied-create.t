#!/usr/bin/env perl
use strict;
use warnings;
use Test::More;
use lib 't/lib';
use Cwd ();
use lib Cwd::abs_path('lib');
use TestGit qw( require_git_c );
# First, so that its exit override is in place before any App::karr module
# compiles.
use TestKarr ();
require_git_c();

# The read-only clone: how a denial is learned, `karr readonly`, and the ways
# out of the state.
#
# One block per former test file (k402), each in a package of its own, with its
# header comment and ticket number. A block leaves %ENV (HOME included) and the
# pending-write count as it found them.

# =========================================================================
# 330-readonly-denied-create.t
# =========================================================================
{
    package K402::T330;
    use Test::More;
    local %ENV = %ENV;
    local $App::karr::Git::WRITES = 0;

SKIP: {
    skip 'running as root or on MSWin32: the bare repository cannot be made read-only', 1 unless can_deny();

use Test::More;
use TestDenied qw( new_scene run run_subproc deny pushes reset_log refs_dump karr_config can_deny lines_matching );
use TestKarr qw( run_karr_stdin );

# Ticket k333, part B/E: the first write against a remote that denies write
# access is taken back and puts the clone into `denied`; every later write is
# refused before it touches anything. All of it through karr's dispatch path and
# the git CLI route, against a bare origin made unwritable with chmod, and
# with a git shim counting `git push` runs.
#
# The first, defining denial is a real bin/karr process; the follow-ups go
# through the in-process runner, which shares its dispatch path (k402).
#
# What a regression would show here: no take-back (the card, the log entry and
# the burned next-id stay in the clone, so the refs differ), no state (the next
# write pushes again instead of being refused), a retry (pushes > 1), or a
# success line above the denial.

my $s      = new_scene( seed => 1 );
my $origin = $s->{origin};
my $clone  = $s->{clone};
my $refs_before = refs_dump($clone);
my $all_before  = refs_dump( $clone, 'refs/karr', 'refs/karr-foundation', 'refs/karr-local' );
cmp_ok length($refs_before), '>', 0, 'the clone has a published board (precondition)';

deny($s);

subtest 'the first create is denied: C1, nothing printed on stdout, nothing left behind' => sub {
    reset_log($s);
    my $r = run_subproc( $s, 'create', 'probe', '--body', 'x' );

    is $r->{exit}, 1, 'exit 1';
    is $r->{stdout}, '', 'no success line: there is no card to announce';
    my $e = $r->{stderr};
    like $e, qr/^karr: write access to the remote 'origin' \(\Q$origin\E\) was denied: this user cannot write the remote repository's files\.$/m,
        'C1 line 1: the remote, its push URL and the reason';
    like $e, qr/^Nothing was changed: this command's change was taken back, and this clone is now read-only for the board\. Run the command again once this clone can write\.$/m,
        'C1 line 2: the change was taken back';
    like $e, qr/^If this clone is only for reading: karr readonly on\.$/m, 'C1 last line: the way out for a reading clone';
    my ( $i1, $i2, $i3 ) = map { index $e, $_ } 'was denied:', 'Nothing was changed', 'If this clone is only for reading';
    ok $i1 >= 0 && $i1 < $i2 && $i2 < $i3, 'in the documented order';
    like $e, qr/karr readonly off/, 'the fix lines say how to lift the state by hand';
    unlike $e, qr/Push retry|Push failed after|Local refs are intact/, 'no retry banner, no old reassurance';
    unlike $e, qr/git push failed: git push failed:/, 'no doubled prefix';
    my @shown = $e =~ /(remote unpack failed)/g;
    is scalar @shown, 1, 'the git error appears once';
    unlike $e, qr/this clone cannot write the board:/, 'and no lasting warning on top of C1, which said it all';
    is pushes($s), 1, 'one push attempt, not three';

    is refs_dump($clone), $refs_before, 'refs/karr* byte-identical to before: card, log and next-id taken back';

    my $c = karr_config($s);
    is $c->{'karr.readonly'}, 'denied', 'git config: karr.readonly = denied';
    is $c->{'karr.readonlypushurl'}, $origin, 'for the push URL that denied it';
    like $c->{'karr.readonlyreason'}, qr/cannot write/, 'with the reason';
    like $c->{'karr.readonlysince'}, qr/^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\dZ$/, 'and the UTC time';
};

subtest 'the card is not on the board' => sub {
    my $r = run( $s, 'list', '--json' );
    is $r->{exit}, 0, 'list works';
    unlike $r->{stdout}, qr/probe/, 'the denied card is gone';
};

subtest 'a second create is refused before it writes (C2) and pushes nothing' => sub {
    reset_log($s);
    my $r = run( $s, 'create', 'probe two' );

    is $r->{exit}, 1, 'exit 1';
    is $r->{stdout}, '', 'no stdout';
    my $e = $r->{stderr};
    like $e, qr/^karr: this clone is read-only for the board: write access to 'origin' \(\Q$origin\E\) was denied on \d{4}-\d\d-\d\dT\S+ \(this user cannot write the remote repository's files\)\. Nothing was changed\.$/m,
        'C2: states the earlier denial, its time and reason, and that nothing was changed';
    like $e, qr/^If this clone is only for reading: karr readonly on\.$/m, 'with the fix lines';
    unlike $e, qr/this clone cannot write the board:/, 'and not the lasting warning on top: it already said it';
    is lines_matching( $e, qr/^karr: / ), 1, 'one karr: line';
    is pushes($s), 0, 'zero pushes';
    is refs_dump($clone), $refs_before, 'refs untouched';
};

subtest 'every writing command is refused the same way' => sub {
    my @cmds = (
        [ 'edit', '1', '-a', 'note' ],
        [ 'move', '1', 'in-progress', '--claim', 'z' ],
        [ 'delete', '1', '--yes' ],
        [ 'archive', '1' ],
        [ 'pick', '--claim', 'z' ],
        [ 'handoff', '1', '--claim', 'z', '--note', 'n' ],
        [ 'unlock', '--all' ],
        [ 'config', 'set', 'board.name', 'x' ],
    );
    for my $cmd (@cmds) {
        reset_log($s);
        my $r = run( $s, @$cmd );
        my $name = join ' ', @$cmd;
        is $r->{exit}, 1, "$name: exit 1";
        like $r->{stderr}, qr/^karr: this clone is read-only for the board: write access to 'origin'/m, "$name: C2";
        is $r->{stdout}, '', "$name: no stdout";
        is pushes($s), 0, "$name: no push";
    }

    # A helper ref is no board write, and is refused at the same door: no
    # push, and no claim of success.
    reset_log($s);
    my $r = run_karr_stdin( $clone, "hello\n", 'set-refs', 'refs/karr-probe/note' );
    is $r->{exit}, 1, 'set-refs: exit 1';
    like $r->{stderr}, qr/^karr: this clone is read-only for the board: write access to 'origin'/m, 'set-refs: C2';
    unlike $r->{stderr}, qr/Stored refs/, 'set-refs: does not claim success';
    is pushes($s), 0, 'set-refs: no push';

    is refs_dump($clone), $refs_before, 'none of them changed a ref';
    is refs_dump( $clone, 'refs/karr', 'refs/karr-foundation', 'refs/karr-local' ), $all_before,
        'nor a lock or tombstone under refs/karr-local';
};

subtest '--local-only is refused too' => sub {
    reset_log($s);
    my $r = run( $s, 'create', 'only here', '--local-only' );
    is $r->{exit}, 1, 'exit 1: a local-only change in this clone could never be published';
    like $r->{stderr}, qr/^karr: this clone is read-only for the board: write access to 'origin'/m, 'C2';
    like $r->{stderr}, qr/Nothing was changed\./, 'nothing was changed';
    is $r->{stdout}, '', 'no stdout';
    is pushes($s), 0, 'no push';
    is refs_dump($clone), $refs_before, 'refs untouched';
};

subtest 'reading keeps working in the read-only clone' => sub {
    my $r = run( $s, 'show', '1' );
    is $r->{exit}, 0, 'show works';
    like $r->{stdout}, qr/seed 1/, 'and shows the card';
    $r = run( $s, 'board' );
    is $r->{exit}, 0, 'board works';
};
}
}

# =========================================================================
# 331-readonly-command.t
# =========================================================================
{
    package K402::T331;
    use Test::More;
    local %ENV = %ENV;
    local $App::karr::Git::WRITES = 0;

use Test::More;
use TestDenied qw( new_scene run deny allow pushes reset_log refs_dump karr_config can_deny lines_matching origin_has_refs );
use JSON::MaybeXS ();

# Ticket k333, parts B/C/E: `karr readonly` in its three states, the lasting
# warning on read commands (C3), and the `on` mode.
#
# What a regression would show: a state the command cannot report or set, a
# warning on stdout (or one that --quiet hides, or one printed twice), a
# `--json` payload that is not the same with and without the state, a usage
# error followed by a warning, or `on` that does not refuse writes / lets a
# read complain.

my $C3_DENIED = qr/^karr: this clone cannot write the board: write access to 'origin' was denied on \d{4}-\d\d-\d\dT\S+\. Fix the access, or 'karr readonly on' if this clone is only for reading\.$/m;
my $json = JSON::MaybeXS->new->canonical;

# -------- off: needs no denying origin, so it runs for root too ----------
my $s = new_scene( seed => 2 );
my $clone = $s->{clone};

subtest 'karr readonly in a clone that may write: off' => sub {
    my $r = run( $s, 'readonly' );
    is $r->{exit}, 0, 'exit 0';
    like $r->{stdout}, qr/^Read-only: off -- this clone writes the board and pushes it to 'origin'/, 'says off';
    is $r->{stderr}, '', 'nothing on STDERR';

    $r = run( $s, 'readonly', '--json' );
    is $r->{exit}, 0, '--json: exit 0';
    my $j = eval { $json->decode( $r->{stdout} ) };
    ok $j, '--json prints one JSON object' or diag $r->{stdout};
    is $j->{mode}, 'off', 'mode off';
    is $r->{stderr}, '', 'nothing on STDERR';
};

my $list_before_json = run( $s, 'list', '--json' );
is $list_before_json->{exit}, 0, 'list --json in the clean clone works';
my $list_before_plain = run( $s, 'list' );

# -------- on ----------
subtest 'karr readonly on: reads are silent, writes are refused with the one line, off pushes again' => sub {
    my $r = run( $s, 'readonly', 'on' );
    is $r->{exit}, 0, 'on: exit 0';
    like $r->{stdout}, qr/^Read-only: on -- set by hand/, 'says on';
    my $since = ( $r->{stdout} =~ /Since:\s+(\S+)/ )[0];
    ok defined $since, 'with a time';

    my $j = $json->decode( run( $s, 'readonly', '--json' )->{stdout} );
    is $j->{mode}, 'on', '--json: mode on';
    ok $j->{applies}, 'and it applies to the push URL of the remote';
    is $j->{push_url}, $s->{origin}, 'which is recorded';

    $r = run( $s, 'readonly', 'on' );
    like $r->{stdout}, qr/Since:\s+\Q$since\E/, 'on again confirms and keeps its time';

    for my $cmd ( [ 'list' ], [ 'list', '--json' ], [ 'show', '1' ], [ 'board' ] ) {
        $r = run( $s, @$cmd );
        is $r->{exit}, 0, "@$cmd: exit 0";
        is $r->{stderr}, '', "@$cmd: silent on STDERR in on mode";
    }

    reset_log($s);
    my $before = refs_dump($clone);
    $r = run( $s, 'create', 'refused' );
    is $r->{exit}, 1, 'create: exit 1';
    is $r->{stderr}, "karr: this clone is read-only for the board (karr readonly on). Nothing was changed.\n",
        'exactly the one line';
    is $r->{stdout}, '', 'no stdout';
    is pushes($s), 0, 'no push';
    is refs_dump($clone), $before, 'nothing written';

    $r = run( $s, 'create', 'refused', '--local-only' );
    is $r->{exit}, 1, '--local-only refused too';
    is $r->{stderr}, "karr: this clone is read-only for the board (karr readonly on). Nothing was changed.\n", 'with the same line';

    $r = run( $s, 'readonly', 'off' );
    is $r->{exit}, 0, 'off: exit 0';
    like $r->{stdout}, qr/no longer read-only/, 'says so';
    is_deeply karr_config($s), {}, 'the git config keys are gone';

    reset_log($s);
    $r = run( $s, 'create', 'after off' );
    is $r->{exit}, 0, 'the next write goes through';
    like $r->{stdout}, qr/^Created task \d+: after off$/m, 'with the plain success line';
    is $r->{stderr}, '', 'and nothing on STDERR';
    is pushes($s), 1, 'it pushed';
    ok origin_has_refs( $s->{origin}, 'refs/karr/tasks/3' ), 'the card is on the remote';
};

# -------- usage errors ----------
subtest 'karr readonly: usage errors exit 2 and print no lasting warning' => sub {
    run( $s, 'readonly', 'on' );    # a state that would warn on a read, were it denied
    for my $argv ( [ 'bogus' ], [ 'on', 'extra' ], [ 'sideways' ] ) {
        my $r = run( $s, 'readonly', @$argv );
        is $r->{exit}, 2, "readonly @$argv: exit 2";
        like $r->{stderr}, qr/Usage error|unknown argument|unexpected extra argument/i, 'says what is wrong';
        unlike $r->{stderr}, qr/changes still not on the remote|cannot write the board/, 'no lasting warning after a usage error';
    }
    run( $s, 'readonly', 'off' );
};

# -------- denied ----------
SKIP: {
    skip 'running as root or on MSWin32: the bare repository cannot be made read-only', 4 unless can_deny();

    my $d = new_scene( seed => 1 );
    my $dclone = $d->{clone};
    my $baseline_json  = run( $d, 'list', '--json' );
    my $baseline_plain = run( $d, 'list' );
    is $baseline_json->{stderr}, '', 'baseline: list is silent before the denial';

    deny($d);
    my $c = run( $d, 'create', 'probe' );
    is $c->{exit}, 1, 'the denial is learned (create refused by the remote)';

    subtest 'karr readonly in denied' => sub {
        my $r = run( $d, 'readonly' );
        is $r->{exit}, 0, 'exit 0';
        like $r->{stdout}, qr/^Read-only: denied -- the remote denied this clone write access/, 'says denied';
        like $r->{stdout}, qr/^  Remote: origin \(\Q$d->{origin}\E\)$/m, 'which remote and push URL';
        like $r->{stdout}, qr/^  Since:  \d{4}-\d\d-\d\dT\S+$/m, 'since when';
        like $r->{stdout}, qr/^  Reason: this user cannot write the remote repository's files$/m, 'why';
        like $r->{stdout}, qr/karr readonly on\./, 'and the way out';

        $r = run( $d, 'readonly', '--json' );
        my $j = eval { $json->decode( $r->{stdout} ) };
        ok $j, '--json parses' or diag $r->{stdout};
        is $j->{mode}, 'denied', 'mode';
        is $j->{push_url}, $d->{origin}, 'push_url';
        is $j->{current_push_url}, $d->{origin}, 'current_push_url';
        ok $j->{applies}, 'applies';
        like $j->{since}, qr/^\d{4}-/, 'since';
        like $j->{reason}, qr/cannot write/, 'reason';
    };

    subtest 'list warns on STDERR (C3), its JSON stdout is unchanged' => sub {
        my $r = run( $d, 'list', '--json' );
        is $r->{exit}, 0, 'exit 0';
        like $r->{stderr}, $C3_DENIED, 'the denied warning on STDERR';
        is lines_matching( $r->{stderr}, qr/this clone cannot write the board/ ), 1, 'printed once';
        my $now  = eval { $json->decode( $r->{stdout} ) };
        my $then = $json->decode( $baseline_json->{stdout} );
        ok $now, 'stdout is still one parseable JSON document' or diag $r->{stdout};
        is_deeply $now, $then, 'and equals the output without the state';
        is $r->{stdout}, $baseline_json->{stdout}, 'byte for byte';

        $r = run( $d, 'list' );
        is $r->{stdout}, $baseline_plain->{stdout}, 'plain list: stdout unchanged too';
        like $r->{stderr}, $C3_DENIED, 'and the warning is on STDERR';

        $r = run( $d, 'list', '--quiet' );
        like $r->{stderr}, $C3_DENIED, '--quiet does not hide it';
        $r = run( $d, 'show', '1' );
        like $r->{stderr}, $C3_DENIED, 'any read command carries it: show';
    };

    subtest 'readonly on in a denied clone: the state becomes on, reads go silent' => sub {
        my $r = run( $d, 'readonly', 'on' );
        is $r->{exit}, 0, 'exit 0';
        like $r->{stdout}, qr/^Read-only: on -- set by hand/, 'now on';
        $r = run( $d, 'list' );
        is $r->{stderr}, '', 'a read in on mode prints no warning';
        $r = run( $d, 'create', 'x' );
        is $r->{stderr}, "karr: this clone is read-only for the board (karr readonly on). Nothing was changed.\n", 'and a write gets the one `on` line';
    };

    subtest 'usage error in a denied clone: no warning after it' => sub {
        run( $d, 'readonly', 'off' );
        run( $d, 'create', 'probe again' );    # learn denied again
        is karr_config($d)->{'karr.readonly'}, 'denied', 'precondition: denied';
        my $r = run( $d, 'readonly', 'bogus' );
        is $r->{exit}, 2, 'exit 2';
        unlike $r->{stderr}, qr/cannot write the board/, 'no denied warning after a usage error';
        $r = run( $d, 'list', '--no-such-option' );
        is $r->{exit}, 2, 'a usage error of another command: exit 2';
        unlike $r->{stderr}, qr/cannot write the board/, 'no denied warning there either';
    };

    subtest 'readonly off in denied: the next write tries to push and learns denied again' => sub {
        my $r = run( $d, 'readonly', 'off' );
        is $r->{exit}, 0, 'off: exit 0';
        like $r->{stdout}, qr/no longer read-only/, 'says so';
        like $r->{stdout}, qr/read-only again/, 'and that a still-denied remote brings it back';
        is_deeply karr_config($d), {}, 'state cleared';
        reset_log($d);
        $r = run( $d, 'create', 'try' );
        is $r->{exit}, 1, 'exit 1';
        like $r->{stderr}, qr/^karr: write access to the remote 'origin' .* was denied: /m, 'C1 again (the push was attempted)';
        is pushes($d), 1, 'one push';
        is karr_config($d)->{'karr.readonly'}, 'denied', 'denied again';
    };

    allow($d);
}
}

# =========================================================================
# 332-readonly-recovery.t
# =========================================================================
{
    package K402::T332;
    use Test::More;
    local %ENV = %ENV;
    local $App::karr::Git::WRITES = 0;

SKIP: {
    skip 'running as root or on MSWin32: the bare repository cannot be made read-only', 1 unless can_deny();

use Test::More;
use TestDenied qw( new_scene run deny allow pushes reset_log refs_dump karr_config can_deny add_mirror origin_has_refs );
use JSON::MaybeXS ();

# Ticket k333, parts B/E: how a read-only clone gets out of the state --
# a changed push URL, a `karr sync` whose push lands, a `karr readonly off` --
# and what `karr sync` does while the state holds.
#
# What a regression would show: a state that outlives a changed push URL (the
# next write refused although it could write), stale keys that are never
# dropped, a sync that cannot clear the state or clears it although the push
# was denied, or an `on` clone that pushes on sync.

my $json = JSON::MaybeXS->new;

subtest 'a changed push URL lifts the state; the next write goes through; the stale keys are dropped after that push' => sub {
    my $s = new_scene();
    my $mirror = add_mirror($s);
    deny($s);

    my $r = run( $s, 'create', 'first try' );
    is $r->{exit}, 1, 'denied';
    is karr_config($s)->{'karr.readonly'}, 'denied', 'state recorded';

    system( 'git', '-C', $s->{clone}, 'remote', 'set-url', '--push', 'origin', $mirror ) == 0 or die;

    $r = run( $s, 'readonly', '--json' );
    my $j = $json->decode( $r->{stdout} );
    ok !$j->{applies}, 'readonly: the recorded state no longer applies';
    is $j->{current_push_url}, $mirror, 'to the new push URL';
    $r = run( $s, 'list' );
    unlike $r->{stderr}, qr/cannot write the board/, 'reads no longer warn';
    is karr_config($s)->{'karr.readonly'}, 'denied', 'the stale keys are still there before the next push';

    reset_log($s);
    $r = run( $s, 'create', 'second try' );
    is $r->{exit}, 0, 'the next write goes through' or diag $r->{stderr};
    like $r->{stdout}, qr/^Created task 1: second try$/m, 'card number 1: the denied attempt did not burn it';
    unlike $r->{stdout}, qr/saved in this clone/, 'and no "not on the remote" note';
    is pushes($s), 1, 'one push';
    ok origin_has_refs( $mirror, 'refs/karr/tasks/1' ), 'the card is on the writable remote';
    is_deeply karr_config($s), {}, 'the stale state is dropped after the push that landed';
    unlike $r->{stderr}, qr/read-only|cannot write the board|not on the remote/, 'nothing to warn about';
};

subtest 'karr sync with the remote writable again: the push lands and clears the state' => sub {
    my $s = new_scene();
    deny($s);
    run( $s, 'create', 'x' );
    is karr_config($s)->{'karr.readonly'}, 'denied', 'denied';

    allow($s);
    reset_log($s);
    my $r = run( $s, 'sync' );
    is $r->{exit}, 0, 'exit 0' or diag $r->{stderr};
    like $r->{stdout} . $r->{stderr}, qr/Write access to 'origin' works again/, 'says the access works again';
    like $r->{stdout} . $r->{stderr}, qr/Pushing refs\/karr\/ to remote/, "the sync did push (or probe): the state is not cleared without asking the remote";
    is_deeply karr_config($s), {}, 'the state is cleared';

    $r = run( $s, 'create', 'after sync' );
    is $r->{exit}, 0, 'a write is accepted again';
    like $r->{stdout}, qr/^Created task 1: after sync$/m, 'with number 1';
    ok origin_has_refs( $s->{origin}, 'refs/karr/tasks/1' ), 'and lands on the remote';
};

subtest 'karr sync while still denied: pushes, is denied, the state stays' => sub {
    my $s = new_scene();
    deny($s);
    run( $s, 'create', 'x' );
    my $state = karr_config($s);
    is $state->{'karr.readonly'}, 'denied', 'denied';

    reset_log($s);
    my $before = refs_dump( $s->{clone} );
    my $r = run( $s, 'sync' );
    is $r->{exit}, 1, 'exit 1';
    like $r->{stdout} . $r->{stderr}, qr/Pushing refs\/karr\/ to remote/, "sync is the explicit retry: it did push";
    like $r->{stderr}, qr/^karr: write access to the remote 'origin' \(\Q$s->{origin}\E\) was denied: /m, 'says denied';
    like $r->{stderr}, qr/Nothing was published: this clone stays read-only for the board\./, 'and that the state stays';
    unlike $r->{stdout} . $r->{stderr}, qr/works again/, 'not the recovery line';
    is_deeply karr_config($s), $state, 'the state is exactly as it was, time included';
    is refs_dump( $s->{clone} ), $before, 'no ref changed';
};

subtest 'karr readonly off with the remote writable: the next write pushes and stays off' => sub {
    my $s = new_scene();
    deny($s);
    run( $s, 'create', 'x' );
    allow($s);

    is run( $s, 'readonly', 'off' )->{exit}, 0, 'off';
    reset_log($s);
    my $r = run( $s, 'create', 'y' );
    is $r->{exit}, 0, 'the write goes through';
    is pushes($s), 1, 'pushing again';
    is_deeply karr_config($s), {}, 'and no state comes back';
};

subtest 'karr sync in `on`: pulls only and says the push was skipped' => sub {
    my $s = new_scene();
    run( $s, 'create', 'unpublished', '--local-only' );
    ok !origin_has_refs( $s->{origin}, 'refs/karr/tasks/1' ), 'precondition: a card only in this clone';
    run( $s, 'readonly', 'on' );

    reset_log($s);
    my $r = run( $s, 'sync' );
    is $r->{exit}, 0, 'exit 0';
    like $r->{stdout} . $r->{stderr}, qr/Push skipped: this clone is read-only for the board \(karr readonly on\)\./, 'one line saying the push was skipped';
    is pushes($s), 0, 'no push was attempted';
    ok !origin_has_refs( $s->{origin}, 'refs/karr/tasks/1' ), 'the card is still not on the remote';
    is karr_config($s)->{'karr.readonly'}, 'on', 'the state stays on';
};
}
}

# =========================================================================
# 344-unlock-denied.t
# =========================================================================
{
    package K402::T344;
    use Test::More;
    local %ENV = %ENV;
    local $App::karr::Git::WRITES = 0;

SKIP: {
    skip 'running as root or on MSWin32: the bare repository cannot be made read-only', 1 unless can_deny();

use Test::More;
use TestDenied qw( new_scene run deny allow refs_dump karr_config can_deny );
use App::karr::Git;
use App::karr::Lock;

# Ticket k340 (follow-up of k333): on a denied push, `karr unlock` must not
# let the user believe the lock is still there. A lock under refs/karr-local/
# is this clone's own and never published: a denied push has nothing to do
# with it, it stays broken. The output (stdout + stderr, what the user sees)
# must name every lock that is gone afterwards as broken, and must never say
# "Nothing was changed" while a current-layout lock was in fact broken. A
# pre-#93 lock inside refs/karr/* is journaled and restored by the take-back;
# that one may be covered by "Nothing was changed" and must not be called
# broken. Exit stays 1 (ADR 0002).

sub lock_ref { "refs/karr-local/tasks/$_[0]/lock" }
sub has_ref  { my ( $s, $ref ) = @_; return scalar length `git -C '$s->{clone}' for-each-ref $ref` }
sub seen     { my ($r) = @_; return $r->{stdout} . $r->{stderr} }

# unlock itself writes nothing a push would carry (no activity log entry), so
# an unlock alone never reaches the remote. A denial needs something
# unpublished in the clone for the push to have a reason to run.
sub pending { my ($s) = @_; run( $s, 'create', 'pending', '--local-only' )->{exit} == 0 or die 'local create failed' }

sub git_of { App::karr::Git->new( dir => $_[0]{clone} ) }

# A scene with N cards, each holding a current-layout lock, then denied.
sub locked_scene {
    my ($n) = @_;
    my $s  = new_scene( seed => $n );
    my $lk = App::karr::Lock->new( git => git_of($s), ttl => 3600 );
    $lk->acquire( $_, 'a@karr.test' ) for 1 .. $n;
    ok has_ref( $s, lock_ref($_) ), "precondition: lock on task $_ exists" for 1 .. $n;
    pending($s);
    deny($s);
    return $s;
}

subtest 'karr unlock ID: the broken lock is named, nothing claims it untouched' => sub {
    my $s = locked_scene(2);
    my $log_before = refs_dump( $s->{clone}, 'refs/karr/log' );

    my $r = run( $s, 'unlock', '1' );
    is $r->{exit}, 1, 'exit 1 (ADR 0002)';
    like $r->{stderr}, qr/was denied/, 'the denial is reported';
    my $all = seen($r);
    like   $all, qr/brok/i,              'the output says broken/broke';
    like   $all, qr/lock on task 1\b/i,  'and names the lock on task 1';
    unlike $all, qr/Nothing was changed/, 'and never says "Nothing was changed"';

    ok !has_ref( $s, lock_ref(1) ), 'the lock is really gone (not restored)';
    ok  has_ref( $s, lock_ref(2) ), 'the other lock is untouched';
    is refs_dump( $s->{clone}, 'refs/karr/log' ), $log_before, 'no log entry left behind';
    is karr_config($s)->{'karr.readonly'}, 'denied', 'the clone is now read-only';

    my $r2 = run( $s, 'unlock', '2' );
    is $r2->{exit}, 1, 'second unlock refused';
    like $r2->{stderr}, qr/this clone is read-only for the board/, 'at the read-only door';
    ok has_ref( $s, lock_ref(2) ), 'lock 2 survived the refused unlock';

    my $rep = run( $s, 'unlock' );
    is $rep->{exit}, 0, 'the report still works read-only';
    unlike $rep->{stdout}, qr/Task\s+1\s+held/, 'report: no lock on task 1';
    like   $rep->{stdout}, qr/Task\s+2\s+held/, 'report: task 2 still locked';
    allow($s);
};

subtest 'karr unlock --all: both broken locks are named' => sub {
    my $s = locked_scene(2);
    my $r = run( $s, 'unlock', '--all' );
    is $r->{exit}, 1, 'exit 1';
    like $r->{stderr}, qr/was denied/, 'the denial is reported';
    my $all = seen($r);
    like   $all, qr/brok/i,              'the output says broken/broke';
    like   $all, qr/lock on task $_\b/i, "and names the lock on task $_" for 1, 2;
    unlike $all, qr/Nothing was changed/, 'and never says "Nothing was changed"';
    ok !has_ref( $s, lock_ref($_) ), "lock $_ is gone" for 1, 2;
    is karr_config($s)->{'karr.readonly'}, 'denied', 'the clone is now read-only';
    allow($s);
};

subtest 'nothing unpublished: unlock never pushes, so there is no denial (current behaviour)' => sub {
    my $s = new_scene( seed => 1 );
    App::karr::Lock->new( git => git_of($s), ttl => 3600 )->acquire( 1, 'a@karr.test' );
    deny($s);
    my $r = run( $s, 'unlock', '1' );
    is $r->{exit}, 0, 'exit 0: nothing to publish, nothing denied';
    like $r->{stdout}, qr/Broke lock on task 1/, 'the lock is reported broken';
    ok !has_ref( $s, lock_ref(1) ), 'and it is gone';
    ok !defined karr_config($s)->{'karr.readonly'}, 'the clone is not read-only';
    allow($s);
};

subtest 'a pre-#93 lock alone: restored by the take-back, never called broken' => sub {
    my $s   = new_scene( seed => 1 );
    my $git = git_of($s);
    my $leg = App::karr::Lock->new( git => $git )->legacy_ref_name(1);
    $git->write_ref( $leg, "a\@karr.test\n2026-11-21T00:00:00Z\n" );
    pending($s);
    deny($s);
    my $r = run( $s, 'unlock', '1' );
    is $r->{exit}, 1, 'exit 1';
    like $r->{stderr}, qr/was denied/, 'the denial is reported';
    ok has_ref( $s, $leg ), 'the legacy lock is back (its deletion was taken back)';
    unlike seen($r), qr/brok/i, 'so the output does not call it broken';
    is karr_config($s)->{'karr.readonly'}, 'denied', 'the clone is now read-only';
    allow($s);
};

subtest 'both kinds on one card: whatever is gone is named broken, whatever is back is not' => sub {
    my $s   = new_scene( seed => 1 );
    my $git = git_of($s);
    my $lk  = App::karr::Lock->new( git => $git, ttl => 3600 );
    my $leg = $lk->legacy_ref_name(1);
    $lk->acquire( 1, 'a@karr.test' );
    $git->write_ref( $leg, "a\@karr.test\n2026-11-21T00:00:00Z\n" );
    pending($s);
    deny($s);
    my $r   = run( $s, 'unlock', '1' );
    my $all = seen($r);
    diag "mixed lock: exit=$r->{exit} current="
        . ( has_ref( $s, lock_ref(1) ) ? 'BACK' : 'GONE' )
        . ' legacy=' . ( has_ref( $s, $leg ) ? 'BACK' : 'GONE' ) . "\n$all";
    is $r->{exit}, 1, 'exit 1';
    ok !has_ref( $s, lock_ref(1) ), 'the current-layout lock is gone (never restored)';
    like   $all, qr/brok/i,              'so the output says broken';
    like   $all, qr/lock on task 1\b/i,  'and names the lock on task 1';
    unlike $all, qr/Nothing was changed/, 'and does not say "Nothing was changed"';
    allow($s);
};
}
}

done_testing;
