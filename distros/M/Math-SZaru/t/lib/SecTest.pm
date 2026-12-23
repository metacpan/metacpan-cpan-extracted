package SecTest;
# Helper for the security regression tests: runs a code ref in a forked child
# when native fork() is available so that a crash (SIGSEGV/SIGABRT) is
# reported as a test failure instead of killing the whole test harness.
# On platforms without native fork (e.g. MSWin32 ithread-emulated fork, where
# POSIX::_exit would terminate the entire process), runs in-process under eval.
use strict;
use warnings;
use Config ();
use File::Spec ();
use POSIX ();
use Exporter 'import';
our @EXPORT_OK = qw(isolated);

# Returns a hashref: { signal => N, exit => N, ok => bool, result => "...", error => "..." }
sub isolated {
  my ($code, $timeout) = @_;
  $timeout ||= 60;

  if (!$Config::Config{d_fork} || $^O eq 'MSWin32' || $ENV{SZARU_TEST_NO_FORK}) {
    my @res = eval { $code->() };
    my $err = $@;
    my $out = $err ? "ERR:$err" : "OK:" . join(",", map {defined $_ ? $_ : 'undef'} @res);
    return {
      signal => 0,
      exit   => 0,
      ok     => ($out =~ /^OK:/) ? 1 : 0,
      died   => ($out =~ /^ERR:/) ? 1 : 0,
      result => ($out =~ /^OK:(.*)\z/s ? $1 : undef),
      error  => ($out =~ /^ERR:(.*)\z/s ? $1 : undef),
    };
  }

  pipe(my $r, my $w) or die "pipe: $!";
  my $pid = fork();
  die "fork: $!" if not defined $pid;
  if (not $pid) {
    close $r;
    open STDERR, '>', File::Spec->devnull();
    alarm($timeout);
    my @res = eval { $code->() };
    my $err = $@;
    print $w ($err ? "ERR:$err" : "OK:" . join(",", map {defined $_ ? $_ : 'undef'} @res));
    close $w;
    POSIX::_exit(0);
  }
  close $w;
  my $out = do { local $/; <$r> };
  $out = '' if not defined $out;
  waitpid($pid, 0);
  my $st = $?;
  return {
    signal => ($st & 127),
    exit   => ($st >> 8),
    ok     => ($st == 0 && $out =~ /^OK:/) ? 1 : 0,
    died   => ($out =~ /^ERR:/) ? 1 : 0,
    result => ($out =~ /^OK:(.*)\z/s ? $1 : undef),
    error  => ($out =~ /^ERR:(.*)\z/s ? $1 : undef),
  };
}

1;
