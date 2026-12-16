# Test origin: AI
use Test2::V0;
use lib 't/lib';

use Test2::Harness::UI::Test qw/do_for_all_dbs db_config/;

# The coverage searches that App::Yath::Plugin::YathUIDB builds, and the rows they find, its durations option check, and
# what its coverage and durations hooks do for a project the database does not have yet.

require App::Yath::Plugin::YathUIDB;
my $plugin = 'App::Yath::Plugin::YathUIDB';

# Settings without a finder: loads ('*') and opens ('<>') are not excluded.
my $settings = mock({}, add => [check_prefix => sub { 0 }]);

my %changes = (
    'lib/A.pm' => {'*' => 1},
    'lib/B.pm' => {b1  => 1},
);

my @searches = sort { $a->{'source_file.filename'} cmp $b->{'source_file.filename'} } $plugin->get_coverage_searches($settings, \%changes);
is(
    \@searches,
    [
        {'source_file.filename' => 'lib/A.pm'},
        {'source_file.filename' => 'lib/B.pm', 'source_sub.subname' => {IN => ['*', '<>', 'b1']}},
    ],
    "A whole changed file, and the changed subs of another as an IN list",
);

# If --yathui-db-duration-days is bad, the check dies naming the option, before any database is opened.
for my $days ('x', 0, '1.5') {
    my $ydb  = mock({}, add => [durations => sub { 1 }, duration_days => sub { $days }]);
    my $with = mock({}, add => [prefix    => sub { $ydb }]);
    like(dies { $plugin->duration_data($with) }, qr/^--yathui-db-duration-days must be a whole number above 0, not '\Q$days\E'/, "duration days '$days' is refused");
}

do_for_all_dbs {
    my ($db, $set) = @_;

    my $config = db_config($db);
    require Test2::Harness::UI::ORM;
    Test2::Harness::UI::ORM->build_schema(credentials => {dsn => $config->dbi_dsn, user => $config->dbi_user, pass => $config->dbi_pass});

    my $orm  = $config->orm;
    my $user = $orm->insert(users    => {username => 'root'})->field('user_id');
    my $proj = $orm->insert(projects => {name     => 'proj'})->field('project_id');
    my $run  = $orm->insert(runs     => {user_id  => $user, project_id => $proj, status => 'complete', has_coverage => 1});

    my %id;
    $id{"t/$_.t"} = $orm->insert(test_files   => {filename => "t/$_.t"})->field('test_file_id') for qw/a b c d e/;
    $id{$_}       = $orm->insert(source_files => {filename => $_})->field('source_file_id')     for qw{lib/A.pm lib/B.pm};
    $id{$_}       = $orm->insert(source_subs  => {subname  => $_})->field('source_sub_id')      for qw/a1 b1 b2 * <>/;

    my $cover = sub {
        my ($test, $file, $sub) = @_;
        $orm->insert(coverage => {run_id => $run->field('run_id'), test_file_id => $id{$test}, source_file_id => $id{$file}, source_sub_id => $id{$sub}});
    };
    $cover->('t/a.t', 'lib/A.pm', 'a1');
    $cover->('t/b.t', 'lib/B.pm', 'b1');
    $cover->('t/c.t', 'lib/B.pm', 'b2');
    $cover->('t/d.t', 'lib/B.pm', '*');
    $cover->('t/e.t', 'lib/B.pm', '<>');

    my @rows  = $run->expanded_coverages({'-or' => \@searches})->all;
    my @tests = sort map { $_->row('test_file')->field('filename') } @rows;
    is(\@tests, [qw{t/a.t t/b.t t/d.t t/e.t}], "The searches find the tests of the changed file and subs, with loads and opens");

    # A new project's first run: no data, and a warning that names the project.
    my $ydb  = mock({}, add => [coverage => sub { 1 }, durations => sub { 1 }, duration_days => sub { 7 }, publisher => sub { undef }]);
    my $yui  = mock({}, add => [project  => sub { 'new_proj' }]);
    my $with = mock({}, add => [prefix   => sub { $_[1] eq 'yathui-db' ? $ydb : undef }, yathui => sub { $yui }, check_prefix => sub { 0 }]);
    my $mock = mock $plugin => (override => [config_from_settings => sub { $config }]);

    my ($got, $warnings);
    $warnings = warnings { $got = [$plugin->get_coverage_rows($with, \%changes)] };
    is($got,      [],                                                                                "No coverage rows for a project that does not exist yet");
    is($warnings, [match qr/^yathui-db: project 'new_proj' not found, so no coverage data is used/], "and a warning names it");

    $warnings = warnings { $got = [$plugin->duration_data($with)] };
    is($got,      [],                                                                             "No durations for a project that does not exist yet");
    is($warnings, [match qr/^yathui-db: project 'new_proj' not found, so no durations are used/], "and a warning names it");
};

done_testing;
