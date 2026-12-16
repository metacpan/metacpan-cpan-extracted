# Test origin: AI
use Test2::V0;
use lib 't/lib';
use lib 't/integration/coverage/lib';

use List::Util qw/shuffle/;
use Test2::Util::UUID qw/gen_uuid/;
use Test2::Harness::Util::JSON qw/encode_canon_json/;
use Test2::Harness::Log::CoverageAggregator::ByTest;
use Test2::Harness::UI::Test qw/do_for_all_dbs db_config/;

# coverage_data() reads a run's coverage in pages of test files, with no joins. yath must select the same test files and
# subtests as with the old single joined query, for any set of changed files and subs. The old query let the database
# order a retry's rows (one test, source file, and sub from more than one job), and the last row won. The new code
# takes the union of their metadata, so for a retry each test file runs the union of the subtests the old orders would
# select, and runs whole only if every old order runs it whole.

my $MANAGER   = 'Manager';
my $BYTEST    = 'Test2::Harness::Log::CoverageAggregator::ByTest';
my @SOURCES   = ('lib/A.pm', 'lib/B.pm', 'lib/C.pm', 'lib/Bulk.pm');
my @BULK_SUBS = map { "bulk$_" } 1 .. 400;

my %SUBS = (
    'lib/A.pm'    => ['a1', 'a2', '*', '<>'],
    'lib/B.pm'    => ['b1', 'b2', '*'],
    'lib/C.pm'    => ['c1', '<>'],
    'lib/Bulk.pm' => \@BULK_SUBS,
);

sub st {
    map { {subtest => $_} } @_;
}

# [test, job, manager, source, sub, metadata]. job is a name for a job_key, or undef for run coverage. With no
# manager the metadata is NULL, as the importer writes it.
my @PLAIN = (
    ['t/m1.t', 'j1', 1, 'lib/A.pm', 'a1', [st('s1', 's2')]],
    ['t/m1.t', 'j1', 1, 'lib/A.pm', '*',  ['*']],
    ['t/m1.t', 'j1', 1, 'lib/A.pm', '<>', [st('s3')]],
    ['t/m1.t', 'j1', 1, 'lib/B.pm', 'b1', [st('s2')]],
    ['t/m1.t', 'j1', 1, 'lib/C.pm', 'c1', ['*', st('s4')]],

    ['t/m2.t', 'j2', 1, 'lib/A.pm', 'a2', [st('s1')]],
    ['t/m2.t', 'j2', 1, 'lib/B.pm', '*',  [st('s5')]],
    ['t/m2.t', 'j2', 1, 'lib/B.pm', 'b2', ['*']],

    ['t/plain.t', 'j3', 0, 'lib/A.pm', 'a1', undef],
    ['t/plain.t', 'j3', 0, 'lib/B.pm', 'b1', undef],
    ['t/plain.t', 'j3', 0, 'lib/C.pm', '<>', undef],

    ['t/run.t', undef, 1, 'lib/A.pm', 'a1', [st('s6')]],
    ['t/run.t', undef, 1, 'lib/C.pm', 'c1', [st('s7')]],

    ['t/run_plain.t', undef, 0, 'lib/B.pm', 'b2', undef],
);

# 30 tests over 400 subs each: 12000 rows, more than one page.
for my $i (1 .. 30) {
    my $test    = sprintf('t/bulk/%02d.t', $i);
    my $managed = $i % 2;
    push @PLAIN => map { [$test, "bulk$i", $managed, 'lib/Bulk.pm', $_, $managed ? [st("t$i", "u$_")] : undef] } @BULK_SUBS;
    push @PLAIN => [$test, "bulk$i", $managed, 'lib/A.pm', 'a2', $managed ? [st("t$i")] : undef];
}

my @RETRY = (
    # Both tries managed, with different subtests for one sub and the same for another.
    ['t/r1.t', 'k1', 1, 'lib/A.pm', 'a1', [st('s1')]],
    ['t/r1.t', 'k2', 1, 'lib/A.pm', 'a1', [st('s2')]],
    ['t/r1.t', 'k1', 1, 'lib/A.pm', '*',  ['*', st('s1')]],
    ['t/r1.t', 'k2', 1, 'lib/A.pm', '*',  ['*', st('s1')]],
    ['t/r1.t', 'k2', 1, 'lib/B.pm', 'b1', [st('s3')]],

    # Job coverage and run coverage (no job) for the same sub.
    ['t/r3.t', 'k5',  1, 'lib/C.pm', 'c1', [st('s4')]],
    ['t/r3.t', undef, 1, 'lib/C.pm', 'c1', [st('s5')]],
    ['t/r3.t', 'k5',  1, 'lib/C.pm', '<>', [st('s4')]],

    # A retry of a test with no manager.
    ['t/r5.t', 'k8', 0, 'lib/B.pm', 'b2', undef],
    ['t/r5.t', 'k9', 0, 'lib/B.pm', 'b2', undef],

    # Tries that agree.
    ['t/r8.t', 'k11', 1, 'lib/A.pm', 'a1', [st('s1')]],
    ['t/r8.t', 'k12', 1, 'lib/A.pm', 'a1', [st('s1')]],
    ['t/r8.t', 'k12', 1, 'lib/B.pm', 'b1', [st('s2')]],

    # A managed try covering only code outside subtests, and one covering a subtest.
    ['t/r9.t', 'k13', 1, 'lib/C.pm', 'c1', ['*']],
    ['t/r9.t', 'k14', 1, 'lib/C.pm', 'c1', [st('s3')]],
    ['t/r9.t', 'k13', 1, 'lib/B.pm', 'b2', [st('s4')]],

    # Not retried.
    ['t/r6.t', 'k10', 1, 'lib/A.pm', 'a1', [st('s1', 's9')]],
);

# Settings as yath gives them: no finder, or a finder that leaves out loads ('*') or opens ('<>').
my @SETTINGS = (
    ['no finder', mock({}, add => [check_prefix => sub { 0 }])],
    map {
        my ($loads, $opens) = @$_;
        my $finder = mock({}, add => [changes_exclude_loads => sub { $loads }, changes_exclude_opens => sub { $opens }]);
        ["exclude loads $loads opens $opens", mock({}, add => [check_prefix => sub { 1 }, finder => sub { $finder }])];
    } [1, 0],
    [0, 1],
    [1, 1],
);

do_for_all_dbs {
    my ($db, $set) = @_;

    my $config = db_config($db);
    require Test2::Harness::UI::ORM;
    Test2::Harness::UI::ORM->build_schema(credentials => {dsn => $config->dbi_dsn, user => $config->dbi_user, pass => $config->dbi_pass});

    my $orm = $config->orm;
    my $ids = names($orm);

    my $plain = add_run($orm, $ids, \@PLAIN);
    my $retry = add_run($orm, $ids, \@RETRY);

    my $old_plain = [old_coverage_data(old_rows($plain))];
    is([$plain->coverage_data], $old_plain, "Without retries the output is the old output, in the same order");
    is(scalar(@$old_plain),     35,         "Every test of the run is there");

    my $iter = $plain->coverage_data(iterator => 1);
    my @iterated;
    while (my $item = $iter->()) { push @iterated => $item }
    is(\@iterated, $old_plain, "The iterator returns the same");

    my @changes = change_sets();

    for my $case (['no retries' => $plain], ['retries' => $retry]) {
        my ($name, $run) = @$case;

        my @new  = $run->coverage_data;
        my @olds = map { [old_coverage_data(@$_)] } orders(old_rows($run));
        is([map { $_->{test} } @new], [map { $_->{test} } @{$olds[0]}], "$name: each test once, in the old order");

        my $bad = 0;
        for my $s (@SETTINGS) {
            my ($sname, $settings) = @$s;
            for my $changes (@changes) {
                my @want = map { selection($settings, $changes, @$_) } @olds;
                my $got  = selection($settings, $changes, @new);
                my $what = "$name, $sname, " . encode_canon_json($changes);

                next if is($got, union_subtests(@want), $what);
                diag("got: " . encode_canon_json($got) . "\nold orders: " . encode_canon_json(\@want)) unless $bad++;
            }
        }

        note("$name: " . scalar(@olds) . " old row orders");
    }

    # The retry rules, spelled out.
    my %retry = map { $_->{test} => $_ } $retry->coverage_data;
    is($retry{'t/r1.t'}->{files}->{'lib/A.pm'}->{a1},  bag { item $_ for st('s1', 's2'); end }, "A retry's metadata is the union");
    is($retry{'t/r1.t'}->{files}->{'lib/A.pm'}->{'*'}, ['*', st('s1')],                         "Each entry once");
    is($retry{'t/r1.t'}->{manager},                    $MANAGER,                                "A retried test keeps its manager");
    is($retry{'t/r3.t'}->{files}->{'lib/C.pm'}->{c1},  bag { item $_ for st('s4', 's5'); end }, "Job and run coverage merge");
    is($retry{'t/r5.t'}->{files}->{'lib/B.pm'}->{b2},  ['*'],                                   "A sub that the tries covered with no metadata gets '*'");
    is($retry{'t/r9.t'}->{files}->{'lib/C.pm'}->{c1},  bag { item $_ for '*', st('s3'); end },  "'*' joins the union");
};

done_testing;

sub names {
    my ($orm) = @_;
    my %ids;

    $ids{manager} = $orm->insert(coverage_manager => {package => $MANAGER})->field('coverage_manager_id');

    # Ids are made in creation order, so shuffling makes id order differ from name order.
    srand(42);
    my @tests = ((map { $_->[0] } @PLAIN, @RETRY));
    my %seen;
    $ids{test}{$_} = $orm->insert(test_files => {filename => $_})->field('test_file_id') for shuffle grep { !$seen{$_}++ } @tests;

    for my $source (shuffle @SOURCES) {
        $ids{source}{$source} = $orm->insert(source_files => {filename => $source})->field('source_file_id');
    }

    my %subs = map { $_ => 1 } map { @$_ } values %SUBS;
    $ids{sub}{$_} = $orm->insert(source_subs => {subname => $_})->field('source_sub_id') for shuffle sort keys %subs;

    $ids{user}    = $orm->insert(users    => {username => 'root'})->field('user_id');
    $ids{project} = $orm->insert(projects => {name     => 'proj'})->field('project_id');

    return \%ids;
}

sub add_run {
    my ($orm, $ids, $rows) = @_;

    my $run = $orm->insert(runs => {user_id => $ids->{user}, project_id => $ids->{project}, status => 'complete', has_coverage => 1});

    my (%jobs, $ord);
    for my $row (@$rows) {
        my ($test, $job) = @$row;
        next if !defined($job) || $jobs{$job};
        $jobs{$job} = $orm->insert(jobs => {job_id => lc(gen_uuid()), job_ord => ++$ord, run_id => $run->field('run_id'), test_file_id => $ids->{test}{$test}})->field('job_key');
    }

    $orm->insert_many(
        coverage => [
            map {
                my ($test, $job, $managed, $source, $sub, $meta) = @$_;
                {
                    run_id              => $run->field('run_id'),
                    test_file_id        => $ids->{test}{$test},
                    source_file_id      => $ids->{source}{$source},
                    source_sub_id       => $ids->{sub}{$sub},
                    coverage_manager_id => $managed      ? $ids->{manager} : undef,
                    job_key             => defined($job) ? $jobs{$job}     : undef,
                    metadata            => $meta,
                }
            } @$rows
        ],
    );

    return $run;
}

# The rows of the old joined query, in its order.
sub old_rows {
    my ($run) = @_;

    return map {
        my $manager = $_->row('coverage_manager');
        {
            test     => $_->row('test_file')->field('filename'),
            source   => $_->row('source_file')->field('filename'),
            sub      => $_->row('source_sub')->field('subname'),
            manager  => $manager ? $manager->field('package') : undef,
            metadata => $_->row('coverage')->field('metadata'),
        }
    } $run->expanded_coverages->all;
}

# The old coverage_data() loop, over rows in a given order.
sub old_coverage_data {
    my (@rows) = @_;

    my (@out, $data, $curr);
    for my $item (@rows) {
        if (!$curr || $curr ne $item->{test}) {
            push @out => $data if $data;
            $curr            = $item->{test};
            $data            = {test => $curr, aggregator => $BYTEST, files => {}};
            $data->{manager} = $item->{manager} if $item->{manager};
        }
        $data->{files}->{$item->{source}}->{$item->{sub}} = $item->{metadata} // ['*'];
    }
    push @out => $data if $data;

    return @out;
}

# Every order the database could have given the rows: each run of rows with the same test, source file, and sub
# in every permutation.
sub orders {
    my (@rows) = @_;

    my @groups;
    for my $row (@rows) {
        my $key = join "\0" => @{$row}{qw/test source sub/};
        push @groups        => [$key] unless @groups && $groups[-1]->[0] eq $key;
        push @{$groups[-1]} => $row;
    }

    my @orders = ([]);
    for my $group (@groups) {
        my (undef, @members) = @$group;
        @orders = map {
            my $order = $_;
            map { [@$order, @$_] } permutations(@members);
        } @orders;
    }

    return @orders;
}

sub permutations {
    my (@list) = @_;
    return ([@list]) if @list <= 1;
    return map {
        my $i    = $_;
        my @rest = @list;
        my ($x)  = splice(@rest, $i, 1);
        map { [$x, @$_] } permutations(@rest);
    } 0 .. $#list;
}

# Every whole file, every single sub, a load and an open of each file, pairs across files, everything, and a file
# with no coverage.
sub change_sets {
    my @out;
    for my $source (@SOURCES) {
        push @out => {$source => {}}, {$source => {'*' => 1}};
        push @out => map {
            { $source => {$_ => 1} }
        } grep { $source ne 'lib/Bulk.pm' || m/^bulk(?:1|2|400)$/ } @{$SUBS{$source}};
    }
    push @out => {'lib/A.pm' => {a1 => 1}, 'lib/B.pm' => {b1 => 1}};
    push @out => {'lib/A.pm' => {a2 => 1}, 'lib/C.pm' => {c1 => 1}};
    push @out => {'lib/A.pm' => {a1 => 1, a2 => 1}, 'lib/B.pm' => {b2 => 1}, 'lib/C.pm' => {'<>' => 1}};
    push @out => {map { $_ => {} } @SOURCES};
    push @out => {'lib/None.pm' => {}};
    return @out;
}

# What yath runs for these changes: test => 'ALL', or test => {subtest => 1}.
sub selection {
    my ($settings, $changes, @entries) = @_;

    my %sel;
    for my $entry (@entries) {
        for my $out ($BYTEST->get_coverage_tests($settings, $changes, $entry)) {
            my ($test, $spec) = ref($out) ? @$out : ($out);
            my $argv = $spec ? $spec->{argv} : undef;
            $sel{$test} = ($argv && @$argv) ? {map { $_ => 1 } @$argv} : 'ALL';
        }
    }

    return \%sel;
}

# For each test any old order selects: the union of the subtests the old orders select, or the whole test if every
# old order runs it whole.
sub union_subtests {
    my (@sels) = @_;

    my %out;
    for my $sel (@sels) {
        for my $test (keys %$sel) {
            my $add = $sel->{$test};
            if (ref $add) { $out{$test} = {%{ref($out{$test}) ? $out{$test} : {}}, %$add} }
            else          { $out{$test} //= 'ALL' }
        }
    }

    return \%out;
}
