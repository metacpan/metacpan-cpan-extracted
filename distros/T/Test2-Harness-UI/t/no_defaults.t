# Test origin: AI
use Test2::V0;
use lib 't/lib';

use Test2::Util::UUID qw/gen_uuid/;

use Test2::Harness::UI::Test qw/do_for_all_dbs/;
use Test2::Harness::UI::Test::Fixture qw/new_database/;
use Test2::Harness::UI::Sync;
use Test2::Harness::Renderer::UIDB;

# An older MySQL schema declared no default for these columns. On a server not in strict mode, an insert that
# leaves one out stores the first value of the enum, so the UI must always set these columns.
my @NO_DEFAULT = ([users => 'role'], [api_keys => 'status'], [runs => 'status'], [runs => 'mode'], [jobs => 'status']);

do_for_all_dbs {
    my ($db, $set) = @_;

    skip_all "Only MySQL and MariaDB schemas lacked the defaults" unless $set->{family} =~ m/^(?:MySQL|MariaDB)$/;

    my $config = new_database($db, 'no_defaults');

    my $root = $db->connect('quickdb');
    $root->do(q{SET GLOBAL sql_mode = 'NO_ENGINE_SUBSTITUTION'});
    $root->do("ALTER TABLE no_defaults.$_->[0] ALTER COLUMN $_->[1] DROP DEFAULT") for @NO_DEFAULT;

    my $orm  = $config->orm;
    my $role = sub { $orm->handle('users')->where({username => $_[0]})->one->field('role') };

    $orm->insert(users => {username => 'unset'});
    is($role->('unset'), 'admin', "Without a default, a role left out becomes 'admin'");

    subtest uidb_renderer => sub {
        my $run_id   = gen_uuid();
        my $renderer = bless {config => $config, project => 'proj', user => 'renderer', settings => bless({}, 'Mock::Settings'), links => ''}, 'Test2::Harness::Renderer::UIDB';

        $renderer->render_event({event_id => gen_uuid(), facet_data => {harness_run => {run_id => $run_id}}});
        $renderer->finish;

        is($role->('renderer'),                        'user', "The renderer creates its user with the 'user' role");
        is($orm->find(runs => $run_id)->field('mode'), 'qvfd', "and its run with the mode yath gave");
    };

    subtest sync => sub {
        Test2::Harness::UI::Sync->new->get_or_create_id({}, $orm, users => 'user_id', username => 'synced');
        is($role->('synced'), 'user', "Sync creates a missing user with the 'user' role");
    };
};

done_testing;

package Mock::Settings;
sub prefix { bless {}, 'Mock::Settings::YathUIDB' }
sub yathui { bless {}, 'Mock::Settings::YathUI' }

package Mock::Settings::YathUIDB;
sub buffering      { 'job' }
sub flush_interval { undef }

package Mock::Settings::YathUI;
sub mode { 'qvfd' }
