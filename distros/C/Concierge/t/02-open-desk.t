#!/usr/bin/env perl
use v5.36;
use lib 'lib';
use Test2::V0;
use File::Temp qw(tempdir);
use JSON::PP qw(decode_json encode_json);
use DBI;

use Concierge::Desk::Setup;
use Concierge;

# Create temporary desk for testing
my $test_dir = tempdir(CLEANUP => 1);

# Build desk first
my $build = Concierge::Desk::Setup::build_quick_desk(
    $test_dir,
    ['field1'],
);
ok $build->{success}, 'desk built for testing';

subtest 'open_desk basic functionality' => sub {
    my $result = Concierge->open_desk($test_dir);

    ok $result->{success}, 'open_desk succeeds';
    isa_ok $result->{concierge}, ['Concierge'], 'returns Concierge object';
    is $result->{concierge}{desk_location}, $test_dir, 'desk_location set correctly';
};

subtest 'open_desk initializes components' => sub {
    my $result = Concierge->open_desk($test_dir);
    my $concierge = $result->{concierge};

    isa_ok $concierge->auth, ['Concierge::Auth::Pwd'], 'auth component initialized';
    isa_ok $concierge->sessions, ['Concierge::Sessions'], 'sessions component initialized';
    isa_ok $concierge->users, ['Concierge::Users'], 'users component initialized';
};

subtest 'open_desk initializes the concierge store' => sub {
    my $result = Concierge->open_desk($test_dir);
    my $concierge = $result->{concierge};

    isa_ok $concierge->{db}, ['DBI::db'], 'db is a live DBI handle';
    ok lives { $concierge->{db}->do('SELECT 1 FROM user_keys') },
        'user_keys table exists';
    ok lives { $concierge->{db}->do('SELECT 1 FROM administrators') },
        'administrators table exists';
};

subtest 'open_desk fails for nonexistent directory' => sub {
    my $fake_dir = '/nonexistent/directory/path';

    like dies { Concierge->open_desk($fake_dir) },
        qr/./,
        'croaks for nonexistent directory';
};

subtest 'open_desk fails with invalid JSON config' => sub {
    use File::Spec;
    my $bad_dir = tempdir(CLEANUP => 1);
    Concierge::Desk::Setup::build_quick_desk($bad_dir);

    # Overwrite concierge.conf with invalid JSON
    my $conf_file = File::Spec->catfile($bad_dir, 'concierge.conf');
    open my $fh, '>', $conf_file or die "Cannot write: $!";
    print $fh 'this is not valid json {{{';
    close $fh;

    my $result = Concierge->open_desk($bad_dir);
    ok !$result->{success}, 'open_desk fails with invalid JSON';
    like $result->{message}, qr/invalid json/i, 'error mentions invalid JSON';
};

subtest 'open_desk dies for a pre-v0.5 desk (missing auth_backend)' => sub {
    use File::Spec;
    my $stale_dir = tempdir(CLEANUP => 1);
    Concierge::Desk::Setup::build_quick_desk($stale_dir);

    # Hand-corrupt concierge.conf to look like a desk built before the
    # v0.5 Auth backend factory: bare auth_file, no auth_backend/auth_args.
    my $conf_file = File::Spec->catfile($stale_dir, 'concierge.conf');
    open my $fh, '<', $conf_file or die "Cannot read: $!";
    local $/;
    my $config = decode_json(<$fh>);
    close $fh;
    delete $config->{auth_backend};
    delete $config->{auth_args};
    $config->{auth_file} = File::Spec->catfile($stale_dir, 'auth.pwd');

    open my $wfh, '>', $conf_file or die "Cannot write: $!";
    print $wfh encode_json($config);
    close $wfh;

    my $error = dies { Concierge->open_desk($stale_dir) };
    like $error, qr/must be built again/i,
        'error explains the desk must be rebuilt';
    like $error, qr/archive existing user data/i,
        'error explains user data will be archived';
    like $error, qr/delete session and any credential storage/i,
        'error explains session/credential storage will be deleted';
    like $error, qr/default built-in ID-password authentication/i,
        'error explains the default backend that will be installed';
    like $error, qr/POD/,
        'error points to POD for alternative auth approaches';
};

subtest 'open_desk dies for a pre-v0.14 desk (user_keys.json, no concierge.db)' => sub {
    use File::Spec;
    my $legacy_dir = tempdir(CLEANUP => 1);
    Concierge::Desk::Setup::build_quick_desk($legacy_dir);

    # Simulate a desk built before user_keys moved into concierge.db:
    # drop the SQLite store, leave only the old JSON file behind.
    unlink File::Spec->catfile($legacy_dir, $Concierge::CONCIERGE_DB_FILENAME);
    open my $fh, '>', File::Spec->catfile($legacy_dir, 'user_keys.json')
        or die "Cannot write: $!";
    print $fh '{}';
    close $fh;

    my $error = dies { Concierge->open_desk($legacy_dir) };
    like $error, qr/must be built again/i,
        'error explains the desk must be rebuilt';
    like $error, qr/concierge\.db/,
        'error names the new SQLite store';
    like $error, qr/user_keys\.json.*no longer read/is,
        'error explains the old file is no longer read';
};

subtest 'open_desk fails when the concierge store cannot be opened' => sub {
    use File::Spec;
    my $broken_dir = tempdir(CLEANUP => 1);
    Concierge::Desk::Setup::build_quick_desk($broken_dir);

    # Replace the valid concierge.db file with a directory of the same
    # name -- DBI->connect's attempt to open it as a SQLite file then
    # fails immediately, rather than succeeding and failing later.
    my $db_file = File::Spec->catfile($broken_dir, $Concierge::CONCIERGE_DB_FILENAME);
    unlink $db_file;
    mkdir $db_file or die "Cannot create directory at '$db_file': $!";

    my $result = Concierge->open_desk($broken_dir);
    ok !$result->{success}, 'open_desk fails instead of dying';
    like $result->{message}, qr/Cannot open concierge store/, 'message names the failure';
};

subtest 'open_desk fails when the concierge store schema cannot be initialized' => sub {
    my $test_dir = tempdir(CLEANUP => 1);
    Concierge::Desk::Setup::build_quick_desk($test_dir);

    # A chmod-0444 file was tried first to force this write to fail, but
    # that's environment-sensitive: CI runners commonly execute as root,
    # which bypasses Unix permission enforcement entirely (chmod still
    # sets the bits correctly, but root's writes succeed regardless), so
    # the schema-init step silently succeeded instead of failing under
    # CI. Overriding DBD::SQLite::db::do -- the package that actually
    # implements do() for SQLite handles, not the generic DBI::db -- to
    # fail one specific statement works everywhere, root or not.
    no warnings 'redefine';
    my $real_do = \&DBD::SQLite::db::do;
    local *DBD::SQLite::db::do = sub {
        my ($dbh, $sql, @rest) = @_;
        if ($sql =~ /CREATE TABLE IF NOT EXISTS administrators/) {
            $dbh->set_err(1, 'simulated schema init failure');
            return 0;
        }
        return $real_do->($dbh, $sql, @rest);
    };

    my $result = Concierge->open_desk($test_dir);
    ok !$result->{success}, 'open_desk fails instead of dying';
    like $result->{message}, qr/Cannot initialize concierge store schema/, 'message names the failure';
    like $result->{message}, qr/simulated schema init failure/, 'message includes the underlying DBI error';
};

subtest 'open_desk runs cleanup_sessions' => sub {
    # Create desk and add expired session manually (if needed)
    my $temp_dir = tempdir(CLEANUP => 1);

    Concierge::Desk::Setup::build_quick_desk($temp_dir);

    # Open desk - should run cleanup_sessions
    my $result = Concierge->open_desk($temp_dir);

    ok $result->{success}, 'open_desk with cleanup succeeds';
    # Cleanup runs without error (more detailed test in 06-cleanup-sync.t)
};

done_testing;
