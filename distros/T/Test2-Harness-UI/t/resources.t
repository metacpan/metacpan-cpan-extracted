# Test origin: AI
use Test2::V0;
use lib 't/lib';

use HTTP::Request::Common qw/GET/;
use Plack::Test;

use Test2::Harness::UI::Test qw/do_for_all_dbs/;
use Test2::Harness::UI::Test::Fixture qw/new_database add_run/;

# The resource routes take a run, or a host by id or name, and nothing else.

do_for_all_dbs {
    my ($db) = @_;

    my $config = new_database($db, 'resources');
    my $run    = add_run($config->orm)->{run_id};

    # The fixture's resource data is not in the shape the page renders.
    $config->orm->handle('resources')->delete;

    require Test2::Harness::UI;
    my $test = Plack::Test->create(Test2::Harness::UI->new(config => $config)->to_app);

    my $batch = $config->orm->handle('resource_batch')->one->field('resource_batch_id');
    is($test->request(GET("/resources/data/$run/$batch"))->code,             200, "A run");
    is($test->request(GET("/resources/data/host.example.com/$batch"))->code, 200, "A host by name");

    my $res = $test->request(GET("/resources/data/global/$batch"));
    is($res->code, 404, "'global' is not an id");
    like($res->decoded_content, qr/No run or host has this id or hostname/, "The 404 says what was looked for");
};

done_testing;
