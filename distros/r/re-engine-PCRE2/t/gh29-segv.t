# GH #29: JIT lookbehind match crashed in a forked child
# with PCRE2 10.30-RC1 built with --enable-jit-sealloc
use strict;
use Config;
BEGIN {
  unless ($Config{d_fork}) {
    print "1..0 # SKIP fork not supported\n";
    exit 0;
  }
}
use re::engine::PCRE2;
$| = 1;
print "1..2\n";

sub lookbehind {
  return "Hello, world" !~ /(?<=Moose|Mo), (world)/
     && "Hello, world" =~ /(?<=Hello|Hi), (world)/
     && $1 eq 'world';
}

lookbehind();
my $pid = fork;
if (defined $pid and !$pid) {
  # child: silent, only the exit status (or a crash) reports the result
  exit(lookbehind() ? 0 : 1);
}
print lookbehind() ? "ok 1\n" : "not ok 1\n";
if (!defined $pid) {
  print "ok 2 # SKIP fork failed: $!\n";
  exit 0;
}
my $got = waitpid($pid, 0);
my $status = $?;
if ($got == $pid and $status == 0) {
  print "ok 2\n";
}
else {
  printf "not ok 2 # child waitpid %d, status %d, exit %d, signal %d\n",
    $got, $status, $status >> 8, $status & 127;
}
