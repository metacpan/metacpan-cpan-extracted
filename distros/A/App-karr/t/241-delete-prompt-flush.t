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
# t/241-delete-prompt-flush.t
{
package P_241_delete_prompt_flush;

use strict;
use warnings;
use Test::More;
use lib 't/lib';
use TestGit qw( require_git_c );
require_git_c();
use File::Temp qw( tempdir );
use Cwd qw( abs_path getcwd );
use IPC::Open3 qw( open3 );
use Symbol qw( gensym );

use App::karr::Git;
use App::karr::BoardStore;
use App::karr::Task;

# Ticket #241: `karr delete` printed its confirmation with printf and no
# trailing newline, then blocked on <STDIN> without flushing. The question was
# therefore still sitting in karr's own buffer while the command was already
# waiting for the answer to it.
#
# What this test pins is exactly that: the question has reached the other end
# of the pipe *before* karr blocks on stdin. Everything a human notices --
# hanging cursor, typing blind, the answer echoing above the question -- is a
# consequence of that one property, and it is the only part of the story that
# can be observed without a terminal.
#
# Why not the pseudo-terminal the ticket was found on:
#
#   * Nothing in this suite allocates one today, IO::Pty is not a dependency,
#     and script(1) takes its arguments differently on util-linux and on BSD.
#     A test that hangs or fails on somebody else's machine would be worse than
#     no test.
#
#   * The pty transcript in the ticket does not actually prove the bug. There
#     the answer was piped in before karr had started, so the tty line
#     discipline echoed it at once; with the answer typed a second later, even
#     the unfixed karr printed the question first. PerlIO flushes line-buffered
#     handles when a read is attempted on a tty (PerlIOBuf_fill calls
#     PerlIOBase_flush_linebuf), so on a terminal something else was already
#     doing the flush by accident.
#
# That courtesy flush is what makes the pipe below the honest reproduction
# rather than a weaker stand-in: it only happens when stdin is a terminal. Feed
# the answers from anywhere else -- a pipe, a file, a harness -- and nothing
# pushes the question out, so it appears only when the next newline or the
# process exit forces it, which is after karr has acted on the answer. The
# explicit flush also stops the interactive case from depending on a PerlIO
# implementation detail that nothing promises.
#
# This test used to fail without the flush: the select() below then timed out,
# because the handle on a pipe is block buffered and not one byte arrived until
# karr exited. That stayed true when #248 moved the question from stdout to
# stderr -- counter-intuitive as it looks, since a bare STDERR is unbuffered,
# but karr's was not bare: App::karr::Encoding puts an :encoding(UTF-8) layer on
# it, and that layer buffers.
#
# Ticket #249 then turned autoflush on for both handles in that same function,
# because the buffering was reordering karr's warnings against its results in a
# combined stream (the t/249-combined-output-order.t block below). So the question now reaches
# the pipe with or without Delete's own STDERR->flush, and this file no longer
# fails if that line is deleted -- it fails if the autoflush and the flush both
# go. What it pins is unchanged and is the part a user notices: the question is
# out on the wire before karr blocks on the answer, whoever put it there.

my $ROOT = abs_path('.');
my $BIN  = "$ROOT/bin/karr";

# How long to wait for the question. Only a run where nothing pushed the
# question out pays it -- when something did, the prompt arrives as soon as karr
# gets there.
my $DEADLINE = 20;

# A fresh isolated temp repo, never the developer's real board.
sub _build_board {
    my $repo = tempdir( CLEANUP => 1 );
    system( 'git', 'init', '-q', $repo ) == 0 or die 'git init';
    system( 'git', '-C', $repo, 'config', 'user.email', 'test@example.com' ) == 0
        or die 'git config';
    system( 'git', '-C', $repo, 'config', 'user.name', 'Test User' ) == 0
        or die 'git config';

    my $old = getcwd();
    chdir $repo or die "chdir $repo: $!";
    my $rc = system( $^X, "-I$ROOT/lib", $BIN, 'init', '--name', 'Prompt Board' );
    chdir $old or die "chdir $old: $!";
    die 'karr init failed' if $rc;

    my $git = App::karr::Git->new( dir => $repo );
    App::karr::BoardStore->new( git => $git )
        ->save_task( App::karr::Task->new( id => 1, title => 'Doomed', status => 'todo' ) );

    return $repo;
}

# k402: the board is built once per distinct argument list and copied for
# every later caller; no test sees the template itself. MSWin32 has no cp and
# builds every board afresh.
my %TEMPLATE_BOARD;

sub _board {
    return _build_board(@_) if $^O eq 'MSWin32';
    my $from = $TEMPLATE_BOARD{ join( "\0", @_ ) } //= _build_board(@_);
    require File::Temp;
    my $copy = File::Temp::tempdir( CLEANUP => 1 );
    system( 'cp', '-Rp', "$from/.", $copy ) == 0 or die "copy the board template: $from";
    return ref $from ? path($copy) : $copy;
}

subtest 'the question arrives before karr waits for the answer' => sub {
    my $repo = _board();

    my $old = getcwd();
    chdir $repo or die "chdir $repo: $!";
    my $err = gensym;
    my $pid = open3( my $in, my $out, $err,
        $^X, "-I$ROOT/lib", $BIN, 'delete', '1' );
    chdir $old or die "chdir $old: $!";

    # Deliberately nothing written to $in yet, and $in stays open: karr is left
    # blocking on a read that will not complete, which is the moment the
    # operator is looking at a cursor.
    #
    # Watched on stderr, not stdout: ticket #248 moved the question to the
    # channel a question belongs on, so that stdout carries only the outcome and
    # stays decodable under --json. The property this subtest pins is unchanged
    # by that, and unchanged again by #249's autoflush: the question is out on
    # the wire before karr blocks, whether Delete's own flush put it there or
    # the autoflush App::karr::Encoding sets beside the :encoding(UTF-8) layer.
    my $prompt   = '';
    my $deadline = time + $DEADLINE;
    while ( time < $deadline ) {
        my $rin = '';
        vec( $rin, fileno($err), 1 ) = 1;
        # select() answers for sockets only on MSWin32, and t/lib/TestShell.pm
        # puts a file behind $err there: poll it, and read "nothing yet" as
        # just that rather than as the end (k328).
        my $win   = $^O eq 'MSWin32';
        my $ready = $win ? select( undef, undef, undef, 0.2 ) + 1
                          : select( my $rout = $rin, undef, undef, 1 );
        next unless defined $ready && $ready > 0;
        my $chunk = '';
        my $read  = sysread( $err, $chunk, 4096 );
        next if $win && !$read;
        last unless $read;    # child died or closed stderr
        $prompt .= $chunk;
        last if $prompt =~ /\[y\/N\]/;
    }

    like( $prompt, qr/Delete task 1: Doomed\? \[y\/N\] /,
        'the whole question is out on the wire while karr is still waiting' );

    # Answer it, so the child always finishes and this file never hangs -- also
    # on a karr that leaves the question in a buffer, where the loop above ran
    # out of time.
    print {$in} "n\n";
    close $in;

    my $stdout = do { local $/; <$out> };
    my $rest   = do { local $/; <$err> };
    waitpid( $pid, 0 );
    my $exit = $? >> 8;

    $stdout = '' unless defined $stdout;
    $rest   = '' unless defined $rest;

    is( $exit, 0, 'answering no is an answer, not a failure' )
        or diag $prompt . $rest;
    like( $prompt . $rest . $stdout, qr/Skipped task 1: Doomed/,
        'and the exchange still reads as one conversation from end to end' );
    like( $stdout, qr/Skipped task 1: Doomed/,
        'with the outcome on stdout, where a caller reads results (#248)' );
    unlike( $stdout, qr/\[y\/N\]/,
        'and the question on stderr, where a caller reads dialogue (#248)' );
};
}

##############################################################################
# t/249-combined-output-order.t
{
package P_249_combined_output_order;

use strict;
use warnings;
use Test::More;
use lib 't/lib';
use TestGit qw( require_git_c );
require_git_c();
use File::Temp qw( tempdir );
use Cwd qw( abs_path getcwd );
use POSIX ();

use App::karr::Git;
use App::karr::BoardStore;
use App::karr::Task;

# Ticket #249: karr's warnings arrived after the results they were about.
#
#   karr delete 1 --yes 2>&1
#   -> Deleted task 1: Doomed
#      Warning: task 2 (Dependent) depends on task 1, which is being deleted
#
# The warning is printed before the delete and before the outcome line, so the
# order above is not the code's -- it is the buffering. App::karr::Encoding puts
# an :encoding(UTF-8) layer on STDERR, and that layer takes away the unbuffered
# default a bare STDERR has, so both handles ended up flushing at exit, STDOUT
# first. Everything karr wrote to STDERR therefore landed under everything it
# wrote to STDOUT, whatever order the code used.
#
# Why both streams go into ONE pipe here: with two pipes each stream is ordered
# within itself and the defect is invisible, so a test that read them separately
# could not fail. The bug is a property of the merged stream and of nothing
# else -- which is also why it never showed on a terminal (STDOUT is line
# buffered there and STDERR unbuffered, so the order came out right by itself)
# and only ever hit `2>&1`, a pipeline, or an agent harness reading combined
# output.
#
# Two subtests, and the second is not padding. The fix is autoflush on both
# handles in App::karr::Encoding::enable_std_utf8; autoflushing only STDERR --
# the obvious reading of "STDERR lost its unbuffered default" -- passes the
# first subtest and fails the second, because it does not restore the order, it
# reverses it: `karr move` prints its outcome first and warns afterwards, and
# with only STDERR flushed eagerly that warning overtakes the outcome it
# follows.

my $ROOT = abs_path('.');
my $BIN  = "$ROOT/bin/karr";

# A fresh isolated temp repo, never the developer's real board.
sub _build_board {
    my $repo = tempdir( CLEANUP => 1 );
    system( 'git', 'init', '-q', $repo ) == 0 or die 'git init';
    system( 'git', '-C', $repo, 'config', 'user.email', 'test@example.com' ) == 0
        or die 'git config';
    system( 'git', '-C', $repo, 'config', 'user.name', 'Test User' ) == 0
        or die 'git config';

    my $old = getcwd();
    chdir $repo or die "chdir $repo: $!";
    my $rc = system( $^X, "-I$ROOT/lib", $BIN, 'init', '--name', 'Order Board' );
    chdir $old or die "chdir $old: $!";
    die 'karr init failed' if $rc;

    my $store = App::karr::BoardStore->new( git => App::karr::Git->new( dir => $repo ) );
    $store->save_task(
        App::karr::Task->new( id => 1, title => 'Doomed', status => 'backlog' ) );
    $store->save_task(
        App::karr::Task->new( id => 2, title => 'Dependent', status => 'backlog',
            depends_on => [1] ) );

    return $repo;
}

# k402: the board is built once per distinct argument list and copied for
# every later caller; no test sees the template itself. MSWin32 has no cp and
# builds every board afresh.
my %TEMPLATE_BOARD;

sub _board {
    return _build_board(@_) if $^O eq 'MSWin32';
    my $from = $TEMPLATE_BOARD{ join( "\0", @_ ) } //= _build_board(@_);
    require File::Temp;
    my $copy = File::Temp::tempdir( CLEANUP => 1 );
    system( 'cp', '-Rp', "$from/.", $copy ) == 0 or die "copy the board template: $from";
    return ref $from ? path($copy) : $copy;
}

# Run karr with stdout and stderr on the same pipe -- the fork/dup shape a shell
# builds for `2>&1 |`, without a shell to quote for. Returns the merged output.
sub _combined {
    my ( $repo, @args ) = @_;

    # No fork to dup the handles in on MSWin32: open3 with no handle for stderr
    # puts both streams on the one pipe just the same (k328).
    if ( $^O eq 'MSWin32' ) {
        require IPC::Open3;
        my $old = getcwd();
        chdir $repo or die "chdir $repo: $!";
        my $pid = IPC::Open3::open3( my $in, my $both, undef,
            $^X, "-I$ROOT/lib", $BIN, @args );
        chdir $old or die "chdir $old: $!";
        my $out = do { local $/; <$both> };
        waitpid( $pid, 0 );
        return defined $out ? $out : '';
    }

    pipe( my $reader, my $writer ) or die "pipe: $!";

    my $pid = fork;
    die "fork: $!" unless defined $pid;
    unless ($pid) {
        # child
        close $reader;
        chdir $repo or POSIX::_exit(127);
        open( STDOUT, '>&', $writer )   or POSIX::_exit(127);
        open( STDERR, '>&', \*STDOUT )  or POSIX::_exit(127);
        { no warnings 'exec'; exec( $^X, "-I$ROOT/lib", $BIN, @args ); }
        # _exit, not exit: an exec that failed must not run this file's END
        # blocks a second time and print a second test plan.
        POSIX::_exit(127);
    }

    close $writer;
    my $out = do { local $/; <$reader> };
    close $reader;
    waitpid( $pid, 0 );

    return defined $out ? $out : '';
}

# Both lines are there and $first stands above $second in the merged stream.
sub _reads_in_order {
    my ( $out, $first, $second, $name ) = @_;

    my $at_first  = $out =~ /$first/  ? $-[0] : -1;
    my $at_second = $out =~ /$second/ ? $-[0] : -1;

    cmp_ok( $at_first,  '>=', 0, "$name: the first line is in the output" )
        or diag "combined output was:\n$out";
    cmp_ok( $at_second, '>=', 0, "$name: the second line is in the output" )
        or diag "combined output was:\n$out";
    return if $at_first < 0 || $at_second < 0;

    cmp_ok( $at_first, '<', $at_second, $name )
        or diag "combined output was:\n$out";
    return;
}

subtest 'the warning stands above the deletion it warns about' => sub {
    my $repo = _board();
    my $out  = _combined( $repo, 'delete', '1', '--yes' );

    _reads_in_order(
        $out,
        qr/Warning: task 2 \(Dependent\) depends on task 1, which is being deleted/,
        qr/Deleted task 1: Doomed/,
        'the dependency warning arrives before the outcome it should have preceded',
    );
};

subtest 'and a command that warns afterwards still reads that way' => sub {
    my $repo = _board();
    my $out  = _combined( $repo, 'move', '2', 'in-progress', '--claim', 'order-test' );

    # The mirror image of the subtest above, and the reason the fix flushes both
    # handles: here the outcome is printed first and the warning follows it.
    _reads_in_order(
        $out,
        qr/Moved task 2: backlog -> in-progress/,
        qr/Warning: task 2 depends on task 1, which is still backlog/,
        'the outcome still arrives before the warning that follows it in the code',
    );
};
}

done_testing;
