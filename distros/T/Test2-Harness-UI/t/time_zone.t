# Test origin: AI
use strict;
use warnings;

# The host's zone must not matter, so it is not UTC here. TZ must be set before anything reads it.
BEGIN { $ENV{TZ} = 'America/New_York' }

use Test2::V0;
use lib 't/lib';

use DateTime;
use HTTP::Request::Common qw/GET/;
use Plack::Test;

use Test2::Harness::Util::JSON qw/decode_json/;
use Test2::Harness::UI::Test qw/do_for_all_dbs db_config/;

# Times are stored in UTC on every database whatever the host's zone, and the
# JSON sends them as UTC ISO 8601 text.

do_for_all_dbs {
    my ($db, $set) = @_;

    my $config = db_config($db);

    require Test2::Harness::UI::ORM;
    require Test2::Harness::UI::ORM::Table::User;
    require Test2::Harness::UI::Importer;
    require Test2::Harness::UI;
    Test2::Harness::UI::ORM->build_schema(credentials => {dsn => $config->dbi_dsn, user => $config->dbi_user, pass => $config->dbi_pass});

    my $orm     = $config->orm;
    my $user    = $orm->insert(users     => {username => 'root', Test2::Harness::UI::ORM::Table::User->password_fields('root')});
    my $project = $orm->insert(projects  => {name     => 'proj'});
    my $log     = $orm->insert(log_files => {name     => 'import.jsonl.bz2', local_file => 't/import.jsonl.bz2'});
    my $run     = $orm->insert(
        runs => {
            user_id     => $user->field('user_id'),
            project_id  => $project->field('project_id'),
            log_file_id => $log->field('log_file_id'),
            mode        => 'complete',
            buffer      => 'job',
            status      => 'pending',
        }
    );
    my $run_id = $run->field('run_id');

    quietly(sub { Test2::Harness::UI::Importer->new(config => $config)->run(1) });

    my $test = Plack::Test->create(Test2::Harness::UI->new(config => $config)->to_app);
    my $get  = sub {
        my $res = $test->request(GET($_[0]));
        is($res->code, 200, "GET $_[0]") or diag($res->decoded_content);
        return decode_json($res->decoded_content);
    };

    my $utc = sub {
        my ($text) = @_;
        my ($y, $mo, $d, $h, $mi, $sec) = $text =~ m/^(\d+)-(\d+)-(\d+)T(\d+):(\d+):(\d+)Z$/ or return;
        return DateTime->new(year => $y, month => $mo, day => $d, hour => $h, minute => $mi, second => $sec, time_zone => 'UTC');
    };

    subtest database_filled => sub {
        my $added = $get->("/run/$run_id")->{added};
        my $dt    = $utc->($added) or return fail("Unexpected 'added' format: $added");
        ok(abs(time - $dt->epoch) < 300, "The run's added time ($added) is now, in UTC");

        my ($recent) = @{$get->('/recent/proj/root')};
        is($recent->{added}, $added, "/recent sends the same UTC ISO 8601 time");

        my $files = $get->("/files/$run_id/json");
        ok(abs(time - $files->{last_run_stamp}) < 300, "last_run_stamp is the epoch of the run's added time");
    };

    subtest importer_written => sub {
        my %stamps = log_stamps('t/import.jsonl.bz2');

        my $checked = 0;
        for my $event ($orm->handle('events')->all) {
            my $epoch = $stamps{lc $event->field('event_id')} or next;
            my $got   = $get->('/event/' . $event->field('event_id'))->{stamp};
            my $dt    = $utc->($got) or return fail("Unexpected stamp format: $got");

            # The JSON drops the fraction, which the database may have rounded up.
            ok(abs($dt->epoch - $epoch) < 1, "Event stamp ($got) is the log's time");
            last if ++$checked >= 3;
        }
        ok($checked, "Checked events against the log's times");
    };

    subtest existing_rows => sub {
        my $dbh = $config->connect;

        # MySQL TIMESTAMPs are instants: an older install in New York wrote this in its session zone.
        my $mysql = $set->{family} =~ m/^(?:MySQL|MariaDB)$/;
        $dbh->do(q{SET time_zone = '-05:00'}) if $mysql;                        # New York in January, without time zone tables
        $dbh->do('UPDATE runs SET added = ?', undef, '2026-01-15 10:00:00');    # the only run
        $dbh->do(q{SET time_zone = '+00:00'}) if $mysql;

        my $want = $mysql ? '2026-01-15T15:00:00Z' : '2026-01-15T10:00:00Z';
        is($get->("/run/$run_id")->{added}, $want, "An existing run's time is read as UTC");
    };
};

done_testing;

# Event id => the stamp the importer gives the event.
sub log_stamps {
    my ($file) = @_;

    require IO::Uncompress::Bunzip2;
    my $fh = IO::Uncompress::Bunzip2->new($file) or die "Could not open $file";

    my %out;
    while (my $line = <$fh>) {
        my $e     = decode_json($line);
        my $stamp = $e->{facet_data}->{harness}->{stamp} || $e->{stamp} or next;
        $out{lc $e->{event_id}} = $stamp if $e->{event_id};
    }

    return %out;
}

# The importer reports each run on STDOUT.
sub quietly {
    my ($code) = @_;

    open(my $stdout, '>&', \*STDOUT)    or die "Could not dup STDOUT: $!";
    open(STDOUT,     '>',  '/dev/null') or die "Could not redirect STDOUT: $!";
    my $ok  = eval { $code->(); 1 };
    my $err = $@;
    open(STDOUT, '>&', $stdout) or die "Could not restore STDOUT: $!";
    die $err unless $ok;
}
