# Test origin: AI
use Test2::V0;
use lib 't/lib';

use DateTime;
use HTTP::Message::PSGI qw/req_to_psgi/;
use HTTP::Request::Common qw/GET/;

use Test2::Harness::UI::Test qw/do_for_all_dbs/;
use Test2::Harness::UI::Test::Fixture qw/new_database/;

# A request writes its session host's accessed time only when the stored one is from an earlier day.

do_for_all_dbs {
    my ($db) = @_;

    my $config = new_database($db, 'session_accessed');
    my $orm    = $config->orm;

    require Test2::Harness::UI::Request;

    my $session = $orm->insert(sessions => {active => 1})->field('session_id');
    my $request = sub {
        my $env = req_to_psgi(GET('/', Cookie => "id=$session", 'User-Agent' => 'agent'));
        $orm->clear_cache;
        return Test2::Harness::UI::Request->new(env => $env, config => $config)->session_host->field('session_host_id');
    };
    my $accessed = sub {
        my ($id) = @_;
        $orm->clear_cache;
        return $orm->find(session_hosts => $id)->field('accessed')->datetime->set_time_zone('UTC');
    };
    my $set = sub {
        my ($id, $when) = @_;
        $orm->handle('session_hosts')->where({session_host_id => $id})->update({accessed => $when});
    };

    my $host  = $request->();
    my $today = DateTime->now(time_zone => 'UTC')->truncate(to => 'day');

    $set->($host, $today->clone->subtract(days => 2));
    $request->();
    is($accessed->($host)->ymd, $today->ymd, "The first request of a day writes the day");

    $set->($host, $today);
    $request->();
    is($accessed->($host)->hms, '00:00:00', "A later request the same day writes nothing");
};

done_testing;
