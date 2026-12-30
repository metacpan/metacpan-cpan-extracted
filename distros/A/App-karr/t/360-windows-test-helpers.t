#!/usr/bin/env perl
use strict;
use warnings;
use Test::More;
use File::Temp qw( tempdir );
use Path::Tiny qw( path );
use lib 't/lib';
use TestShell ();

# k358: the helpers under t/lib found git with `split /:/, $PATH` and `-x
# "$_/git"` and wrote a #!/bin/sh stand-in, so on MSWin32 (`;` separator,
# git.exe) they died with "no git binary on PATH". The lookup and the stand-in
# now follow the platform, and the Windows forms are checked here from a
# machine that is not Windows by handing them the Windows PATH and OS name.

subtest 'find_exe on a Windows PATH' => sub {
    my $d1 = tempdir( CLEANUP => 1 );
    my $d2 = tempdir( CLEANUP => 1 );
    path("$d2/git.exe")->spew('MZ');    # no exec bit: Windows has none
    chmod 0644, "$d2/git.exe";
    my $path = join ';', 'C:\\no\\such\\dir', $d1, $d2;
    is( TestShell::find_exe( 'git', $path, 'MSWin32' ), "$d2/git.exe",
        'the `;`-separated PATH is split and git.exe found' );
    is( TestShell::find_exe( 'git', "$d1;C:\\no", 'MSWin32' ), undef,
        'none of the entries has it: undef' );
};

subtest 'find_exe on a POSIX PATH' => sub {
    plan skip_all => '-x is false for a file without .exe/.cmd/.bat on MSWin32: the POSIX lookup cannot be simulated there'
        if $^O eq 'MSWin32';
    my $d = tempdir( CLEANUP => 1 );
    path("$d/git")->spew('#!/bin/sh');
    chmod 0644, "$d/git";
    is( TestShell::find_exe( 'git', "/no/such:$d", 'linux' ), undef, 'not executable: not found' );
    chmod 0755, "$d/git";
    is( TestShell::find_exe( 'git', "/no/such:$d", 'linux' ), "$d/git", 'executable: found, `:` splits' );
};

# The test files read a command's stdout through capture(), which on
# MSWin32 before perl 5.22 goes through a file instead of a list-form pipe.
# Both ways have to behave alike, so both run here.
subtest 'capture: stdout, exit status and arguments as given' => sub {
    my $dir  = path( tempdir( CLEANUP => 1 ) );
    my $code = $dir->child('echo.pl');
    $code->spew_raw(<<'PERL');
binmode STDOUT;
print map {"<$_>\r\n"} @ARGV;
exit 3;
PERL
    my @args = ( 'a b', 'say "x"', '%(refname) %(objectname)', 'x&y|z' );
    my $want = join '', map {"<$_>\n"} @args;

    for my $by_file ( 0, 1 ) {
        # The real pipe is what an old MSWin32 perl lacks.
        next if !$by_file && $TestShell::PIPE_BY_FILE;
        local $TestShell::PIPE_BY_FILE = $by_file;
        my $how = $by_file ? 'through a file' : 'through a pipe';
        $? = 0;
        ( my $raw = $want ) =~ s/\n/\r\n/g;
        is( TestShell::capture_raw( $^X, "$code", @args ), $raw, "$how: the octets" );
        is( $?, 3 << 8, "$how: the exit status" );
        my $text = TestShell::capture( $^X, "$code", @args );
        is( $text, $^O eq 'MSWin32' ? $want : $raw, "$how: the platform's line ends" );
        is( TestShell::capture( $^X, '-e', 'print 1' ), '1', "$how: a later call starts clean" );
    }
};

# Before the subtests that load TestDenied, after which every child perl also
# loads the sandbox guard.
subtest 'capture_stdout, in memory and through a file' => sub {
    require TestCapture;
    for my $how ( 'memory', 'file' ) {
        my $f = $how eq 'file';
        TestCapture::capture_stdout( sub { print "hello\n"; system( $^X, '-e', 'print qq(child\n)' ) }, \my $out, $f );
        like( $out, qr/\Ahello\n/, "$how: what the code printed is captured" );
        eval { TestCapture::capture_stdout( sub { print "x"; die "boom\n" }, \my $o2, $f ) };
        is( $@, "boom\n", "$how: a death is rethrown" );
    }
};

# k361: pushes are counted from git's own GIT_TRACE file, not from a git shim on
# PATH, which Perl's Win32 spawn never starts. The trace lines are what git
# prints on every platform; Windows writes them with CRLF.
subtest 'counting pushes from a GIT_TRACE file' => sub {
    require TestDenied;
    my $dir = path( tempdir( CLEANUP => 1 ) );
    my $log = $dir->child('calls.log');
    is( TestDenied::pushes_in($log), 0, 'no file: no pushes' );
    my @trace = (
        '12:00:00.100000 git.c:479               trace: built-in: git push --porcelain origin HEAD:refs/x',
        '12:00:00.200000 run-command.c:666       trace: run_command: unset GIT_PREFIX; \'git-receive-pack \'\'/o.git\'\'\'',
        '12:00:00.300000 git.c:479               trace: built-in: git receive-pack /o.git',
        '12:00:00.400000 git.c:479               trace: built-in: git push --dry-run origin HEAD:refs/y',
        '12:00:00.500000 git.c:479               trace: built-in: git remote set-url --push origin push',
        '12:00:00.600000 git.c:479               trace: built-in: git push',
        '12:00:00.700000 git.c:479               trace: built-in: git pushy',
    );
    $log->spew_raw( join "\r\n", @trace, '' );
    is( TestDenied::pushes_in($log), 3, 'the git push commands, with CRLF line ends, and nothing else' );
    $log->spew_raw( join "\n", @trace, '' );
    is( TestDenied::pushes_in($log), 3, 'and with LF' );

    # git before the trace format change (2.11, 2.1) quotes every argument.
    my @old = (
        "12:00:00.100000 git.c:348               trace: built-in: git 'push' '--porcelain' 'origin' 'x'",
        "12:00:00.200000 git.c:348               trace: built-in: git 'receive-pack' '/o.git'",
        "12:00:00.300000 git.c:348               trace: built-in: git 'push'",
        "12:00:00.400000 git.c:348               trace: built-in: git 'pushy'",
    );
    $log->spew_raw( join "\n", @old, '' );
    is( TestDenied::pushes_in($log), 2, 'the quoted form of older git counts too' );
};

subtest 'a real push is seen by the trace' => sub {
    require TestDenied;
    my $git = TestShell::find_exe('git') or plan skip_all => 'no git on PATH';
    require TestGit;
    plan skip_all => q{git older than 2.4} unless TestGit::git_at_least( 2, 4 );
    my $dir = path( tempdir( CLEANUP => 1 ) );
    my $log = $dir->child('calls.log');
    local $ENV{GIT_TRACE} = $log->stringify;
    system( 'git', 'init', '-q', '--bare', "$dir/o.git" ) == 0 or die;
    system( 'git', 'init', '-q', "$dir/c" ) == 0 or die;
    system( 'git', '-C', "$dir/c", '-c', 'user.name=a', '-c', 'user.email=a@b', 'commit', '-q', '--allow-empty', '-m', 'x' ) == 0 or die;
    system( 'git', '-C', "$dir/c", 'push', '-q', "$dir/o.git", 'HEAD:refs/heads/x' ) == 0 or die;
    is( TestDenied::pushes_in($log), 1, 'one push, though -C comes before it' );
};

done_testing;
