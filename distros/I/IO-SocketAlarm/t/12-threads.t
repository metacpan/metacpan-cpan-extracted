use Config;
BEGIN {
   if ($Config{useithreads}) { require threads; threads->import; }
}
use Test2::V0;
use Socket ':all';
use IO::SocketAlarm qw( socketalarm );

skip_all "This perl does not have ithreads"
   unless $Config{useithreads};

# When a new interpreter thread is created, it gets its own inactive copy of each alarm.
# This only inspects the state of the alarm objects; it does not wait for anything to
# happen in the watch thread.

socketpair(my $s1, my $s2, AF_UNIX, SOCK_STREAM, 0) or die "socketpair: $!";

my @spec= (
   [ sleep => 1 ],
   [ run => 'echo', 'Test' ],
   [ close => pack_sockaddr_in(42, inet_aton('127.0.0.1')) ],
   [ shut_rw => 5 ],
   [ kill => 10, 19000 ],
);
my @expected_actions= (
   [ sleep => 1 ],
   [ run => 'echo', 'Test' ],
   [ close => pack_sockaddr_in(42, inet_aton('127.0.0.1')) ],
   [ shut_rw => 5 ],
   [ kill => 10, 19000 ],
);

my $alarm= socketalarm($s1, @spec);
my $unstarted= IO::SocketAlarm->new(socket => $s1, events => 0, actions => \@spec);
my $inflated= IO::SocketAlarm->new(socket => $s1, actions => \@spec);
is( $inflated->actions, \@expected_actions, 'actions inflated before creating thread' );
my $expected_str= $alarm->stringify;

my ($result)= threads->create({ context => 'list' }, sub {
   # $alarm, $unstarted, and $inflated are now clones owned by this thread
   my %r;
   $r{socket}=           $alarm->socket;
   $r{events}=           $alarm->events;
   $r{action_count}=     $alarm->action_count;
   $r{actions}=          $alarm->actions;
   $r{inflated_actions}= $inflated->actions;
   $r{stringify}=        $alarm->stringify;
   $r{cur_action}=       $alarm->cur_action;
   $r{inherited_cancel}= $alarm->cancel? 1 : 0;
   $r{start}=            $alarm->start? 1 : 0;
   $r{cancel}=           $alarm->cancel? 1 : 0;
   $r{unstarted_start}=  $unstarted->start? 1 : 0;
   # leave $unstarted active, so that it gets cleaned up by thread exit
   return \%r;
})->join;

is( $result, {
   socket           => fileno($s1),
   events           => $alarm->events,
   action_count     => 5,
   actions          => \@expected_actions,
   inflated_actions => \@expected_actions,
   stringify        => $expected_str,
   cur_action       => -1,
   inherited_cancel => 0,
   start            => 1,
   cancel           => 1,
   unstarted_start  => 1,
}, 'clone of alarm in new thread is inactive and independent' );

is( $alarm->actions, \@expected_actions, 'actions in main thread' );
is( $alarm->cur_action, -1, 'alarm not triggered in main thread' );
ok( $alarm->cancel, 'alarm was still active in main thread' );
ok( !$unstarted->cancel, 'alarm started only by other thread is not active in main thread' );

done_testing;
