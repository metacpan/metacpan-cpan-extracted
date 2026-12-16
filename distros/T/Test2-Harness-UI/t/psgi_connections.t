# Test origin: AI

# The ORM pings a connection idle for its ping window, which this moves past by shifting time(). It must be in
# place before the ORM is compiled.
our $CLOCK;

BEGIN {
    $CLOCK              = 0;
    *CORE::GLOBAL::time = sub () { CORE::time() + $CLOCK }
}

use Test2::V0;
use lib 't/lib';

use HTTP::Request::Common qw/GET POST/;
use Plack::Test;
use Plack::Util;
use Time::HiRes ();
use Test2::Harness::Util::JSON qw/decode_json encode_json/;

use Test2::Harness::UI::Test qw/do_for_all_dbs/;
use Test2::Harness::UI::Test::Fixture qw/new_database add_run/;

# The PSGI apps keep one connection per worker process. It must stay the same one across requests, no request
# may use rows an earlier one read, and a dropped connection may fail only one request.

my %IDS = (
    PostgreSQL => sub { $_[0]->selectcol_arrayref('SELECT pid FROM pg_stat_activity WHERE datname = current_database() AND pid <> pg_backend_pid()') },
    MySQL      => sub { $_[0]->selectcol_arrayref('SELECT id FROM information_schema.processlist WHERE db = DATABASE() AND id <> CONNECTION_ID()') },
);
$IDS{MariaDB} = $IDS{MySQL};

my %KILL = (
    PostgreSQL => sub { $_[0]->do('SELECT pg_terminate_backend(?)', undef, $_[1]) },
    MySQL      => sub { $_[0]->do('KILL ' . int($_[1])) },
);
$KILL{MariaDB} = $KILL{MySQL};

do_for_all_dbs {
    my ($db, $set) = @_;
    my $ids = $IDS{$set->{family}} or skip_all "$set->{family} has no connection list";

    # The server ends the session after the kill returns, so wait for it to be gone.
    my $kill = sub {
        my ($dbh, $id) = @_;
        $KILL{$set->{family}}->($dbh, $id);
        for (1 .. 100) {
            return unless grep { $_ == $id } @{$ids->($dbh)};
            Time::HiRes::sleep(0.05);
        }
        die "Session $id did not end";
    };

    my $config  = new_database($db, 'psgi');
    my $orm     = $config->orm;
    my $run     = add_run($orm);
    my $running = add_run($orm, status => 'running');

    local $ENV{HARNESS_UI_DSN} = $config->dbi_dsn;
    my $app = Plack::Util::load_psgi('share/psgi/test.psgi');

    my $test = Plack::Test->create($app);

    my $dbh    = $config->connect;
    my $get    = sub { $test->request(GET "http://localhost$_[0]") };
    my $status = sub { decode_json($get->("/run/$run->{run_id}")->decoded_content)->{status} };

    is($ids->($dbh), [],         "The app connects on its first request");
    is($status->(),  'complete', "GET /run/:id");
    my $worker = $ids->($dbh);
    is(@$worker, 1, "The app opened one connection");

    for (1 .. 10) {
        for my $path ("/run/$run->{run_id}", "/poll/$run->{run_id}", "/job/$run->{job_key}", '/query/projects', '/no/such/route') {
            my $res = $get->($path);
            ok($res->code == 200 || $res->code == 404, "GET $path") or diag($res->decoded_content);
        }
    }
    is($ids->($dbh), $worker, "50 requests use the same connection");

    $orm->handle('runs')->where({run_id => $run->{run_id}})->update({status => 'broken'});
    is($status->(), 'broken', "A request reads the run again instead of using a row an earlier request read");

    $kill->($dbh, $worker->[0]);
    my $res;
    like(warning { $res = $get->("/run/$run->{run_id}") }, qr/terminating connection|gone away|lost connection/i, "The failed request is reported");
    is($res->code,  500,      "The request after the connection was dropped fails");
    is($status->(), 'broken', "The next request connects again");
    $worker = $ids->($dbh);
    is(@$worker, 1, "The app has one connection again");

    # The browser polls between requests, so a connection can be dropped while a page waits for its next poll.
    my $first = decode_json($test->request(POST("/poll/$running->{run_id}"))->decoded_content);
    my $body  = encode_json({map { ($_ => {since => $first->{$_}->{since}, track => $first->{$_}->{track}}) } qw/run job/});
    my %polls = (
        'run view'   => sub { $test->request(POST("/poll/$running->{run_id}",                     Content_Type => 'application/json', Content => $body)) },
        'job view'   => sub { $test->request(POST("/poll/$running->{run_id}/$running->{job_key}", Content_Type => 'application/json', Content => '{"event":{"since":0}}')) },
        'run list'   => sub { $test->request(POST('/poll/proj',                                   Content_Type => 'application/json', Content => encode_json({run => $first->{run}}))) },
        'older page' => sub { $test->request(GET('/poll/proj?before=999999999&count=1')) },
    );

    for my $name (sort keys %polls) {
        my $poll = $polls{$name};
        is($poll->()->code, 200, "$name: polls");

        $kill->($dbh, $ids->($dbh)->[0]);
        my $res;
        like(warning { $res = $poll->() }, qr/terminating connection|gone away|lost connection/i, "$name: the failed poll is reported");
        is($res->code,      500, "$name: the poll inside the ping window after the connection was dropped fails");
        is($poll->()->code, 200, "$name: the next poll connects again");
        is(@{$ids->($dbh)}, 1,   "$name: on one new connection");

        $kill->($dbh, $ids->($dbh)->[0]);
        $CLOCK += Test2::Harness::UI::Config::PING_AFTER() + 1;
        is($poll->()->code, 200, "$name: after the ping window, a poll pings and connects again without failing");
        is(@{$ids->($dbh)}, 1,   "$name: on one new connection");
    }
};

done_testing;
