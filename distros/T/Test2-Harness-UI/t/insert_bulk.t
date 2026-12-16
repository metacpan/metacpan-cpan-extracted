# Test origin: AI
use Test2::V0;
use lib 't/lib';

use DateTime;
use Test2::Util::UUID qw/gen_uuid/;
use Test2::Harness::UI::Test qw/do_for_all_dbs db_config/;

# Coverage, event, reporting, binary, and field rows go to the database
# through RunProcessor::insert_bulk(): multi-row INSERT statements in one
# transaction. This checks what arrives, that rows with differing fields are
# written with NULL for what they lack, that a failure rolls every statement
# back, and that a duplicate key falls back to replaying the rows in chunks so
# the rest still land.

do_for_all_dbs {
    my ($db) = @_;

    my $config = db_config($db);
    require Test2::Harness::UI::ORM;
    require Test2::Harness::UI::RunProcessor;
    Test2::Harness::UI::ORM->build_schema(credentials => {dsn => $config->dbi_dsn, user => $config->dbi_user, pass => $config->dbi_pass});

    my $orm     = $config->orm;
    my $limit   = $orm->connection->dialect->bind_limit;
    my $project = $orm->insert(projects => {name     => 'test'});
    my $user    = $orm->insert(users    => {username => 'root'});
    my $run     = $orm->insert(
        runs => {
            mode       => 'complete',
            buffer     => 'none',
            status     => 'pending',
            user_id    => $user->field('user_id'),
            project_id => $project->field('project_id'),
        }
    );

    my $processor = Test2::Harness::UI::RunProcessor->new(run => $run, config => $config);
    my $run_id    = $run->field('run_id');

    my $job_key = gen_uuid();
    $orm->insert(jobs => {job_key => $job_key, job_id => gen_uuid(), job_ord => 1, run_id => $run_id});

    my $statements = sub {
        my ($code) = @_;
        my $count = 0;
        no warnings 'redefine';
        my $orig = \&DBI::st::execute;
        local *DBI::st::execute = sub { $count++; goto &$orig };
        $code->();
        return $count;
    };

    my $event = sub { +{event_id => gen_uuid(), job_key => $job_key, event_ord => $_[0]} };
    my $count = sub { $orm->handle($_[0])->where($_[1] // {})->count };

    subtest run_coverage => sub {
        $processor->add_run_coverage({
            files => {
                'lib/A.pm' => {
                    'a' => {'t/a.t' => ['*'], 't/b.t' => [{subtest => 'x'}]},
                    '*' => {'t/a.t' => ['*']},
                },
                'lib/B.pm' => {
                    'b' => {'t/b.t' => ['*']},
                },
            },
            testmeta => {
                't/a.t' => {manager => 'Manager'},
                't/b.t' => {},
            },
        });

        is($count->('coverage'), 4, "Four rows");
        ok($orm->find(runs => $run_id)->field('has_coverage'), "The run knows it has coverage");

        my @rows = sort { $a->{test_file} cmp $b->{test_file} || $a->{source_file} cmp $b->{source_file} || $a->{source_sub} cmp $b->{source_sub} }
            map { $_->human_fields } $orm->handle('coverage')->all;

        is(
            \@rows,
            [
                {test_file => 't/a.t', source_file => 'lib/A.pm', source_sub => '*', manager => 'Manager', metadata => ['*']},
                {test_file => 't/a.t', source_file => 'lib/A.pm', source_sub => 'a', manager => 'Manager', metadata => ['*']},
                {test_file => 't/b.t', source_file => 'lib/A.pm', source_sub => 'a', manager => undef,     metadata => ['*']},
                {test_file => 't/b.t', source_file => 'lib/B.pm', source_sub => 'b', manager => undef,     metadata => ['*']},
            ],
            "Rows carry the names, the manager, and the metadata, which is only kept with a manager"
        );
    };

    subtest job_coverage => sub {
        my $job = $processor->get_job(job_id => gen_uuid(), queue => {rel_file => 't/c.t'});

        my @sql;
        {
            no warnings 'redefine';
            my $orig = \&DBI::st::execute;
            local *DBI::st::execute = sub { push @sql => $_[0]->{Statement}; goto &$orig };
            $processor->add_job_coverage($job, {manager => 'Manager', files => {'lib/C.pm' => {'c' => ['*']}}});
        }
        is([grep { m/test_files/ } @sql], [], "Without a test name, the row uses the job's test file, from the processor's cache");

        my ($row) = map { $_->human_fields } $orm->handle('coverage')->where({job_key => $job->{job_key}})->all;
        is($row, {test_file => 't/c.t', source_file => 'lib/C.pm', source_sub => 'c', manager => 'Manager', metadata => ['*']}, "The row names the job's file");
    };

    subtest one_statement => sub {
        my @rows  = map { $event->($_) } 1 .. 150;
        my $width = keys %{$rows[0]};

        my $ran = $statements->(sub { $processor->insert_bulk(events => \@rows) });
        is($ran,                                      int((150 * $width - 1) / $limit) + 1, "150 rows take as few statements as the bind limit allows");
        is($count->('events', {job_key => $job_key}), 150,                                  "All rows landed");

        $orm->handle('events')->delete;
    };

    subtest events => sub {
        my $stamp = DateTime->from_epoch(epoch => 1758475500.25, time_zone => 'UTC');

        my ($a, $b, $c) = map { gen_uuid() } 1 .. 3;
        $processor->insert_bulk(
            events => [
                {%{$event->(1)}, event_id => $a, stamp => $stamp, facets   => '{"x":1}', facets_line => 5},
                {%{$event->(2)}, event_id => $b, stamp => $stamp, orphan   => '{"y":2}', parent_id   => $a, nested => 1},
                {%{$event->(3)}, event_id => $c, stamp => undef,  trace_id => $a},
            ]
        );

        my ($ea, $eb, $ec) = map { $orm->find(events => $_) } $a, $b, $c;

        is($ea->field('facets'),                     {x => 1},   "JSON text is stored as given");
        is($ea->field('facets_line'),                5,          "A field only some rows have");
        is($ea->field('orphan'),                     undef,      "A field this row lacks is NULL");
        is($ea->field('parent_id'),                  undef,      "No parent");
        is($ea->field('stamp')->datetime_ref->epoch, 1758475500, "A DateTime is written as a timestamp");

        is($eb->field('orphan'),       {y => 2}, "The other JSON field");
        is(lc $eb->field('parent_id'), lc $a,    "A UUID field");
        is($eb->field('nested'),       1,        "A plain value");

        is($ec->field('stamp'),       undef, "A NULL stamp");
        is(lc $ec->field('trace_id'), lc $a, "trace_id is a UUID too");
    };

    subtest reporting => sub {
        my $event_id = $orm->handle('events')->one->field('event_id');

        my %mixin = (
            user_id    => $user->field('user_id'),
            run_id     => $run_id,
            run_ord    => $orm->find(runs => $run_id)->field('run_ord'),
            project_id => $project->field('project_id'),
            job_try    => 0,
            job_key    => $job_key,
        );

        $processor->insert_bulk(
            reporting => [
                {reporting_id => gen_uuid(), duration => 1.5, pass => 1, fail => 0, abort => 0, retry => 0, %mixin},
                {reporting_id => gen_uuid(), duration => 0.5, pass => 0, fail => 1, abort => 0, retry => 0, subtest => 'foo', event_id => $event_id, %mixin},
            ]
        );

        is($count->('reporting'), 2, "Two rows");

        my $sub = $orm->handle('reporting')->where({subtest => 'foo'})->first;
        is(lc $sub->field('event_id'), lc $event_id, "event_id carried over");
        is($sub->field('duration'),    0.5,          "duration");

        my $top = $orm->handle('reporting')->where({subtest => undef})->first;
        is($top->field('event_id'), undef, "event_id is NULL where the row did not name it");
    };

    subtest duplicate => sub {
        my $dup  = $event->(1000);
        my @rows = map { $event->($_) } 1001 .. 1150;
        $processor->insert_bulk(events => [$dup]);

        my $before = $count->('events');

        # The duplicate is the 120th row. The first attempt fails as a whole.
        # Then the first 100 rows are replayed in one statement. The chunk of
        # the 51 after them fails, so those go in one at a time.
        my @warnings;
        my $ran = $statements->(sub {
            local $SIG{__WARN__} = sub { push @warnings => $_[0] };
            $processor->insert_bulk(events => [@rows[0 .. 118], $dup, @rows[119 .. 149]]);
        });

        is($count->('events'), $before + 150, "Every row that was not a duplicate went in");
        is(scalar(@warnings),  1,             "One warning, the duplicate itself was skipped silently");
        like($warnings[0], qr/Duplicate found.*Inserting into 'events' in chunks/s, "The fallback announced itself");
        unlike($warnings[0], qr/for Statement/, "The warning does not carry the statement and every bind value");

        my $width = keys %$dup;
        my $per   = sub { int(($_[0] * $width - 1) / $limit) + 1 };
        is($ran, $per->(151) + $per->(100) + $per->(51) + 51, "Only the chunk with the duplicate went in a row at a time");
    };

    subtest fatal => sub {
        my $dup    = $event->(2000);
        my $before = $count->('events');
        $processor->insert_bulk(events => [$dup]);

        my $err = dies {
            local $SIG{__WARN__} = sub { 1 };
            $processor->insert_bulk(events => [$dup, {%{$event->(2001)}, job_key => gen_uuid()}]);
        };
        ok($err, "A non-duplicate error during the replay is fatal");
        unlike("$err", qr/unique|duplicate/i, "It is the real error, not the duplicate");
        is($count->('events'), $before + 1, "The bad row was not written");
    };

    subtest binaries_and_fields => sub {
        my $event_id = $orm->handle('events')->one->field('event_id');
        my $bytes    = join '' => map { chr } 0 .. 255;

        $processor->insert_bulk(binaries => [{binary_id => gen_uuid(), event_id => $event_id, filename => 'x.png', data => $bytes, is_image => 1, description => undef}]);
        is($orm->handle('binaries')->one->field('data'), $bytes, "Binary data is stored as bytes");

        $processor->add_run_fields([{name => 'a', details => 'A', data => {x => 1}}, {name => 'b', link => 'http://x'}]);
        is(
            [map { [$_->field('name'), $_->field('details'), $_->field('link'), $_->field('data')] } $orm->handle('run_fields')->order_by('name')->all],
            [['a', 'A', undef, {x => 1}], ['b', 'b', 'http://x', undef]],
            "Run fields with differing fields"
        );
    };

    subtest empty => sub {
        ok(lives { $processor->insert_bulk(coverage => []) },    "Nothing to do with no rows");
        ok(lives { $processor->insert_bulk(coverage => undef) }, "Nothing to do with no list");
    };
};

done_testing;
