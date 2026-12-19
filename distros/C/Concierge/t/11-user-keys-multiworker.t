#!/usr/bin/env perl
use v5.36;
use lib 'lib';
use Test2::V0;
use File::Temp qw(tempdir);

use Concierge::Desk::Setup;
use Concierge;

# This is the actual bug the SQLite-backed user_keys store exists to fix:
# user_keys.json used to be read into memory once, at open_desk() time,
# and never refreshed -- so a second worker process (simulated here by a
# second, independent Concierge->open_desk() call against the same desk,
# the same way two PSGI workers would each open their own) could never
# see a user_key written by the first. Verify two independently-opened
# Concierge objects against the same desk see each other's writes.

my $test_dir = tempdir(CLEANUP => 1);
Concierge::Desk::Setup::build_quick_desk($test_dir);

# "Worker A"
my $worker_a = Concierge->open_desk($test_dir)->{concierge};
$worker_a->add_user({ user_id => 'alice', moniker => 'Alice', password => 'alicepass1' });

subtest 'a login on one worker is visible to another worker opened beforehand' => sub {
    # "Worker B" opens the desk BEFORE worker A's login happens below --
    # this is exactly the case the old in-memory cache got wrong, since
    # worker B's %user_keys hash would have been populated once, at
    # open_desk() time, and never told about worker A's later write.
    my $worker_b = Concierge->open_desk($test_dir)->{concierge};

    my $login = $worker_a->login_user({ user_id => 'alice', password => 'alicepass1' });
    ok $login->{success}, 'worker A logs alice in';
    my $user_key = $login->{user}->user_key;

    my $restored = $worker_b->restore_user($user_key);
    ok $restored->{success}, 'worker B restores the user_key written by worker A'
        or diag $restored->{message};
    is $restored->{user}->user_id, 'alice', 'worker B resolves it to the correct user_id';

    $worker_a->logout_user($login->{user}->session_id);
};

subtest 'a logout on one worker is visible to another worker opened beforehand' => sub {
    my $login = $worker_a->login_user({ user_id => 'alice', password => 'alicepass1' });
    my $user_key = $login->{user}->user_key;

    my $worker_b = Concierge->open_desk($test_dir)->{concierge};
    ok $worker_b->restore_user($user_key)->{success},
        'worker B can restore it while the session is live';

    $worker_a->logout_user($login->{user}->session_id);

    my $after_logout = $worker_b->restore_user($user_key);
    ok !$after_logout->{success},
        'worker B sees the logout too -- no stale cache left to disagree';
};

done_testing;
