# Test origin: AI
use Test2::V0;
use lib 't/lib';

use Test2::Util::UUID qw/gen_uuid/;

use Test2::Harness::UI::Test qw/do_for_all_dbs/;
use Test2::Harness::UI::Test::Fixture qw/new_database add_run/;
use Test2::Harness::UI::BackFill;

do_for_all_dbs {
    my ($db, $set) = @_;

    my $config = new_database($db, 'backfill');
    my $orm    = $config->orm;

    my $ids    = add_run($orm);
    my $filled = add_run($orm)->{run_id};
    my $before = $orm->handle('reporting')->where({run_id => $filled})->count;

    my $run_id = $ids->{run_id};
    $orm->handle('reporting')->where({run_id => $run_id})->delete;
    $orm->handle('runs')->where({run_id => $run_id})->update({duration => '1m:30s'});
    $orm->insert(
        events => {
            event_id   => lc gen_uuid(),
            job_key    => $ids->{job_key},
            event_ord  => 3,
            is_subtest => 1,
            nested     => 0,
            facets     => {
                assert => {pass        => 1,  details    => 'timed'},
                parent => {start_stamp => 10, stop_stamp => 12.5},
                hubs   => [{nested => 0}],
            },
        },
    );

    my $out = '';
    {
        open(my $fh, '>', \$out) or die "Could not open a string handle: $!";
        my $old = select($fh);
        my $ok  = eval { Test2::Harness::UI::BackFill->new(config => $config)->backfill_durations; 1 };
        my $err = $@;
        select($old);
        die $err unless $ok;
    }

    like($out, qr/Run $filled is already populated/, "A run with reporting rows is skipped");
    is($orm->handle('reporting')->where({run_id => $filled})->count, $before, "and keeps its rows");

    my @rows = map { [$_->field('job_key') // 'run', $_->field('subtest') // '', $_->field('duration') + 0, $_->field('pass'), $_->field('fail')] } $orm->handle('reporting')->where({run_id => $run_id})->all;
    is(
        [sort { "@$a" cmp "@$b" } @rows],
        [sort { "@$a" cmp "@$b" } ([$ids->{job_key}, '', 1.5, 0, 1], [$ids->{job_key}, 'timed', 2.5, 1, 0], ['run', '', 90, 0, 1])],
        "The run, its job with a test file, and the job's timed subtest get reporting rows",
    );
};

done_testing;
