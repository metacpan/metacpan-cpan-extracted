# Test origin: AI
use Test2::V0;
use lib 't/lib';

use DateTime;
use HTTP::Request::Common qw/GET/;
use Plack::Test;

use Test2::Harness::Util::JSON qw/decode_json/;
use Test2::Harness::UI::Test qw/do_for_all_dbs db_config/;

# Project durations: the longest time of each test file over the runs added in the last N days.

do_for_all_dbs {
    my ($db, $set) = @_;

    my $config = db_config($db);
    require Test2::Harness::UI::ORM;
    Test2::Harness::UI::ORM->build_schema(credentials => {dsn => $config->dbi_dsn, user => $config->dbi_user, pass => $config->dbi_pass});

    my $orm     = $config->orm;
    my %user    = map { $_ => $orm->insert(users => {username => $_})->field('user_id') } qw/alice bob/;
    my $project = $orm->insert(projects => {name => 'proj'});
    my %file    = map { $_ => $orm->insert(test_files => {filename => $_})->field('test_file_id') } qw{t/a.t t/b.t t/c.t t/d.t};

    my $job_id = 0;
    my $run    = sub {
        my ($user, $hours_ago, %durations) = @_;
        my $added = DateTime->now(time_zone => 'UTC')->subtract(hours => $hours_ago)->strftime('%Y-%m-%d %H:%M:%S');
        my $run   = $orm->insert(runs => {user_id => $user{$user}, project_id => $project->field('project_id'), status => 'complete', added => $added});
        for my $name (sort keys %durations) {
            $orm->insert(jobs => {job_id => sprintf('01234567-89ab-7def-8123-%012d', ++$job_id), job_try => 0, job_ord => $job_id, run_id => $run->field('run_id'), test_file_id => $file{$name}, status => 'complete', duration => $durations{$name}});
        }
    };

    $run->(alice => 20,  't/a.t' => 3,  't/b.t' => 20, 't/c.t' => 31);
    $run->(bob   => 44,  't/a.t' => 12, 't/b.t' => 5);
    $run->(alice => 68,  't/a.t' => 1,  't/c.t' => undef);
    $run->(alice => 240, 't/a.t' => 99, 't/d.t' => 50);

    is($project->durations(median => 1),                          {lookup => {'t/a.t' => 12, 't/b.t' => 20, 't/c.t' => 31}, sorted => ['t/c.t', 't/b.t', 't/a.t']}, "The longest time of each file over the last 7 days");
    is($project->durations,                                       {'t/a.t' => 'SHORT', 't/b.t' => 'MEDIUM', 't/c.t' => 'LONG'},                                     "Labelled by the longest time");
    is($project->durations(short => 13),                          {'t/a.t' => 'SHORT', 't/b.t' => 'MEDIUM', 't/c.t' => 'LONG'},                                     "short is a limit in seconds");
    is($project->durations(user => 'alice'),                      {'t/a.t' => 'SHORT', 't/b.t' => 'MEDIUM', 't/c.t' => 'LONG'},                                     "One user's runs");
    is($project->durations(user => 'bob', median => 1)->{lookup}, {'t/a.t' => 12, 't/b.t' => 5},                                                                    "The other user's runs");
    is($project->durations(user => 'nobody'),                     {},                                                                                               "An unknown user has no durations");
    is($project->durations(days => 30, median => 1)->{lookup},    {'t/a.t' => 99, 't/b.t' => 20, 't/c.t' => 31, 't/d.t' => 50},                                     "More days reach older runs");
    is($project->durations(days => 1, median => 1)->{lookup},     {'t/a.t' => 3, 't/b.t' => 20, 't/c.t' => 31},                                                     "Fewer days reach fewer runs");

    like(dies { $project->durations(days => $_) }, qr/'days' must be a whole number above 0/, "days '$_' is refused") for 0, -1, 'x', '1.5';

    require Test2::Harness::UI;
    my $test = Plack::Test->create(Test2::Harness::UI->new(config => $config)->to_app);
    my $json = sub {
        my ($path) = @_;
        my $res = $test->request(GET($path));
        is($res->code, 200, "$path: 200") or diag($res->decoded_content);
        return decode_json($res->decoded_content);
    };

    is($json->('/durations/proj?content-type=application/json'),                      $project->durations,                                         "The route");
    is($json->('/durations/proj/10/20?content-type=application/json'),                {'t/a.t' => 'MEDIUM', 't/b.t' => 'LONG', 't/c.t' => 'LONG'}, "The route with limits");
    is($json->('/durations/proj/median?content-type=application/json&days=30'),       $project->durations(days => 30, median => 1),                "The longest times, over 30 days");
    is($json->('/durations/proj/median/bob?content-type=application/json')->{sorted}, ['t/a.t', 't/b.t'],                                          "The longest times of one user");
    is($json->('/durations/proj?content-type=application/json&days=365'),             $project->durations(days => 365),                            "365 days is the most");

    for my $days ('0', '366', 'x', '', '-1', '1.5') {
        my $res = $test->request(GET("/durations/proj?content-type=application/json&days=$days"));
        is($res->code, 400, "days '$days' is a 400");
    }
};

done_testing;
