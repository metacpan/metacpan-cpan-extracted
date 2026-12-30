package TestKarr;
use strict;
use warnings;
use TestEnv; # k288: scrub KARR_CLAIM before any dispatch() call below runs

# k336: make every relative @INC entry absolute now, before any chdir. A
# relative `lib` (perl -Ilib, prove -Ilib) would otherwise resolve against the
# repository run_karr chdirs into; a command class MooX::Cmd loads lazily then
# misses the tree under test and falls through to an installed App::karr, so
# the test runs old code without a sign. Order is kept, code-ref hooks left
# alone. Runs before the Dispatch `use` below, which compiles App::karr.
BEGIN {
    require File::Spec;
    @INC = map {
        ref $_ || File::Spec->file_name_is_absolute($_) ? $_ : File::Spec->rel2abs($_)
    } @INC;
}

# In-process karr runner: dispatch the command classes many times in one
# interpreter instead of paying ~0.3s of Perl startup per `karr` subprocess.
# It goes through the SAME dispatch path as bin/karr -- App::karr::Dispatch --
# so there are no two copies to drift, and captures stdout/stderr/exit
# byte-identically to the open3 runner the test files used to carry inline.
#
# Drop-in for the per-file `_run_karr($cwd, @argv)` helper: same signature, same
# { exit, stdout, stderr } return. run_karr_stdin adds the stdin-fed variant for
# the commands that read a payload (restore, set-refs, delete's confirmation).
#
# A call that genuinely needs a fresh interpreter -- a PERL5OPT monkeypatch, a
# race against a second process, END blocks or process exit, the program name,
# environment read at load time -- uses run_karr_subproc, which starts bin/karr
# whatever the setting, so one file can mix both (k402).
#
# KARR_TEST_SUBPROC=1 forces every run_karr / run_karr_stdin call through that
# subprocess path as well -- the safety net. It is read at load time.

use Cwd qw( getcwd abs_path );
use Scalar::Util qw( blessed );
use Exporter qw( import );

our @EXPORT_OK = qw(
    run_karr run_karr_stdin run_karr_subproc
    run_foundation run_foundation_stdin
);

# Whether to use the subprocess fallback. Fixed at load time: it decides, at
# compile time below, whether the exit override is installed at all.
our $SUBPROC;
BEGIN { $SUBPROC = $ENV{KARR_TEST_SUBPROC} ? 1 : 0 }

# The exit-signal an intercepted exit() raises. App::karr::Dispatch re-raises
# any caught exception answering __karr_dispatch_exit rather than classifying it
# as a command that died, so the code carried here reaches _run_inprocess intact.
BEGIN {
    package TestKarr::Exit;
    # Stringifies to nothing but stays true: bin/karr-foundation's own handler
    # catches it around MooX::Options' exit and would otherwise print it (k402).
    use overload '""' => sub {''}, 'bool' => sub {1}, fallback => 1;
    sub new { my ( $class, $code ) = @_; bless { code => $code }, $class }
    sub code                 { $_[0]{code} }
    sub __karr_dispatch_exit { 1 }
}

# Runs a callback when it goes out of scope; restores a standard handle.
BEGIN {
    package TestKarr::Restore;
    sub new     { my ( $class, $cb ) = @_; bless { cb => $cb }, $class }
    sub DESTROY { $_[0]{cb}->() }
}

# Install a permanent CORE::GLOBAL::exit override BEFORE App::karr and its
# modules compile, so their bare exit() calls bind to it rather than the real
# builtin. karr reaches exit() from three places -- App::karr::Dispatch's
# handler, App::karr::Role::ExitCodes, and App::karr::_print_help -- and all
# three are covered.
#
# The permanent override merely delegates to the real exit, so Test::More's own
# exit (BAIL_OUT, Test::Builder's END) is unaffected. _run_inprocess swaps in a
# throwing version with `local` only for the duration of one dispatch, which the
# already-compiled exit() calls pick up at runtime (verified: a locally-swapped
# CORE::GLOBAL::exit intercepts a sub compiled against the permanent one).
BEGIN {
    unless ($SUBPROC) {
        no warnings 'once';
        *CORE::GLOBAL::exit = sub { CORE::exit( defined $_[0] ? $_[0] : 0 ) };
    }
}

# Compiles App::karr under the override above. Loaded unconditionally so the
# module is always usable; the subprocess path just never calls dispatch().
use App::karr::Dispatch qw( dispatch );
use App::karr::Git;
use App::karr::Role::ExitCodes;
use App::karr::SyncGuard;
use App::karr::CloneState;
use POSIX ();
use App::karr::Encoding qw( to_octets );
use App::karr::Error qw( is_usage_error );    # also set_original_argv

# k369: refuse to open the repository the test run started in -- the
# distribution's own checkout and its real board. Loaded after App::karr, under
# the exit override above; see TestSandbox for what it guards and how.
use TestSandbox;

# For the subprocess fallback only.
use IPC::Open3 qw( open3 );
use File::Temp ();
use Symbol qw( gensym );
use File::Basename qw( dirname );

# The distribution root, from this file's own place (t/lib/TestKarr.pm) rather
# than the working directory, which is the same in every ordinary run but not
# in a helper process started inside a scratch repository (k369's test).
my $TLIB = dirname( abs_path(__FILE__) );
my $ROOT = abs_path("$TLIB/../..");
my $BIN  = "$ROOT/bin/karr";
my $FBIN = "$ROOT/bin/karr-foundation";

sub run_karr {
    my ( $cwd, @argv ) = @_;
    return _run( $cwd, undef, @argv );
}

sub run_karr_stdin {
    my ( $cwd, $stdin, @argv ) = @_;
    return _run( $cwd, \$stdin, @argv );
}

# bin/karr-foundation in this interpreter (k402). The script itself is run with
# `do`, so there is no second copy of its argv handling and exit-code handler to
# drift. Same { exit, stdout, stderr } return as run_karr.
#
# For what a run reads, writes and prints. Locking, signals, a second process
# racing it, the program name and the exit behaviour of the process itself are
# for a real child, which a test file starts itself. KARR_TEST_SUBPROC=1 makes
# these calls real children too.
sub run_foundation {
    my ( $cwd, @argv ) = @_;
    return _run_foundation( $cwd, undef, @argv );
}

# $stdin is a character string handed over as UTF-8 octets, or octets as given.
sub run_foundation_stdin {
    my ( $cwd, $stdin, @argv ) = @_;
    $stdin = to_octets($stdin) if defined $stdin && utf8::is_utf8($stdin);
    return _run_foundation( $cwd, \$stdin, @argv );
}

sub _run_foundation {
    my ( $cwd, $stdin_ref, @argv ) = @_;
    return _run_subproc( $cwd, $stdin_ref, \$FBIN, @argv ) if $SUBPROC;
    return _run_inprocess( $cwd, $stdin_ref, \&_foundation_body, @argv );
}

# The exit code of the first exit() of a foundation run. The script's handler
# sees the exit-signal of an option-parse error as a failed run and exits again;
# a real process was gone at the first.
my $FIRST_EXIT;

sub _foundation_body {
    my (@octet_argv) = @_;
    local @ARGV = @octet_argv;

    # What a process of its own gets for free: run() installs signal handlers
    # and resets them to DEFAULT, and agent runs are given variables in %ENV.
    local @SIG{qw( TERM INT HUP ALRM PIPE CHLD )}
        = @SIG{qw( TERM INT HUP ALRM PIPE CHLD )};
    local %ENV = %ENV;
    App::karr::CloneState->reset_reported;
    local $App::karr::Role::BoardDiscovery::DISCOVERED_ROOT = undef;
    # karr-foundation records no argv; an earlier in-process karr run's must
    # not be quoted back in its place.
    App::karr::Error::set_original_argv();

    my $pid = $$;
    undef $FIRST_EXIT;
    my $done = do $FBIN;
    my $e = $@;

    # A forked child that came back instead of leaving through exec or _exit
    # must not run the rest of the test file.
    POSIX::_exit(255) if $$ != $pid;

    die $e if $e;
    die "do $FBIN: $!" unless defined $done;
    return;
}

# Always a real bin/karr process (k402).
sub run_karr_subproc {
    my ( $cwd, @argv ) = @_;
    return _run_subproc( $cwd, undef, \$BIN, @argv );
}

sub _run {
    my ( $cwd, $stdin_ref, @argv ) = @_;
    return $SUBPROC
        ? _run_subproc( $cwd, $stdin_ref, \$BIN, @argv )
        : _run_inprocess( $cwd, $stdin_ref, undef, @argv );
}

# $body runs one foundation invocation; without it this is a karr one.
sub _run_inprocess {
    my ( $cwd, $stdin_ref, $body, @argv ) = @_;
    my $old = getcwd();
    chdir $cwd or die "chdir $cwd: $!";

    # Hand dispatch the octet argv the OS would have handed bin/karr, so its
    # decode_argv reverses it and the run is byte-identical to a subprocess in
    # a UTF-8 locale. Only a character string (the utf8 flag on) is encoded --
    # a caller that already built raw octets itself (to hand dispatch exactly
    # the bytes a shell would have passed, mojibake fixtures included) has that
    # payload passed through untouched, because encoding it again would be the
    # very double-encode this boundary exists to prevent.
    my @octet_argv = map {
        my $v = "$_";
        utf8::is_utf8($v) ? to_octets($v) : $v;
    } @argv;

    my ( $out, $err ) = ( '', '' );
    my $exit;
    {
        # STDOUT and STDERR are captured in files on every platform, and their
        # descriptors themselves are pointed at those files (k335, k349). A git
        # child spawned by karr's CLI transport inherits descriptors 1 and 2,
        # not Perl handles: an in-memory capture, or a `local *STDOUT`/STDERR
        # reopened onto a file, gets another descriptor, leaving git to write
        # to TAP or the real stderr. Reopening the real globs (no `local`) keeps
        # the descriptors; their originals are dup'ed first and restored by
        # guards, even if the run dies.
        my $out_file = File::Temp->new;
        open( my $saved_out, '>&', \*STDOUT ) or die "save STDOUT: $!";
        my $restore_out = TestKarr::Restore->new( sub {
            open( STDOUT, ">&", $saved_out ) or die "restore STDOUT: $!";
        } );
        open( STDOUT, '>', $out_file->filename ) or die "capture STDOUT: $!";
        binmode STDOUT;

        my $err_file = File::Temp->new;
        open( my $saved_err, '>&', \*STDERR ) or die "save STDERR: $!";
        my $restore_err = TestKarr::Restore->new( sub {
            open( STDERR, ">&", $saved_err ) or die "restore STDERR: $!";
        } );
        open( STDERR, '>', $err_file->filename ) or die "capture STDERR: $!";
        binmode STDERR;

        # Opened even when nothing was asked to be fed in: open3's parent
        # closes an unused stdin pipe without writing to it, so the child sees
        # a real, open, immediately-EOF handle -- never a plain undef read. A
        # bare `local *STDIN;` here would leave the glob's filehandle slot
        # empty, and a command that touches STDIN without expecting a payload
        # (karr delete's confirmation prompt, answered by nobody) would hit
        # "readline() on unopened filehandle" instead of the EOF it gets from
        # a subprocess.
        local *STDIN;
        my $in = ( defined $stdin_ref && defined $$stdin_ref ) ? $$stdin_ref : '';
        open( STDIN, '<', \$in ) or die "feed STDIN: $!";

        # One run, one account of the writes, as in a fresh bin/karr process:
        # the count decides whether the push insurance fires and whether a
        # failing command prints the lasting warnings itself, so an earlier
        # call's writes (or the test's own) must not be seen here (k402).
        local $App::karr::Git::WRITES = 0;

        # Swap the delegating override for a throwing one, only here. Perl
        # before 5.36 warns "Subroutine CORE::GLOBAL::exit redefined" for this
        # swap, into the STDERR captured above -- and every test that expects
        # a clean or exact STDERR fails on it.
        no warnings 'redefine';
        local *CORE::GLOBAL::exit = sub {
            my $code = defined $_[0] ? $_[0] : 0;
            $code = $FIRST_EXIT //= $code if $body;
            die TestKarr::Exit->new($code);
        };

        my $ok = eval { $body ? $body->(@octet_argv) : dispatch(@octet_argv); 1 };
        if ($ok) {
            $exit = 0;
        }
        else {
            my $e = $@;
            if ( blessed($e) && $e->can('__karr_dispatch_exit') ) {
                $exit = $e->code;
            }
            else {
                # dispatch prints and exits on every error it handles, so this
                # is only reached by a die that escaped it -- mirror bin/karr's
                # exit-code contract rather than leaking 255.
                print STDERR $e if defined $e && length $e;
                $exit = is_usage_error($e) ? 2 : 1;
            }
        }

        # `--help` and `--man` exit from inside MooX::Options while
        # App::karr::Role::ExitCodes still holds STDERR in its buffer; under
        # bin/karr that module's END block prints it. Do the same here, or the
        # text is lost and STDERR stays swapped for the rest of the test (k402).
        {
            my $left = App::karr::Role::ExitCodes::_end_option_capture();
            print STDERR $left if defined $left && length $left;
        }

        # bin/karr flushes armed SyncGuards from an END block (#37), which does
        # not fire between in-process calls. Flush after each dispatch, while
        # STDOUT/STDERR are still captured, so any insurance-push output lands
        # in the capture exactly as it does in a subprocess run.
        # A guard of a run that wrote nothing is drained unspent. Under bin/karr
        # the process ends there; here it may live on to the test process's
        # global destruction and report a push skipped over writes the test
        # itself made, so it is marked spent with the run (k402).
        # bin/karr-foundation has no such END block.
        unless ($body) {
            my @armed = grep { defined } values %App::karr::SyncGuard::ARMED;
            eval { App::karr::SyncGuard->flush_armed };
            $_->{_done} = 1 for @armed;

            # And the lasting warnings bin/karr prints from the same END block,
            # after the flush (k333). dispatch() resets what they depend on per
            # run.
            App::karr::Dispatch::lasting_warnings($exit);
        }

        STDOUT->flush;   # not closed: reopening a closed STDOUT would not land on descriptor 1
        $out = do {
            open my $fh, '<:raw', $out_file->filename or die "read capture: $!";
            local $/;
            my $text = <$fh>;
            defined $text ? $text : '';
        };
        STDERR->flush;   # not closed: reopening a closed STDERR would not land on descriptor 2
        $err = do {
            open my $fh, '<:raw', $err_file->filename or die "read capture: $!";
            local $/;
            my $text = <$fh>;
            defined $text ? $text : '';
        };
    }

    chdir $old or die "chdir $old: $!";

    return { exit => $exit, stdout => $out, stderr => $err };
}

sub _run_subproc {
    my ( $cwd, $stdin_ref, $script, @argv ) = @_;
    my $old = getcwd();
    chdir $cwd or die "chdir $cwd: $!";

    my $stderr = gensym;
    my $in;
    my $pid = open3(
        ( defined $stdin_ref ? $in : undef ),
        my $stdout_fh,
        $stderr,
        # TestSandbox guards the child too; the protected set reaches it
        # through the environment, not from its working directory.
        $^X, "-I$ROOT/lib", "-I$TLIB", '-MTestSandbox', $$script, @argv,
    );
    if ( defined $stdin_ref ) {
        print {$in} ( defined $$stdin_ref ? $$stdin_ref : '' );
        close $in;
    }

    my $stdout      = do { local $/; <$stdout_fh> };
    my $stderr_text = do { local $/; <$stderr> };
    waitpid( $pid, 0 );
    my $exit = $? >> 8;

    chdir $old or die "chdir $old: $!";

    return {
        exit   => $exit,
        stdout => defined $stdout      ? $stdout      : '',
        stderr => defined $stderr_text ? $stderr_text : '',
    };
}

1;
