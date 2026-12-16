# Test origin: AI
use Test2::V0;
use lib 't/lib';

use Cwd qw/getcwd/;
use File::Temp qw/tempdir/;
use IO::Uncompress::Bunzip2;

use Test2::Harness::UI::Test qw/do_for_all_dbs/;
use Test2::Harness::UI::Test::Fixture qw/new_database config_for_dsn add_run run_snapshot/;
use Test2::Harness::Util::JSON qw/decode_json/;
use Test2::Harness::UI::Dumper;
use Test2::Harness::UI::Loader;

# Runs a block in a directory, with what it prints thrown away.
sub quietly_in {
    my ($dir, $code) = @_;

    my $cwd = getcwd();
    chdir($dir) or die "Could not chdir to '$dir': $!";
    open(my $orig, '>&', \*STDOUT)    or die "Could not dup STDOUT: $!";
    open(STDOUT,   '>',  '/dev/null') or die "Could not redirect STDOUT: $!";

    my $ok  = eval { $code->(); 1 };
    my $err = $@;

    open(STDOUT, '>&', $orig) or die "Could not restore STDOUT: $!";
    chdir($cwd)               or die "Could not chdir to '$cwd': $!";
    die $err unless $ok;
}

# Returns the error a block dies with, with STDERR thrown away. Not dies {}: it localizes $?, and a forked child that
# exits inside that scope gets the restored $? as its exit status.
sub error_of {
    my ($code) = @_;

    open(my $orig, '>&', \*STDERR)    or die "Could not dup STDERR: $!";
    open(STDERR,   '>',  '/dev/null') or die "Could not redirect STDERR: $!";

    my $ok  = eval { $code->(); 1 };
    my $err = $@;

    open(STDERR, '>&', $orig) or die "Could not restore STDERR: $!";
    return $ok ? undef : $err;
}

sub table_rows {
    my ($orm) = @_;

    return {map { ($_ => $orm->handle($_)->count) } sort keys %{$orm->db_map->tables}};
}

do_for_all_dbs {
    my ($db, $set) = @_;

    my $from        = new_database($db, 'dump_from');
    my @added       = map { add_run($from->orm, user => "user$_") } 1 .. 3;
    my @runs        = map { $_->{run_id} } @added;
    my $last_events = $added[-1]->{events};
    $from->orm->insert(log_files => {name => 'log.jsonl', data => "\x00\xffbytes"});

    # Counters that skip values, as runs and events deleted by a sweep leave them.
    $from->orm->handle('runs')->where({run_id => $runs[-1]})->update({run_ord => 50});
    $from->orm->handle('reporting')->where({run_id => $runs[-1]})->update({run_ord => 50});
    $from->orm->handle('events')->where({event_id => $last_events->[0]})->update({insert_ord => 1000});

    my $dir = tempdir(CLEANUP => 1);
    local $ENV{PAGE_SIZE} = 2;
    quietly_in($dir => sub { Test2::Harness::UI::Dumper->new(config => $from, procs => 3)->dump });

    subtest pages => sub {
        my $orm = $from->orm;
        for my $table (sort keys %{$orm->db_map->tables}) {
            my @pk = @{$orm->db_map->table($table)->pk};

            my @keys;
            for my $file (sort glob("$dir/dump/$table-*.jsonl.bz2")) {
                my $fh = IO::Uncompress::Bunzip2->new($file) or die "Could not open '$file'";
                while (my $line = <$fh>) {
                    my $row = decode_json($line);
                    push @keys => join ':' => map { $row->{$_} } @pk;
                }
            }

            my %seen;
            my @dups = grep { $seen{$_}++ } @keys;
            is(\@dups,        [],                          "$table: no row is in two pages");
            is(scalar(@keys), $orm->handle($table)->count, "$table: every row is in a page");
        }
    };

    my $lite_dir = tempdir(CLEANUP => 1);
    my %targets  = (
        $set->{name} => new_database($db, 'dump_to'),
        sqlite       => config_for_dsn("dbi:SQLite:dbname=$lite_dir/to.db"),
    );

    subtest failed_dump_process => sub {
        my $fail_dir = tempdir(CLEANUP => 1);
        my $encode   = \&Test2::Harness::UI::Dumper::encode_json;

        no warnings 'redefine';
        local *Test2::Harness::UI::Dumper::encode_json = sub { die "boom\n" if exists $_[0]->{username}; $encode->(@_) };

        like(
            error_of(sub {
                quietly_in($fail_dir => sub { Test2::Harness::UI::Dumper->new(config => $from, procs => 3)->dump });
            }),
            qr/^Could not dump table\(s\): users$/m,
            "dump() dies naming the table a process failed to dump",
        );
    };

    subtest failed_load_process => sub {
        my $to     = new_database($db, 'load_fail');
        my $decode = \&Test2::Harness::UI::Loader::decode_json;

        no warnings 'redefine';
        local *Test2::Harness::UI::Loader::decode_json = sub { die "boom\n" if $_[0] =~ m/"name":"proj"/; $decode->(@_) };

        like(
            error_of(sub {
                quietly_in($dir => sub { Test2::Harness::UI::Loader->new(config => $to, procs => 3)->load });
            }),
            qr{^Could not load: \./dump/projects-\d+\.jsonl\.bz2$}m,
            "load() dies naming the file a process failed to load",
        );
        is($to->orm->handle('runs')->count, 0, "No later set of tables was loaded");
    };

    for my $name (sort keys %targets) {
        subtest "load into $name" => sub {
            my $to = $targets{$name};
            quietly_in($dir => sub { Test2::Harness::UI::Loader->new(config => $to, procs => 3)->load });

            is(table_rows($to->orm),                               table_rows($from->orm),       "Every table has the rows it had");
            is(run_snapshot($to->orm, $_),                         run_snapshot($from->orm, $_), "Run $_ is the same") for @runs;
            is($to->orm->handle('log_files')->only->field('data'), "\x00\xffbytes",              "Binary data is the same");

            like(
                dies {
                    quietly_in($dir => sub { Test2::Harness::UI::Loader->new(config => $to, procs => 1)->load })
                },
                qr/./,
                "Loading the rows again fails",
            );

            local $ENV{IGNORE_DUPLICATES} = 1;
            ok(
                lives {
                    quietly_in($dir => sub { Test2::Harness::UI::Loader->new(config => $to, procs => 1)->load })
                },
                "IGNORE_DUPLICATES skips rows already there"
            ) or diag($@);
            is(table_rows($to->orm), table_rows($from->orm), "and adds nothing");

            my $new = add_run($to->orm, user => 'new');
            ok($to->orm->find(runs   => $new->{run_id})->field('run_ord') > 50, "A new run is numbered after the loaded ones");
            ok($to->orm->find(events => $_)->field('insert_ord') > 1000,        "A new event is numbered after the loaded ones") for @{$new->{events}};
        };
    }
};

done_testing;
