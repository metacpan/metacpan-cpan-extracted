# Test origin: AI
use Test2::V0;
use lib 't/lib';

use File::Temp qw/tempdir/;
use Time::HiRes;

use Test2::Harness::UI::Test qw/do_for_all_dbs/;
use Test2::Harness::UI::Test::Fixture qw/new_database config_for_dsn add_run run_snapshot/;
use Test2::Harness::Util::JSON qw/encode_json decode_json/;
use Test2::Util::UUID qw/gen_uuid/;
use Test2::Harness::UI::Sync;

# The other server a set copies to and from, using the server programs on $PATH.
my %PARTNER = (SQLite => 'PostgreSQL', PostgreSQL => 'MariaDB', MariaDB => 'PostgreSQL', MySQL => 'PostgreSQL');

my $sync = Test2::Harness::UI::Sync->new();

# A sync copies only subtest events, and their binaries.
sub expected {
    my ($snap) = @_;

    my %events = %{$snap->{events}};
    delete $events{$_} for grep { !$events{$_}->{is_subtest} } keys %events;

    my %binaries = %{$snap->{binaries}};
    delete $binaries{$_} for grep { !$events{$binaries{$_}->{event_id}} } keys %binaries;

    return {%$snap, events => \%events, binaries => \%binaries};
}

# Captures what a block prints to a handle, including what forked children print.
sub capture {
    my ($code, $fh) = @_;
    $fh //= \*STDOUT;
    my $tmp = File::Temp->new();
    open(my $orig, '>&', $fh)  or die "Could not dup handle: $!";
    open($fh,      '>&', $tmp) or die "Could not redirect handle: $!";
    my $ok  = eval { $code->(); 1 };
    my $err = $@;
    $fh->flush();
    open($fh, '>&', $orig) or die "Could not restore handle: $!";
    die $err unless $ok;
    seek($tmp, 0, 0);
    return join '' => <$tmp>;
}

sub usable {
    my ($config, $name) = @_;
    ok(lives { $config->orm->handle('runs')->count }, "$name ORM is still usable") or diag($@);
}

sub copied {
    my ($from, $to, $name, @run_ids) = @_;

    my $stderr = capture(sub { $sync->sync(from_orm => $from->orm, to_orm => $to->orm, run_ids => \@run_ids) }, \*STDERR);
    is($stderr, '', "$name: no warnings");

    is(run_snapshot($to->orm, $_), expected(run_snapshot($from->orm, $_)), "$name: every row of run $_ was copied") for @run_ids;
}

do_for_all_dbs {
    my ($db, $set) = @_;

    my $dir  = tempdir(CLEANUP => 1);
    my $a    = new_database($db, 'sync_a');
    my $b    = new_database($db, 'sync_b');
    my $lite = config_for_dsn("dbi:SQLite:dbname=$dir/lite.db");

    subtest delta => sub {
        my $from = new_database($db, 'delta_a');
        my $to   = new_database($db, 'delta_b');

        my %runs = map { ($_ => lc gen_uuid()) } qw{
            absent_complete absent_canceled
            src_broken src_pending src_running
            dst_complete dst_canceled dst_broken dst_pending dst_running
        };

        my $add = sub {
            my ($config, $key, $status) = @_;
            my $orm  = $config->orm;
            my $user = $orm->find_or_insert(users => {username => 'root'}, by => ['username']);
            my $proj = $orm->find_or_insert(projects => {name => 'proj'}, by => ['name']);
            $orm->insert(runs => {run_id => $runs{$key}, status => $status, user_id => $user->field('user_id'), project_id => $proj->field('project_id')});
        };

        $add->($from, absent_complete => 'complete');
        $add->($from, absent_canceled => 'canceled');
        $add->($from, "src_$_"        => $_) for qw/broken pending running/;
        for my $status (qw/complete canceled broken pending running/) {
            $add->($from, "dst_$status" => 'complete');
            $add->($to,   "dst_$status" => $status);
        }

        is(
            [sort @{$sync->get_runs($to->orm, all => 1)}],
            [sort map { $runs{"dst_$_"} } qw/complete canceled broken pending running/],
            "get_runs(all => 1) returns runs in every state",
        );

        my $delta;
        my $warnings = warnings { $delta = $sync->run_delta($from->orm, $to->orm) };

        is([sort @{$delta->{missing_in_b}}], [sort @runs{qw/absent_complete absent_canceled/}], "Only finished source runs absent from the destination are selected");
        is($delta->{missing_in_a},           [],                                                "Nothing missing in a");
        is(
            $warnings,
            bag {
                item match(qr/Run '$runs{"dst_$_"}' is finished in database A, but is pending, running, or broken in database B/) for qw/broken pending running/;
                end;
            },
            "Warned about runs with mismatched states",
        );
    };

    subtest copy => sub {
        add_run($b->orm);    # the destination has its own root user, project, and files

        my @runs = map { add_run($a->orm)->{run_id} } 1 .. 2;
        copied($a, $b, "$set->{name} to $set->{name}", @runs);

        is($sync->run_delta($a->orm, $b->orm)->{missing_in_b}, [], "Nothing left to sync");
        is($b->orm->handle('users')->count,                    1,  "The runs' user was matched by name");
    };

    subtest sqlite => sub {
        my $run = add_run($a->orm)->{run_id};
        copied($a, $lite, "$set->{name} to SQLite", $run);

        my $back = add_run($lite->orm, user => 'lite')->{run_id};
        copied($lite, $b, "SQLite to $set->{name}", $back);
    };

    subtest partner => sub {
        skip_all "Copies between two servers run only on the sets that use the server programs on \$PATH" if $set->{bin};

        my $driver = $PARTNER{$set->{family}};
        require Test2::Tools::QuickDB;
        my $pdb     = Test2::Tools::QuickDB::get_db_or_skipall({driver => $driver, fast_destroy => 1, $driver eq 'MariaDB' ? (dbd_driver => 'DBD::MariaDB') : ()});
        my $partner = new_database($pdb, 'partner');

        my $run = add_run($a->orm)->{run_id};
        copied($a, $partner, "$set->{name} to $driver", $run);

        my $back = add_run($partner->orm, user => 'partner')->{run_id};
        copied($partner, $b, "$driver to $set->{name}", $back);
    };

    subtest stale_delta => sub {
        my $run = add_run($a->orm)->{run_id};
        $sync->sync(from_orm => $a->orm, to_orm => $b->orm, run_ids => [$run]);

        my $new    = add_run($a->orm)->{run_id};
        my $stderr = capture(sub { $sync->sync(from_orm => $a->orm, to_orm => $b->orm, run_ids => [$run, $new]) }, \*STDERR);

        like($stderr, qr/^Run '$run' already exists in the destination database, skipping it\.$/m, "Warned about the run already there");
        is(run_snapshot($b->orm, $new),                             expected(run_snapshot($a->orm, $new)), "The new run was copied");
        is($b->orm->handle('runs')->where({run_id => $run})->count, 1,                                     "The run already there was left alone");

        usable($a, "Source");
        usable($b, "Destination");
    };

    subtest broken_run => sub {
        my @good = map { add_run($a->orm)->{run_id} } 1 .. 3;

        # The last run has a job whose (job_id, job_try) already exists in the destination under another run.
        my $job_id = lc gen_uuid();
        add_run($b->orm, job_id => $job_id);
        my $bad = add_run($a->orm, job_id => $job_id)->{run_id};

        my $out;
        my $stderr = capture(
            sub {
                $out = capture(sub { $sync->sync(from_orm => $a->orm, to_orm => $b->orm, run_ids => [@good, $bad], debug => 1) });
            },
            \*STDERR
        );
        like($stderr, qr/^Run '$bad' could not be imported: /m, "Warned why the run broke");

        my $i = 0;
        for my $run_id (@good) {
            $i++;
            my @imported = ($out =~ m/^Imported run \Q$i\E\/4: \Q$run_id\E$/mg);
            is(scalar(@imported),              1,                                        "Run $i reported as imported exactly once");
            is(run_snapshot($b->orm, $run_id), expected(run_snapshot($a->orm, $run_id)), "Run $i was copied");
        }

        like($out, qr/^\s*Dumped run 4\/4: \Q$bad\E$/m, "Reported the dump");
        my @broken = ($out =~ m/^\s*BROKEN run 4\/4: \Q$bad\E$/mg);
        is(scalar(@broken),                                         1, "The broken run was reported exactly once");
        is($b->orm->handle('runs')->where({run_id => $bad})->count, 0, "The broken run was rolled back");

        usable($a, "Source");
        usable($b, "Destination");
    };

    subtest jsonl => sub {
        my $run = add_run($a->orm)->{run_id};

        my $file = "$dir/runs.jsonl";
        open(my $wh, '>', $file) or die "Could not open '$file': $!";
        $sync->write_sync(orm => $a->orm, run_ids => [$run], wh => $wh);
        close($wh) or die "Could not close '$file': $!";

        is($sync->get_runs($file),                           [$run], "get_runs() reads the run ids of a file");
        is($sync->run_delta($file, $b->orm)->{missing_in_b}, [$run], "run_delta() takes a file");

        # A key the sync does not know never reaches the SQL, whatever its name.
        my @lines = do { open(my $fh, '<', $file) or die "Could not open '$file': $!"; <$fh> };
        my $first = decode_json($lines[0]);
        $first->{run}->{'status) VALUES(1); DROP TABLE users; --'} = 1;
        $lines[0] = encode_json($first) . "\n";

        open(my $rh, '<', \join('' => @lines)) or die "Could not open the JSONL: $!";
        $sync->read_sync(orm => $b->orm, run_ids => [$run], rh => $rh);

        is(run_snapshot($b->orm, $run), expected(run_snapshot($a->orm, $run)), "The run was read from the JSONL, and the unknown key ignored");
        ok($b->orm->handle('users')->count, "users is still there");
    };

    subtest skip_coverage => sub {
        my $run    = add_run($a->orm)->{run_id};
        my $stderr = capture(sub { $sync->sync(from_orm => $a->orm, to_orm => $b->orm, run_ids => [$run], skip => {coverage => 1}) }, \*STDERR);
        is($stderr, '', "No warnings");

        my $want = expected(run_snapshot($a->orm, $run));
        delete $want->{coverage};
        $want->{runs}->{$run}->{has_coverage} = F();
        is(run_snapshot($b->orm, $run), $want, "The run was copied without its coverage, and has_coverage is false");
    };

    subtest commit_refused => sub {
        my $run = add_run($a->orm)->{run_id};

        open(my $wh, '>', \my $jsonl) or die "Could not open a string handle: $!";
        $sync->write_sync(orm => $a->orm, run_ids => [$run], wh => $wh);
        close($wh);
        open(my $rh, '<', \$jsonl) or die "Could not open a string handle: $!";

        # The database refusing a commit rolls the transaction back, then the commit dies.
        no warnings qw/redefine once/;
        local *DBIx::QuickORM::Txn::commit = sub { $_[0]->rollback; die "commit refused\n" };

        my $warnings = warnings {
            ok(lives { $sync->read_sync(orm => $b->orm, run_ids => [$run], rh => $rh) }, "read_sync() lives") or diag($@);
        };
        like($warnings, [qr/^Run '$run' could not be imported: commit refused/], "Warned why the run broke");
        is($b->orm->handle('runs')->where({run_id => $run})->count, 0, "The run is not in the destination");
        usable($b, "Destination");
    };

    # The loader fails once all data was sent, or before the parent writes anything, so the parent's writes hit a
    # closed pipe.
    my $marker = "$dir/loader-closed";
    my %stubs  = (
        after_data => sub {
            my ($self, %params) = @_;
            1 while readline($params{rh});
            die "loader boom\n";
        },
        early => sub {
            my ($self, %params) = @_;
            close($params{rh});
            open(my $fh, '>', $marker) or die "Could not create '$marker': $!";
            close($fh)                 or die "Could not close '$marker': $!";
            die "loader boom\n";
        },
    );

    for my $case (sort keys %stubs) {
        subtest "loader_failure_$case" => sub {
            my $run = add_run($a->orm)->{run_id};

            no warnings 'redefine';
            local *Test2::Harness::UI::Sync::read_sync = $stubs{$case};

            my $render_runs = \&Test2::Harness::UI::Sync::render_runs;
            local *Test2::Harness::UI::Sync::render_runs = sub {
                my $deadline = Time::HiRes::time() + 10;
                until ($case ne 'early' || -e $marker) {
                    die "Loader did not close the pipe within 10 seconds\n" if Time::HiRes::time() > $deadline;
                    Time::HiRes::sleep(0.01);
                }
                return $render_runs->(@_);
            };

            # Not dies {} or warnings {}: dies {} localizes $?, which clobbers the loader's exit code when it exits
            # inside that scope, and the loader's warnings would only reach its own copy of the array.
            my $err;
            my $stderr = capture(
                sub {
                    local $SIG{__WARN__};
                    local $SIG{PIPE} = 'DEFAULT';    # It may be inherited as ignored
                    eval {
                        $sync->sync(from_orm => $a->orm, to_orm => $b->orm, run_ids => [$run], name => 'failing loader');
                        1;
                    } or $err = $@;
                },
                \*STDERR
            );

            like($err,    qr/Loader exited badly/,                           "sync() dies when the loader fails");
            like($stderr, qr/\[Loader\] failing loader failed: loader boom/, "Loader reported why it failed");
            like($stderr, qr/\[Loader\] failing loader exited badly: 255/,   "Parent reported the loader exit code");

            usable($a, "Source");
            usable($b, "Destination");
        };
    }
};

done_testing;
