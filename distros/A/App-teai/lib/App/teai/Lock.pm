package App::teai::Lock;
use v5.36;
use Fcntl qw(:flock O_RDWR O_CREAT O_EXCL F_SETFD);
use POSIX ();
use Cwd ();
use Digest::SHA ();
use Time::HiRes ();
use App::teai::Err;

our $VERSION = '0.08';

my $POLL = 0.2;

sub path (%o) {
    return $ENV{TEAI_TEST_LOCK} if length $ENV{TEAI_TEST_LOCK};
    return '/tmp/teai-test.lock' if $o{global};
    my $d = `git rev-parse --git-common-dir 2>/dev/null` // '';
    chomp $d;
    $d = '.' if $? || $d eq '';
    $d = Cwd::abs_path($d) // Cwd::abs_path('.');
    return '/tmp/teai-test-' . substr(Digest::SHA::sha1_hex($d), 0, 12) . '.lock';
}

sub _open ($path) {
    my $fh;
    return $fh if sysopen $fh, $path, O_RDWR;
    for (1 .. 3) {
        if (sysopen $fh, $path, O_RDWR | O_CREAT | O_EXCL, 0666) {
            chmod 0666, $path;
            return $fh;
        }
        return $fh if sysopen $fh, $path, O_RDWR;
    }
    App::teai::Err::fail(3, "cannot open $path: $!");
}

sub run (%o) {
    my @cmd = @{ $o{cmd} // [] };
    App::teai::Err::fail(2, 'usage: teai lock [--wait SECONDS] [--global] -- COMMAND [ARG...]') unless @cmd;
    App::teai::Err::fail(2, "invalid wait '$o{wait}'") if defined $o{wait} && $o{wait} < 0;
    my $path = path(global => $o{global});
    my $fh = _open($path);
    my $deadline = defined $o{wait} ? Time::HiRes::time() + $o{wait} : undef;
    until (flock $fh, LOCK_EX | LOCK_NB) {
        App::teai::Err::fail(3, "cannot lock $path: $!") unless $!{EWOULDBLOCK} || $!{EAGAIN} || $!{EINTR};
        if (defined $deadline && Time::HiRes::time() >= $deadline) {
            App::teai::Err::fail(4, 'test lock busy');
        }
        Time::HiRes::sleep($POLL);
    }
    fcntl $fh, F_SETFD, 0 or App::teai::Err::fail(3, "fcntl: $!");
    my $pid = fork // App::teai::Err::fail(3, "fork: $!");
    if (!$pid) {
        $SIG{PIPE} = "DEFAULT";
        { no warnings 'exec'; exec { $cmd[0] } @cmd; }
        my $errno = $!;
        my $e = "$errno";
        print STDERR "teai: cannot run $cmd[0]: $e\n";
        POSIX::_exit($errno == POSIX::EACCES() ? 126 : 127);
    }
    waitpid $pid, 0;
    my $st = $?;
    return $st & 127 ? 128 + ($st & 127) : $st >> 8;
}

1;
__END__

=head1 NAME

App::teai::Lock - one lock serialising test runs on a host

=head1 DESCRIPTION

Exposed as C<teai lock>; see L<App::teai/lock>. No other module
uses it.

=over 4

=item C<path(%o)>

The lock file: C<$ENV{TEAI_TEST_LOCK}> when set and not empty, else
F</tmp/teai-test.lock> with C<global>, else F</tmp/teai-test-HASH.lock>
with HASH the first 12 hex digits of the SHA-1 of the git directory,
or the current directory outside git.

=item C<run(%o)>

Runs C<cmd> (array ref, required) under an exclusive C<flock> on the
file, polling every 0.2 seconds, and returns its exit status (128 +
signal when killed, 127 when not runnable, 126 when not executable).
Without C<wait> it waits indefinitely. Dies with L<App::teai::Err>
code 2 for an empty C<cmd> or negative C<wait>, code 4 C<test lock
busy> past C<wait> seconds, code 3 when the file cannot be opened or
locked or the fork fails.

=back

=head1 AUTHOR

vividsnow

=head1 LICENSE

Same terms as Perl itself.

=cut
