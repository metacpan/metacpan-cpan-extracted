# Test origin: AI
use Test2::V0;
use lib 't/lib';

use HTTP::Request::Common qw/POST/;
use Plack::Test;

use Test2::Harness::Util::JSON qw/decode_json encode_json/;
use Test2::Harness::UI::Test qw/do_for_all_dbs db_config/;

# Project statistics over the last N runs or a date range, with and without a user filter.

do_for_all_dbs {
    my ($db, $set) = @_;

    my $config = db_config($db);
    require Test2::Harness::UI::ORM;
    Test2::Harness::UI::ORM->build_schema(credentials => {dsn => $config->dbi_dsn, user => $config->dbi_user, pass => $config->dbi_pass});

    my $orm   = $config->orm;
    my $alice = $orm->insert(users    => {username => 'alice'})->field('user_id');
    my $bob   = $orm->insert(users    => {username => 'bob'})->field('user_id');
    my $pid   = $orm->insert(projects => {name     => 'proj'})->field('project_id');
    my $other = $orm->insert(projects => {name     => 'other'})->field('project_id');

    # Oldest first, a day apart. A run without reporting rows still counts as a run, it just lists nothing. The
    # reporting rows of r2 and r6 carry another database's run_ord, as an older Sync wrote them: r2's sorts above every
    # run and r6's equals r1's. Windows and counts go by run, so neither changes the results.
    my (%name, %ord);
    for my $spec ([r1 => $alice, $pid, 1], [r2 => $bob, $pid, 1], [r3 => $alice, $other, 1], [r4 => $alice, $pid, 1], [r5 => $alice, $pid, 0], [r6 => $bob, $pid, 1]) {
        my ($n, $user_id, $project_id, $reports) = @$spec;
        my ($day) = $n =~ m/(\d)/;
        my $run = $orm->insert(runs => {user_id => $user_id, project_id => $project_id, status => 'complete', added => "2024-01-0$day 10:00:00"});
        $name{$run->field('run_id')} = $n;
        $ord{$n} = $run->field('run_ord');
        next unless $reports;
        my $run_ord = $n eq 'r2' ? $ord{r1} + 1000 : $n eq 'r6' ? $ord{r1} : $ord{$n};
        $orm->insert(reporting => {project_id => $project_id, run_id => $run->field('run_id'), user_id => $user_id, run_ord => $run_ord, duration => 1, pass => 1, fail => 0});
    }

    require Test2::Harness::UI;
    my $test = Plack::Test->create(Test2::Harness::UI->new(config => $config)->to_app);

    my $lists = sub {
        my (@stats) = @_;
        my $res = $test->request(POST('/project/proj/stats', Content => encode_json([map { {type => 'run_list', %$_} } @stats])));
        is($res->code, 200, "stats: 200") or diag($res->decoded_content);
        my @got = map { decode_json($_) } grep { m/\S/ } split m/\n/, $res->decoded_content;
        is([map { $_->{error} } @got], [(undef) x @stats], "no errors");
        return [
            map {
                [map { $name{$_->{run_id}} } @{$_->{runs}}]
            } @got
        ];
    };

    is(
        $lists->({n => 1}, {n => 2}, {n => 3}, {n => 10}),
        [[qw/r6/], [qw/r6/], [qw/r6 r4/], [qw/r6 r4 r2 r1/]],
        "The last N runs of the project, counting r5 that has no reporting rows",
    );

    is(
        $lists->({n => 1, users => [$alice]}, {n => 2, users => [$alice]}, {n => 10, users => [$alice]}),
        [[], [qw/r4/], [qw/r4 r1/]],
        "The last N runs of the user in the project, counted the same way",
    );

    is($lists->({n => 2, users => [$alice, $bob]}), [[qw/r6/]], "The last N runs of either user");
    is($lists->({n => 2, users => [$other]}),       [[]],       "Nothing for a user without runs");

    is(
        $lists->({start_date => '01/02/2024', end_date => '01/04/2024'}, {start_date => '01/05/2024', end_date => '01/05/2024'}),
        [[qw/r4 r2/], []],
        "A date range holds the project's runs added in it",
    );

    my $res       = $test->request(POST('/project/proj/stats', Content => encode_json([{type => 'user_summary'}])));
    my ($summary) = map { decode_json($_) } grep    { m/\S/ } split m/\n/, $res->decoded_content;
    my %pairs     = map { @$_ == 2 ? @$_ : () } map { @$_ } @{$summary->{pair_sets} // []};
    is($pairs{'Total runs'}, 4, "The summary counts each run once, by run_id");
};

done_testing;
