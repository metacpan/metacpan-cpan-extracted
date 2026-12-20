#!/usr/bin/env perl
use v5.36;
use lib 'lib';
use Test2::V0;
use File::Temp qw(tempdir);

use Concierge::Desk::Setup;
use Concierge;

# Each subtest below builds its own desk/concierge instance rather than
# sharing one, since disconnecting {db} to force a failure must not leak
# into other subtests.

subtest '_user_key_store fails gracefully when the concierge store is unreachable' => sub {
    my $test_dir = tempdir(CLEANUP => 1);
    Concierge::Desk::Setup::build_quick_desk($test_dir);
    my $concierge = Concierge->open_desk($test_dir)->{concierge};

    $concierge->{db}->disconnect;

    my $result = $concierge->_user_key_store('some_key', 'some_user', 'some_session');
    ok !$result->{success}, 'fails instead of dying';
    like $result->{message}, qr/Failed to (prepare|store) user_key/, 'message describes the failure';
};

subtest '_user_key_remove fails gracefully when the concierge store is unreachable' => sub {
    my $test_dir = tempdir(CLEANUP => 1);
    Concierge::Desk::Setup::build_quick_desk($test_dir);
    my $concierge = Concierge->open_desk($test_dir)->{concierge};

    $concierge->_user_key_store('some_key', 'some_user', 'some_session');
    $concierge->{db}->disconnect;

    my $result = $concierge->_user_key_remove('some_key');
    ok !$result->{success}, 'fails instead of dying';
    like $result->{message}, qr/Failed to (prepare|remove) user_key/, 'message describes the failure';
};

subtest 'logout_user reports a failed mapping removal rather than silently losing it' => sub {
    # logout_user()'s "mapping removal failed" branch only fires when its
    # _user_key_find_by_session_id() lookup *succeeds* (so there's a
    # user_key to delete) but the subsequent _user_key_remove() call
    # fails -- disconnecting {db} outright would fail the lookup step
    # first instead, never reaching this branch. Redefining
    # _user_key_remove() for the duration of this subtest isolates the
    # one failure this branch actually guards against.
    my $test_dir = tempdir(CLEANUP => 1);
    Concierge::Desk::Setup::build_quick_desk($test_dir);
    my $concierge = Concierge->open_desk($test_dir)->{concierge};

    $concierge->add_user({
        user_id  => 'dbfailtest',
        moniker  => 'DbFailTest',
        password => 'password123',
    });
    my $login = $concierge->login_user({
        user_id  => 'dbfailtest',
        password => 'password123',
    });
    my $session_id = $login->{user}->session_id();

    no warnings 'redefine';
    local *Concierge::_user_key_remove = sub {
        return { success => 0, message => 'Failed to remove user_key: simulated failure' };
    };

    my $result = $concierge->logout_user($session_id);
    ok !$result->{success}, 'logout_user fails rather than reporting false success';
    like $result->{message}, qr/failed to update mapping/i, 'message explains the mapping failure';

    # Session itself was still deleted before the mapping-removal step
    # failed -- confirms the function didn't bail out early.
    ok !$concierge->sessions->get_session($session_id)->{success},
        'session was still deleted despite the mapping failure';
};

done_testing;
