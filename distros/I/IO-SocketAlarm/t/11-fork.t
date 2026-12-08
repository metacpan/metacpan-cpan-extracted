use Test2::V0;
use Socket ':all';
use POSIX ();
use IO::SocketAlarm qw( socketalarm );

# The watch thread does not exist in a forked child, and the control pipe is shared with
# the parent.  The child must see its inherited alarms as inactive, and be able to start
# its own, without affecting the parent.  This only inspects the state of the alarm
# objects; it does not wait for anything to happen in the watch thread.

socketpair(my $s1, my $s2, AF_UNIX, SOCK_STREAM, 0) or die "socketpair: $!";
pipe(my $result_r, my $result_w) or die "pipe: $!";

# 'sleep' so that even if it were triggered, it would not signal the test
my $alarm= socketalarm($s1, [ sleep => 1 ]);
is( $alarm->cur_action, -1, 'alarm active and not triggered' );

defined(my $pid= fork) or die "fork: $!";
if (!$pid) {
   close $result_r;
   my @result= eval {(
      'inherited_cancel=' . ($alarm->cancel? 1 : 0),
      'start='            . ($alarm->start? 1 : 0),
      'cur_action='       . $alarm->cur_action,
      'cancel='           . ($alarm->cancel? 1 : 0),
   )};
   push @result, "error=$@" unless @result;
   syswrite($result_w, join("\n", @result, ''));
   close $result_w;
   # Run this module's END block, which shuts down the watch thread, but skip the
   # END blocks of the test framework.
   IO::SocketAlarm::_terminate_all();
   POSIX::_exit(0);
}
close $result_w;
my $child_result= do { local $/; <$result_r> };
waitpid($pid, 0);
is( $?, 0, 'child exited cleanly' );
is( [ split /\n/, $child_result ],
   [ 'inherited_cancel=0', 'start=1', 'cur_action=-1', 'cancel=1' ],
   'inherited alarm is inactive in child, and can be restarted' );

is( $alarm->cur_action, -1, 'alarm still not triggered in parent' );
ok( $alarm->cancel, 'alarm was still active in parent' );

done_testing;
