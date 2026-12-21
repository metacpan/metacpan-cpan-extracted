#!/usr/bin/env perl
use v5.36;
use lib 'lib';
use lib 't/lib';
use Test2::V0;
use File::Temp qw(tempdir);

use Concierge::Desk::Setup;
use Concierge;
use DBFailureProxy;

# Setup test desk
my $test_dir = tempdir(CLEANUP => 1);

Concierge::Desk::Setup::build_quick_desk($test_dir);
my $desk = Concierge->open_desk($test_dir);
my $concierge = $desk->{concierge};

$concierge->add_user({
    user_id  => 'alice',
    moniker  => 'Alice',
    password => 'alicepass1',
});
$concierge->add_user({
    user_id  => 'bob',
    moniker  => 'Bob',
    password => 'bobpass123',
});

subtest 'bootstrap_administrator requires an existing user' => sub {
    my $result = Concierge::Desk::Setup::bootstrap_administrator($test_dir, 'nobody');
    ok !$result->{success}, 'fails for a user_id that does not exist';
    like $result->{message}, qr/not found/i, 'message explains the account must exist first';
};

subtest 'bootstrap_administrator designates the first administrator' => sub {
    my $result = Concierge::Desk::Setup::bootstrap_administrator($test_dir, 'alice');
    ok $result->{success}, 'bootstrap succeeds' or diag $result->{message};
    is $result->{user_id}, 'alice', 'returns the designated user_id';

    ok $concierge->_is_administrator('alice'), 'alice is now an administrator';
    ok !$concierge->_is_administrator('bob'), 'bob is not an administrator';
};

subtest 'bootstrap_administrator refuses to run a second time' => sub {
    my $result = Concierge::Desk::Setup::bootstrap_administrator($test_dir, 'bob');
    ok !$result->{success}, 'fails once an administrator already exists';
    like $result->{message}, qr/already exists/i, 'message explains an administrator already exists';
    like $result->{message}, qr/grant_administrator/, 'message points to grant_administrator instead';

    ok !$concierge->_is_administrator('bob'), 'bob was not granted administrator status';
};

subtest 'is_administrator reflects status at login/restore time' => sub {
    my $login_alice = $concierge->login_user({ user_id => 'alice', password => 'alicepass1' });
    ok $login_alice->{success}, 'alice logs in';
    is $login_alice->{user}->is_administrator, 1, 'alice is_administrator true';

    my $login_bob = $concierge->login_user({ user_id => 'bob', password => 'bobpass123' });
    ok $login_bob->{success}, 'bob logs in';
    is $login_bob->{user}->is_administrator, 0, 'bob is_administrator false';

    # restore_user independently re-derives is_administrator, not just login_user
    my $restored = $concierge->restore_user($login_alice->{user}->user_key);
    is $restored->{user}->is_administrator, 1, 'restore_user also reports alice as administrator';
};

subtest 'grant_administrator requires a live administrator as the granting user' => sub {
    my $login_bob = $concierge->login_user({ user_id => 'bob', password => 'bobpass123' });
    my $bob = $login_bob->{user};

    my $result = $concierge->grant_administrator($bob, 'bob');
    ok !$result->{success}, 'bob (non-administrator) cannot grant administrator status';
    like $result->{message}, qr/administrator is required/i, 'message explains an administrator is required';
};

subtest 'grant_administrator rejects a nonexistent target' => sub {
    my $login_alice = $concierge->login_user({ user_id => 'alice', password => 'alicepass1' });
    my $alice = $login_alice->{user};

    my $result = $concierge->grant_administrator($alice, 'nobody');
    ok !$result->{success}, 'fails for a user_id that does not exist';
    like $result->{message}, qr/not found/i, 'message explains the account was not found';
};

subtest 'grant_administrator succeeds, and is idempotent' => sub {
    my $login_alice = $concierge->login_user({ user_id => 'alice', password => 'alicepass1' });
    my $alice = $login_alice->{user};

    my $result = $concierge->grant_administrator($alice, 'bob');
    ok $result->{success}, 'alice grants bob administrator status' or diag $result->{message};
    ok $concierge->_is_administrator('bob'), 'bob is now an administrator';

    my $again = $concierge->grant_administrator($alice, 'bob');
    ok $again->{success}, 'granting an existing administrator again succeeds (no-op)';
    like $again->{message}, qr/already an administrator/i, 'message explains bob is already an administrator';
};

subtest 'revoke_administrator requires a live administrator as the granting user' => sub {
    $concierge->add_user({ user_id => 'carol', moniker => 'Carol', password => 'carolpass1' });
    my $login_carol = $concierge->login_user({ user_id => 'carol', password => 'carolpass1' });
    my $carol = $login_carol->{user};

    my $result = $concierge->revoke_administrator($carol, 'bob');
    ok !$result->{success}, 'carol (non-administrator) cannot revoke administrator status';
    like $result->{message}, qr/administrator is required/i, 'message explains an administrator is required';
};

subtest 'revoke_administrator refuses to remove the last remaining administrator' => sub {
    # At this point alice and bob are both administrators (bob granted above)
    my $login_alice = $concierge->login_user({ user_id => 'alice', password => 'alicepass1' });
    my $alice = $login_alice->{user};

    my $revoke_bob = $concierge->revoke_administrator($alice, 'bob');
    ok $revoke_bob->{success}, 'alice revokes bob -- one administrator (alice) remains';
    ok !$concierge->_is_administrator('bob'), 'bob is no longer an administrator';

    my $revoke_alice = $concierge->revoke_administrator($alice, 'alice');
    ok !$revoke_alice->{success}, 'alice cannot revoke herself -- she is the last administrator';
    like $revoke_alice->{message}, qr/last remaining administrator/i,
        'message explains the last-administrator guard';
    ok $concierge->_is_administrator('alice'), 'alice remains an administrator';
};

subtest 'revoke_administrator rejects a target who is not an administrator' => sub {
    my $login_alice = $concierge->login_user({ user_id => 'alice', password => 'alicepass1' });
    my $alice = $login_alice->{user};

    my $result = $concierge->revoke_administrator($alice, 'bob');
    ok !$result->{success}, 'fails -- bob is not currently an administrator';
    like $result->{message}, qr/not an administrator/i, 'message explains bob is not an administrator';
};

subtest 'list_user_keys is gated to administrators only' => sub {
    my $login_bob = $concierge->login_user({ user_id => 'bob', password => 'bobpass123' });
    my $bob_result = $concierge->list_user_keys($login_bob->{user});
    ok !$bob_result->{success}, 'a logged-in non-administrator is rejected';

    my $guest_result = $concierge->checkin_guest();
    my $guest_rejection = $concierge->list_user_keys($guest_result->{user});
    ok !$guest_rejection->{success}, 'a guest (not logged in) is rejected';

    my $visitor_result = $concierge->admit_visitor();
    my $visitor_rejection = $concierge->list_user_keys($visitor_result->{user});
    ok !$visitor_rejection->{success}, 'a visitor (not logged in) is rejected';

    ok !$concierge->list_user_keys(undef)->{success}, 'no user object at all is rejected';
};

subtest 'list_user_keys succeeds for an administrator and is read-only data' => sub {
    my $login_alice = $concierge->login_user({ user_id => 'alice', password => 'alicepass1' });
    my $alice = $login_alice->{user};

    my $result = $concierge->list_user_keys($alice);
    ok $result->{success}, 'administrator can list user_keys' or diag $result->{message};
    ok $result->{count} >= 1, 'at least one row returned';

    my ($row) = grep { $_->{user_key} eq $alice->user_key } @{ $result->{user_keys} };
    ok $row, "alice's own user_key is present in the listing";
    is $row->{user_id}, 'alice', 'row reports the correct user_id';
    is $row->{session_id}, $alice->session_id, 'row reports the correct session_id';
};

subtest 'administrator-gated methods re-verify live, not from a cached snapshot' => sub {
    # carol is not an administrator; grant it, capture a $user object with
    # is_administrator=1 baked in at construction time, then revoke it out
    # from under that still-held object.
    my $grant = $concierge->grant_administrator(
        $concierge->login_user({ user_id => 'alice', password => 'alicepass1' })->{user},
        'carol',
    );
    ok $grant->{success}, 'carol granted administrator status for this test';

    my $login_carol = $concierge->login_user({ user_id => 'carol', password => 'carolpass1' });
    my $carol = $login_carol->{user};
    is $carol->is_administrator, 1, 'carol object snapshot says administrator';

    # Revoke from elsewhere (a separate alice $user object), leaving $carol
    # holding a now-stale cached is_administrator snapshot.
    my $alice_user = $concierge->login_user({ user_id => 'alice', password => 'alicepass1' })->{user};
    my $revoke = $concierge->revoke_administrator($alice_user, 'carol');
    ok $revoke->{success}, 'alice revokes carol';

    is $carol->is_administrator, 1,
        'the already-held $carol object still reports its stale snapshot (by design -- display only)';

    my $result = $concierge->list_user_keys($carol);
    ok !$result->{success},
        'but list_user_keys refuses carol -- it re-checks live, ignoring the stale snapshot';
};

subtest 'remove_user clears dangling administrator status' => sub {
    $concierge->add_user({ user_id => 'dave', moniker => 'Dave', password => 'davepass12' });
    my $alice_user = $concierge->login_user({ user_id => 'alice', password => 'alicepass1' })->{user};
    $concierge->grant_administrator($alice_user, 'dave');
    ok $concierge->_is_administrator('dave'), 'dave is an administrator before removal';

    $concierge->remove_user('dave');
    ok !$concierge->_is_administrator('dave'), 'dave no longer appears in the administrators table';
};

subtest 'grant_administrator fails gracefully when the concierge store prepare fails' => sub {
    # Alice (a live administrator) grants bob -- but the INSERT's
    # prepare() is made to fail. DBFailureProxy still passes through the
    # earlier SELECT-based admin checks to the real handle, so this
    # isolates the prepare-failure branch specifically.
    local $concierge->{db} = DBFailureProxy->new($concierge->{db});
    $concierge->{db}{fail_prepare} = qr/INSERT INTO administrators/;

    my $login_alice = $concierge->login_user({ user_id => 'alice', password => 'alicepass1' });
    my $result = $concierge->grant_administrator($login_alice->{user}, 'bob');

    ok !$result->{success}, 'grant_administrator fails instead of dying';
    like $result->{message}, qr/Failed to prepare administrator grant/, 'message names the failure';
    ok !$concierge->_is_administrator('bob'), 'bob was not granted administrator status';
};

subtest 'grant_administrator fails gracefully when the concierge store execute fails' => sub {
    local $concierge->{db} = DBFailureProxy->new($concierge->{db});
    $concierge->{db}{fail_execute} = qr/INSERT INTO administrators/;

    my $login_alice = $concierge->login_user({ user_id => 'alice', password => 'alicepass1' });
    my $result = $concierge->grant_administrator($login_alice->{user}, 'bob');

    ok !$result->{success}, 'grant_administrator fails instead of dying';
    like $result->{message}, qr/Failed to grant administrator status/, 'message names the failure';
    ok !$concierge->_is_administrator('bob'), 'bob was not granted administrator status';
};

subtest 'revoke_administrator fails gracefully when the concierge store do() fails' => sub {
    # Need a second administrator alongside alice so the last-administrator
    # guard doesn't short-circuit before reaching the do() call.
    $concierge->add_user({ user_id => 'erin', moniker => 'Erin', password => 'erinpass12' });
    my $login_alice = $concierge->login_user({ user_id => 'alice', password => 'alicepass1' });
    my $grant = $concierge->grant_administrator($login_alice->{user}, 'erin');
    ok $grant->{success}, 'erin granted administrator status for this test' or diag $grant->{message};

    local $concierge->{db} = DBFailureProxy->new($concierge->{db});
    $concierge->{db}{fail_do} = qr/DELETE FROM administrators/;

    my $result = $concierge->revoke_administrator($login_alice->{user}, 'erin');
    ok !$result->{success}, 'revoke_administrator fails instead of dying';
    like $result->{message}, qr/Failed to revoke administrator status/, 'message names the failure';
    ok $concierge->_is_administrator('erin'), 'erin remains an administrator after the failed revoke';
};

# ==============================================================================
# list_components()
# ==============================================================================

subtest 'list_components is gated to administrators only' => sub {
    my $login_bob = $concierge->login_user({ user_id => 'bob', password => 'bobpass123' });
    my $bob_result = $concierge->list_components($login_bob->{user});
    ok !$bob_result->{success}, 'a logged-in non-administrator is rejected';

    my $guest_result = $concierge->checkin_guest();
    ok !$concierge->list_components($guest_result->{user})->{success}, 'a guest (not logged in) is rejected';

    my $visitor_result = $concierge->admit_visitor();
    ok !$concierge->list_components($visitor_result->{user})->{success}, 'a visitor (not logged in) is rejected';

    ok !$concierge->list_components(undef)->{success}, 'no user object at all is rejected';
};

subtest 'list_components succeeds for an administrator and reports the core components' => sub {
    my $login_alice = $concierge->login_user({ user_id => 'alice', password => 'alicepass1' });
    my $alice = $login_alice->{user};

    my $result = $concierge->list_components($alice);
    ok $result->{success}, 'administrator can list components' or diag $result->{message};

    for my $core_name (qw(auth sessions users)) {
        ok $result->{core}{$core_name}{backend_class}, "core.$core_name.backend_class is reported";
        ok $result->{core}{$core_name}{version}, "core.$core_name.version is reported";
    }
    is $result->{added}, {}, 'no added components on this quick desk';
};

# ==============================================================================
# list_components() -- added components, on a separate desk with a
# components block, including the security-motivated exclusions
# ==============================================================================

package Fake::ListComponents::Available v2.0.0 {
    sub new ($class, $payload = undef) { return bless { payload => $payload }, $class; }
    sub setup ($self, $config) {
        return { success => 1, message => 'fake setup ok', dir => $config->{dir}, secret => 'should-never-surface' };
    }
}
$INC{'Fake/ListComponents/Available.pm'} = 1;

package Fake::ListComponents::Unavailable {
    sub new ($class, $payload = undef) {
        die "Fake::ListComponents::Unavailable deliberately dies\n" if defined $payload;
        return bless {}, $class;
    }
    sub setup ($self, $config) {
        return { success => 1, message => 'fake setup ok', dir => $config->{dir} };
    }
}
$INC{'Fake/ListComponents/Unavailable.pm'} = 1;

subtest 'list_components reports added components (config, version, state), never payload/auth_args' => sub {
    my $desk_dir = tempdir(CLEANUP => 1);

    my $build = Concierge::Desk::Setup::build_desk({
        base_dir   => $desk_dir,
        auth       => { backend => 'pwd' },
        sessions   => { backend => 'database' },
        users      => { backend => 'database', include_standard_fields => [] },
        components => {
            widgets => {
                class          => 'Fake::ListComponents::Available', dir => 'widgets',
                optional       => 1,
                accessor_name  => 'gadgets',
                retry_attempts => 2,
                min_version    => 'v1.0.0',
            },
            broken => {
                class    => 'Fake::ListComponents::Unavailable', dir => 'broken',
                optional => 1,
            },
        },
    });
    ok $build->{success}, 'build succeeds' or diag $build->{message};

    my $open = Concierge->open_desk($desk_dir);
    ok $open->{success}, 'open_desk succeeds overall' or diag $open->{message};
    my $concierge2 = $open->{concierge};

    $concierge2->add_user({ user_id => 'admin1', moniker => 'Admin', password => 'adminpass1' });
    Concierge::Desk::Setup::bootstrap_administrator($desk_dir, 'admin1');
    my $admin = $concierge2->login_user({ user_id => 'admin1', password => 'adminpass1' })->{user};

    my $result = $concierge2->list_components($admin);
    ok $result->{success}, 'administrator can list components' or diag $result->{message};

    my $gadgets = $result->{added}{gadgets};
    ok $gadgets, 'reported under accessor_name, not the raw components.$name key';
    ok !exists $result->{added}{widgets}, 'raw components.$name key is not also used as the reported key';
    is $gadgets->{class}, 'Fake::ListComponents::Available', 'class reported';
    is $gadgets->{state}, 'available', 'state reported as available';
    is "$gadgets->{version}", 'v2.0.0', 'version reported via $class->VERSION';
    is $gadgets->{optional}, 1, 'optional config reported';
    is $gadgets->{retry_attempts}, 2, 'retry_attempts config reported';
    is $gadgets->{min_version}, 'v1.0.0', 'min_version config reported';
    ok !exists $gadgets->{payload}, 'payload is never exposed, even to an administrator';
    ok !exists $gadgets->{dir}, 'storage dir is never exposed';

    my $broken = $result->{added}{broken};
    ok $broken, 'the non-overridden component is reported under its plain components.$name key';
    is $broken->{state}, 'unavailable', 'failed optional component reports state unavailable';
    ok !exists $broken->{payload}, 'payload is never exposed for the unavailable component either';

    ok !exists $result->{core}{auth}{auth_args}, 'core.auth never exposes auth_args';
};

done_testing;
