use Test2::V0;
use Socket ':all';
use POSIX ();
use IO::SocketAlarm qw( socketalarm );

# These tests only inspect state which is changed synchronously by the perl thread;
# they do not wait for anything to happen in the watch thread.

sub open_fds { grep { my @st= POSIX::fstat($_); scalar @st } 0..255 }

socketpair(my $s1, my $s2, AF_UNIX, SOCK_STREAM, 0) or die "socketpair: $!";

subtest control_pipe_not_inherited => sub {
   my %before= map +($_ => 1), open_fds();
   # 'sleep' so that even if it were triggered, it would not signal the test
   my $alarm= socketalarm($s1, [ sleep => 1 ]);
   my @pipe= grep !$before{$_}, open_fds();
   is( scalar @pipe, 2, 'starting first alarm created the control pipe' )
      or diag "new fds: @pipe";
   # A program run with exec should not receive the pipe
   my $script= 'print join " ", grep { my @st= POSIX::fstat($_); scalar @st } @ARGV';
   open(my $child, '-|', $^X, '-MPOSIX', '-e', $script, @pipe) or die "exec $^X: $!";
   my $inherited= do { local $/; <$child> };
   close $child;
   is( $?, 0, 'ran child perl' );
   is( $inherited, '', 'control pipe is close-on-exec' );
   ok( $alarm->cancel, 'cancel' );
};

# There used to be a limit of 1023 alarms, beyond which they were silently ignored.
subtest many_alarms => sub {
   my $n= 3000;
   my @alarms= map IO::SocketAlarm->new(socket => $s1, actions => [ [ sleep => 1 ] ]), 1..$n;
   is( scalar(grep $_->start, @alarms), $n, "started $n alarms" );
   is( scalar(grep $_->cur_action == -1, @alarms), $n, 'none triggered' );
   # cancel half in an order different than they were added
   is( scalar(grep $alarms[$_*2]->cancel, 0 .. $n/2-1), $n/2, 'cancelled half' );
   is( scalar(grep $_->start, @alarms), $n/2, 'restarted the cancelled half' );
   @alarms= ();
   my $again= socketalarm($s1, [ sleep => 1 ]);
   ok( $again->cancel, 'can start and cancel another after destroying them' );
};

done_testing;
