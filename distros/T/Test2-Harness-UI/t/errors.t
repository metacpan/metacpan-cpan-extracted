# Test origin: AI
use Test2::V0;
use lib 't/lib';

use HTTP::Request::Common qw/GET/;
use Plack::Test;

use Test2::Harness::UI::Util qw/shown_error/;
use Test2::Harness::UI::Test qw/do_for_all_dbs db_config/;

# Browsers get the full text of an error only in single-user or dev mode. Otherwise the full text goes to the
# server log under an id that the browser is shown.

local $ENV{T2_HARNESS_UI_ENV} = 'prod';

my $ERR = "Invalid Username (bob) at lib/Foo.pm line 12.\n\tmain::foo() called at x line 1\n";

subtest shown_error => sub {
    my $multi  = mock({}, add => [single_user => sub { 0 }]);
    my $single = mock({}, add => [single_user => sub { 1 }]);

    my $text;
    my $warnings = warnings { $text = shown_error($multi, $ERR) };
    like($text, qr/^Internal error \(see server log, id ([0-9a-f]{12})\)$/, "A generic text with an id");
    my ($id) = $text =~ m/id ([0-9a-f]+)/;
    is($warnings, ["[error $id] $ERR"], "The full error is in the server log under that id");

    $warnings = warnings { $text = shown_error($multi, $ERR, keep_message => 1) };
    like($text, qr/^Invalid Username \(bob\) \(see server log, id [0-9a-f]{12}\)$/, "keep_message keeps the first line without its location");

    $warnings = warnings { $text = shown_error($multi, "Bad line at /home/my dir/lib/Foo.pm line 12, <\$fh> line 3.\n", keep_message => 1) };
    like($text, qr/^Bad line \(see server log/, "keep_message strips a location with spaces and the filehandle line");

    $warnings = warnings { $text = shown_error($multi, "Look at this at lib/Foo.pm line 12, <STDIN> chunk 7.\n", keep_message => 1) };
    like($text, qr/^Look at this \(see server log/, "keep_message strips a filehandle chunk, and keeps an earlier 'at'");

    $warnings = warnings { $text = shown_error($single, $ERR) };
    is($text, $ERR, "Single-user mode shows the full error");

    local $ENV{T2_HARNESS_UI_ENV} = 'dev';
    $warnings = warnings { $text = shown_error($multi, $ERR) };
    is($text, $ERR, "Dev mode shows the full error");
};

do_for_all_dbs {
    my ($db) = @_;

    my $config = db_config($db);
    require Test2::Harness::UI;
    require Test2::Harness::UI::ORM;
    require Test2::Harness::UI::Controller::Project;
    Test2::Harness::UI::ORM->build_schema(credentials => {dsn => $config->dbi_dsn, user => $config->dbi_user, pass => $config->dbi_pass});

    my $test = Plack::Test->create(Test2::Harness::UI->new(config => $config)->to_app);

    subtest catch_all => sub {
        my $mock = mock 'Test2::Harness::UI::Controller::Recent' => (override => [handle => sub { die "secret detail at lib/X.pm line 3.\n" }]);

        my $res;
        my $warnings = warnings { $res = $test->request(GET('/recent/p/u')) };
        is($res->code, 500, "500");
        like($res->decoded_content, qr/Internal error \(see server log, id [0-9a-f]{12}\)/, "The browser gets the generic text");
        unlike($res->decoded_content, qr/secret detail/, "without the error");
        like($warnings, [qr/^\[error [0-9a-f]{12}\] secret detail/], "which is in the server log");
    };

    subtest rerun => sub {
        my $res;
        my $quiet = warnings { $res = $test->request(GET('/rerun/no-project/nobody')) };
        is($res->code, 400, "400");
        like($res->decoded_content, qr/Invalid Request: Invalid Username \(nobody\) \(see server log, id [0-9a-f]{12}\)/, "The message, without where it was thrown");
        unlike($res->decoded_content, qr/ line \d+/, "no file and line");
    };

    subtest project_stat => sub {
        my $project    = $config->orm->insert(projects => {name => 'p'});
        my $controller = Test2::Harness::UI::Controller::Project->new(config => $config, request => {});
        my $mock       = mock 'Test2::Harness::UI::Controller::Project' => (override => [_build_stat_run_list => sub { die "Bad stat at lib/Y.pm line 9.\n" }]);

        my $stat;
        my $quiet = warnings { $stat = $controller->build_stat($project, {type => 'run_list'}) };
        like($stat->{error}, qr/^Bad stat \(see server log, id [0-9a-f]{12}\)$/, "A stat error keeps its message without its location");
    };
};

done_testing;
