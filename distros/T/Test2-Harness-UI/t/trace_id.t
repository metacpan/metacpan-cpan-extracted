# Test origin: AI
use Test2::V0;
use lib 't/lib';

use DBI;
use IO::Uncompress::Bunzip2 qw/$Bunzip2Error/;

use Test2::Harness::UI::Test qw/do_for_all_dbs/;
use Test2::Harness::UI::Test::Fixture qw/new_database/;

# Older MySQL schemas declared events.trace_id CHAR(36). The UUID type follows the live column, so the UI writes
# and reads such a column as 36-character text, with no migration.

my %LOG_TRACE = do {
    my $fh = IO::Uncompress::Bunzip2->new('t/import.jsonl.bz2') or die "Could not open t/import.jsonl.bz2: $Bunzip2Error";
    map { (lc($_) => 1) } map { m/"trace":\{[^{}]*?"uuid":"([0-9A-Fa-f-]{36})"/g } <$fh>;
};

do_for_all_dbs {
    my ($db, $set) = @_;

    skip_all "Only MySQL schemas declared trace_id CHAR(36)" unless $set->{family} =~ m/^(?:MySQL|MariaDB)$/;

    my $config = new_database($db, 'trace_id');
    DBI->connect($config->dbi_dsn, $config->dbi_user, $config->dbi_pass, {RaiseError => 1, PrintError => 0})->do('ALTER TABLE events MODIFY trace_id CHAR(36) DEFAULT NULL');

    my $orm = $config->orm;
    is($orm->db_map->field(events => 'trace_id')->{affinity}, 'string', "The ORM sees the live CHAR(36) column");

    require Test2::Harness::UI::Importer;
    my $user    = $orm->insert(users     => {username => 'root', role => 'user'});
    my $project = $orm->insert(projects  => {name     => 'p'});
    my $log     = $orm->insert(log_files => {name     => 'import.jsonl.bz2', local_file => 't/import.jsonl.bz2'});
    $orm->insert(runs => {user_id => $user->field('user_id'), project_id => $project->field('project_id'), log_file_id => $log->field('log_file_id'), mode => 'complete', status => 'pending'});

    open(my $stdout, '>&', \*STDOUT)    or die "Could not dup STDOUT: $!";
    open(STDOUT,     '>',  '/dev/null') or die "Could not redirect STDOUT: $!";
    Test2::Harness::UI::Importer->new(config => $config)->run(1);
    open(STDOUT, '>&', $stdout) or die "Could not restore STDOUT: $!";

    my $stored = $config->connect->selectcol_arrayref('SELECT trace_id FROM events WHERE trace_id IS NOT NULL');
    ok(scalar(@$stored), "Events were written with a trace id");
    is([grep { !(m/^[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}\z/ && $LOG_TRACE{$_}) } @$stored], [], "Each is the log's UUID as 36-character lowercase text");

    my $event = $orm->handle('events')->where({trace_id => uc $stored->[0]})->one;
    ok($event, "An event is found by its trace id in either case");
    is($event->field('trace_id'), $stored->[0], "and reads back as the stored text");
};

done_testing;
