# Test origin: AI
use Test2::V0;
use lib 't/lib';

use DBI;

use Test2::Harness::UI::Test qw/do_for_all_dbs/;
use Test2::Harness::UI::Test::Fixture qw/new_database/;

# scripts/yath-ui-index-check.pl compares a database's indexes with the schema's, and only reads.

sub run_check {
    my ($config) = @_;
    open(my $fh, '-|', $^X, '-Ilib', 'scripts/yath-ui-index-check.pl', map { $config->$_ // '' } qw/dbi_dsn dbi_user dbi_pass/) or die "Could not run the script: $!";
    my $out = do { local $/; <$fh> };
    close($fh) or die "The script failed: $?";
    return $out;
}

# The section of the report under $title, as a list of its lines.
sub section {
    my ($out, $title) = @_;
    my ($body) = $out =~ m/^\Q$title\E: \d+\n((?:  .*\n)*)/m or return undef;
    return [map { s/^  //r } split /\n/, $body];
}

sub snapshot {
    my ($dbh, $set) = @_;
    my $sql =
          $set->{family} eq 'PostgreSQL' ? 'SELECT tablename, indexname, indexdef FROM pg_indexes WHERE schemaname = current_schema() ORDER BY 1, 2'
        : $set->{family} eq 'SQLite'     ? q{SELECT tbl_name, name, sql FROM sqlite_master WHERE type = 'index' ORDER BY 1, 2}
        :                                  'SELECT table_name, index_name, seq_in_index, column_name FROM information_schema.statistics WHERE table_schema = DATABASE() ORDER BY 1, 2, 3';
    return $dbh->selectall_arrayref($sql);
}

do_for_all_dbs {
    my ($db, $set) = @_;

    my $config = new_database($db, 'index_check');
    my $dbh    = DBI->connect($config->dbi_dsn, $config->dbi_user, $config->dbi_pass, {RaiseError => 1, PrintError => 0, AutoCommit => 1});
    my $drop   = $set->{family} =~ m/^(?:MySQL|MariaDB)$/ ? sub { "DROP INDEX $_[0] ON $_[1]" } : sub { "DROP INDEX $_[0]" };

    my $fresh = run_check($config);
    like($fresh, qr/^(\d+) of \1 indexes the schema declares are present under their own name\.$/m, "A new database has every index");
    is(section($fresh, $_), [], "and nothing under '$_'")
        for 'Present under another name (rename candidates)', 'Covered by a longer index (counts as present)', 'Missing', 'Name clashes (our name, other columns)', 'Duplicates (same columns twice)';

    # Drift as a long-lived install has it. The longer reporting index goes in first, since MySQL keeps an index for
    # the reporting.job_key foreign key.
    $dbh->do($_)
        for (
        'CREATE INDEX my_run_status ON runs(status)',
        $drop->('run_status', 'runs'),
        'CREATE INDEX reporting_job_run ON reporting(job_key, run_id)',
        $drop->('reporting_job',   'reporting'),
        $drop->('run_fields_name', 'run_fields'),
        $drop->('run_added',       'runs'),
        'CREATE INDEX run_added ON runs(added, status)',
        'CREATE INDEX dup_job_file ON jobs(test_file_id)',
        );

    my $before = snapshot($dbh, $set);
    my $out    = run_check($config);
    is(snapshot($dbh, $set), $before, "The check changes nothing");

    is(section($out, 'Present under another name (rename candidates)'), ['runs.run_status (status) is runs.my_run_status (status)'],                                       "A renamed index is a rename candidate");
    is(section($out, 'Covered by a longer index (counts as present)'),  ['reporting.reporting_job (job_key) is covered by reporting.reporting_job_run (job_key, run_id)'], "A longer index covers ours");
    is(section($out, 'Missing'),                                        ['run_fields.run_fields_name (name)'],                                                             "A dropped index is missing");
    is(section($out, 'Name clashes (our name, other columns)'),         ['runs.run_added (added) but the database has runs.run_added (added, status)'],                    "Our name on other columns clashes");
    is(section($out, 'Duplicates (same columns twice)'),                ['jobs.dup_job_file (test_file_id) and jobs.job_file (test_file_id)'],                             "Two indexes on the same columns are duplicates");

    my ($sql) = $out =~ m/^(-- Suggested SQL.*)\z/ms;
    like($sql, qr/^CREATE INDEX \W?run_fields_name\W? ON \W?run_fields\W? \(\W?name\W?\);$/m,      "The SQL creates the missing index");
    like($sql, qr/^-- runs\.run_added \(added\) clashes with runs\.run_added \(added, status\)$/m, "and leaves the clash to a person");
    unlike($sql, qr/reporting_job\b/, "and leaves the covered index alone");

    if ($set->{family} eq 'SQLite') {
        like($sql, qr/^-- SQLite cannot rename an index\. To use our name, drop \W?my_run_status\W? and run: CREATE INDEX \W?run_status\W?/m, "SQLite says how to replace a renamed index");
        return;
    }

    $dbh->do(s/;\z//r) for grep { m/\S/ && !m/^--/ } split /\n/, $sql;
    my $after = run_check($config);
    is(section($after, 'Present under another name (rename candidates)'), [], "Running the suggested SQL renames the index");
    is(section($after, 'Missing'),                                        [], "and creates the missing one");
};

done_testing;
