# Test origin: AI
use Test2::V0;
use lib 't/lib';
use DBIx::QuickORM::Test::SQLite;

use DBI;
use Config;
use POSIX();
use Scalar::Util();
use File::Temp qw/tempdir/;
use DBIx::QuickORM;

# Each node is its own SQLite file, whose row 'x1' holds the node's name, so a read shows which node answered. A node
# is down while its entry in %down is true: its connect sub dies. While its entry in %none is true, its connect sub
# returns nothing. While its entry in %broken is true, it returns a handle whose session setup fails.
my $dir = tempdir(CLEANUP => 1);
my (%down, %none, %broken, %connects);
for my $name (qw/p1 p2 f1 r1 r2/) {
    my $db = DBI->connect("dbi:SQLite:dbname=$dir/$name.sqlite", '', '', {RaiseError => 1});
    $db->do('CREATE TABLE k (id TEXT PRIMARY KEY, name TEXT)');
    $db->do("INSERT INTO k (id, name) VALUES ('x1', '$name')");
}

package My::FalseError {
    use overload 'bool' => sub { 0 }, '""' => sub { 'false error' }, fallback => 1;
}

sub dsn { "dbi:SQLite:dbname=$dir/$_[0].sqlite" }

sub node {
    my ($name, %roles) = @_;
    return (
        $name => {
            %roles,
            connect => sub {
                $connects{$name}++;
                die "$name is down\n" if $down{$name};
                return undef          if $none{$name};
                my $dbh = DBI->connect(dsn($name), '', '', {RaiseError => 1, AutoCommit => 1, PrintError => 0});
                $dbh->{Callbacks} = {map { ($_ => sub { die "$name setup failed\n" }) } qw/do prepare selectrow_array/} if $broken{$name};
                return $dbh;
            },
        },
    );
}

sub answer { $_[0]->handle('k')->no_cache->where({id => 'x1'})->one->field('name') }

# The main connection's handle stops answering pings, so the next query outside a transaction replaces it.
sub drop {
    $_[0]->connection->dbh->{Callbacks} = {ping => sub { undef $_; return 0 }};
}

sub in_child {
    my ($code) = @_;
    my $pid = fork // die "Could not fork: $!";
    unless ($pid) {
        my $status = eval { $code->() } // do { print STDERR "child died: $@"; 255 };
        POSIX::_exit($status);
    }
    waitpid($pid, 0);
    return $? >> 8;
}

subtest croaks => sub {
    my $p1  = {dsn => dsn('p1'), primary => 1};
    my %bad = (
        "an odd list"                      => [[a => $p1, 'b'],                                                                            qr/^'pool' must list name => \\%node pairs/],
        "an empty name"                    => [['' => $p1],                                                                                qr/^Each node in 'pool' needs a name/],
        "a reference as a name"            => [[[] => $p1],                                                                                qr/^Each node in 'pool' needs a name/],
        "a strategy word as a name"        => [[any => $p1],                                                                               qr/^The node 'any' cannot be named first, any, or rr/],
        "a repeated name"                  => [[a => $p1, a => {dsn => dsn('p2'), primary => 2}],                                          qr/^Two nodes in 'pool' are named 'a'/],
        "a node that is not a hashref"     => [[a => dsn('p1')],                                                                           qr/^The node 'a' in 'pool' must be a hashref/],
        "an unknown key"                   => [[a => {%$p1, host => 'x'}],                                                                 qr/^Unknown key\(s\) in the node 'a': host\. The keys are: attrs, connect, dsn, fallback, pass, primary, replica, user at/],
        "a nested credentials key"         => [[a => {primary => 1, credentials => {dsn => 'x'}}],                                         qr/^Unknown key\(s\) in the node 'a': credentials/],
        "an unknown shared key"            => [[{dsn => 'x', primary => 1}, a => $p1],                                                     qr/^Unknown key\(s\) in the shared options of 'pool': primary/],
        "connect in the shared options"    => [[{connect => sub { }}, a => $p1],                                                           qr/^Unknown key\(s\) in the shared options of 'pool': connect/],
        "connect with a dsn"               => [[a => {%$p1, connect => sub { }}],                                                          qr/^The node 'a' has 'connect' and 'dsn'\. A connect sub makes its own connection/],
        "connect with a user"              => [[a => {primary => 1, user => 'u', connect => sub { }}],                                     qr/^The node 'a' has 'connect' and 'user'/],
        "connect not a sub"                => [[a => {primary => 1, connect => 'x'}],                                                      qr/^'connect' in the node 'a' must be a code reference/],
        "no dsn and no connect"            => [[a => {primary => 1}],                                                                      qr/^The node 'a' needs a 'dsn', its own or in the shared options, or a 'connect' sub/],
        "no role"                          => [[a => $p1, b => {dsn => dsn('p2')}],                                                        qr/^The node 'b' has no role\. Give it 'primary', 'fallback', or 'replica'/],
        "primary and fallback"             => [[a => {%$p1, fallback => 1}],                                                               qr/^The node 'a' has both 'primary' and 'fallback'/],
        "a bad priority"                   => [[a => {%$p1, primary => 'x'}],                                                              qr/^'primary' in the node 'a' must be a positive whole number, got 'x'/],
        "a negative priority"              => [[a => {%$p1, primary => -1}],                                                               qr/^'primary' in the node 'a' must be a positive whole number, got '-1'/],
        "two primary => 1"                 => [[prod1 => $p1, prod2 => {dsn => dsn('p2'), primary => 1}],                                  qr/^The nodes 'prod1' and 'prod2' both have primary => 1\. Give each a different number/],
        "two fallback => 1"                => [[a => $p1, b => {dsn => dsn('p2'), fallback => 1}, c => {dsn => dsn('f1'), fallback => 1}], qr/^The nodes 'b' and 'c' both have fallback => 1/],
        "no primary"                       => [[a => {dsn => dsn('p1'), fallback => 1, replica => 1}],                                     qr/^'pool' needs at least one node with 'primary'/],
        "attrs that are not a hashref"     => [[a => {%$p1, attrs => []}],                                                                 qr/^'attrs' in the node 'a' must be a hashref/],
        "shared attrs that are not a hash" => [[{attrs => 1}, a => $p1],                                                                   qr/^'attrs' in the shared options of 'pool' must be a hashref/],
        "AutoCommit turned off"            => [[a => {%$p1, attrs => {AutoCommit => 0}}],                                                  qr/^Do not turn AutoCommit off in 'attrs' in the node 'a'/],
    );
    for my $case (sort keys %bad) {
        my ($pool, $error) = @{$bad{$case}};
        like(dies { DBIx::QuickORM->new(pool => $pool) }, $error, "new() croaks on $case");
    }

    like(dies { DBIx::QuickORM->new(pool => {}) }, qr/^'pool' must be an arrayref of nodes/, "pool must be an arrayref");
    for my $form ([credentials => {dsn => dsn('p1')}], [connect => sub { }], [dbh => DBI->connect(dsn('p1'), '', '', {RaiseError => 1})]) {
        like(dies { DBIx::QuickORM->new(pool => [a => $p1], @$form) }, qr/^'pool' cannot be combined with '$form->[0]'\. List every node in the pool/, "pool cannot be combined with $form->[0]");
    }
    like(dies { DBIx::QuickORM->new() }, qr/^new\(\) needs 'pool', or exactly one of 'dbh', 'connect', or 'credentials' at /, "a connection form is required");
    ok(lives { DBIx::QuickORM->new(pool => [a => $p1, b => {dsn => "dbi:SQLite:dbname=$dir/no/such/dir/db", replica => 1}]) }, "new() does not connect a replica, so a dead one does not stop it");
};

subtest merge => sub {
    my $orm = DBIx::QuickORM->new(pool => [{dsn => dsn('p1')}, a => {primary => 1}]);

    my $connected;
    no warnings 'redefine';
    local *DBI::connect = sub { shift; $connected = [@_]; return 1 };
    use warnings 'redefine';

    my $call = sub {
        my $o = bless({pool => [@_]}, 'DBIx::QuickORM');
        $o->_setup_pool;
        $o->{nodes}->{n}->{connector}->();
        return $connected;
    };

    my $forced = {RaiseError => 1, AutoCommit => 1};
    my $shared = {dsn => 'dbi:SQLite:dbname=x', user => 'u', pass => 'p', attrs => {sqlite_see_if_its_a_number => 1, ReadOnly => 0}};
    is($call->($shared, n => {primary => 1}),                               ['dbi:SQLite:dbname=x', 'u',  'p',   {sqlite_see_if_its_a_number => 1, ReadOnly => 0, %$forced}], "a node uses the shared options");
    is($call->($shared, n => {primary => 1, dsn => 'dbi:SQLite:dbname=y'}), ['dbi:SQLite:dbname=y', 'u',  'p',   {sqlite_see_if_its_a_number => 1, ReadOnly => 0, %$forced}], "its own key replaces a shared one");
    is($call->($shared, n => {primary => 1, user => 'ro', pass => undef}),  ['dbi:SQLite:dbname=x', 'ro', undef, {sqlite_see_if_its_a_number => 1, ReadOnly => 0, %$forced}], "an undef key connects without it");
    is($call->($shared, n => {primary => 1, attrs => {ReadOnly => 1}}),     ['dbi:SQLite:dbname=x', 'u',  'p',   {sqlite_see_if_its_a_number => 1, ReadOnly => 1, %$forced}], "attrs merge key by key, and the node's value is used");
    is($call->(n => {primary => 1, dsn => 'dbi:SQLite:dbname=z'}), ['dbi:SQLite:dbname=z', undef, undef, $forced], "the shared options are optional");

    my $code = sub { $connected = 'connect sub'; 1 };
    is($call->($shared, n => {primary => 1, connect => $code}), 'connect sub', "a connect node uses none of the shared options");
};

subtest roles => sub {
    my $orm = DBIx::QuickORM->new(pool => [node('p1', primary => 1), node('p2', primary => 2), node('f1', fallback => 1, replica => 1), node('r1', replica => 1, primary => 0, fallback => undef)]);
    is($orm->connected_to,     'p1', "connected_to() returns the main node's name");
    is($orm->node_roles('p1'), {primary  => 1},               "node_roles() returns the roles a node has");
    is($orm->node_roles('f1'), {fallback => 1, replica => 1}, "node_roles() lists every role a node has");
    is($orm->node_roles('r1'), {replica  => 1},               "and leaves out roles given as 0 or undef");
    like(dies { $orm->node_roles('nope') }, qr/^No node is named 'nope'\. The nodes: f1, p1, p2, r1 at/, "node_roles() croaks on an unknown name");

    $orm->disconnect;
    is($orm->connected_to, undef, "connected_to() is undef while the main connection is closed");

    my $creds = DBIx::QuickORM->new(credentials => {dsn => dsn('p1')});
    is($creds->connected_to,          'primary',      "credentials make one node named primary");
    is($creds->node_roles('primary'), {primary => 1}, "that node has primary => 1");
    my $dbh = DBIx::QuickORM->new(dbh => DBI->connect(dsn('p1'), '', '', {RaiseError => 1, AutoCommit => 1}));
    is($dbh->connected_to, 'primary', "so does dbh");
};

subtest failover => sub {
    %down = (p1 => 1);
    my $orm = DBIx::QuickORM->new(pool => [node('p1', primary => 1), node('p2', primary => 2), node('f1', fallback => 1)], ping_after => 0);
    is($orm->connected_to, 'p2', "new() connects the first node that is up");
    is(answer($orm),       'p2', "and queries go there");

    %down = ();
    is(answer($orm), 'p2', "the main connection stays on its node while it works, even after p1, first in the order, is back");

    drop($orm);
    is(answer($orm),       'p1', "after a drop, the walk starts from the top again");
    is($orm->connected_to, 'p1', "which connected_to() reports");

    %down = (p1 => 1);
    drop($orm);
    is(answer($orm), 'p2', "a drop moves to primary => 2");
    %down = (p1 => 1, p2 => 1);
    drop($orm);
    is(answer($orm), 'f1', "then to the fallback");

    %down = (p1 => 1, p2 => 1, f1 => 1);
    drop($orm);
    my $err = dies { answer($orm) };
    like($err, qr/^No primary or fallback node could connect:\n  p1: p1 is down\n  p2: p2 is down\n  f1: f1 is down\n/, "with every node down, it croaks with each node's error");
    is($orm->connected_to, undef, "and connected_to() returns undef");
    %down = (p1 => 1);
    is(answer($orm), 'p2', "the next call walks again");

    %down = ();
    $orm->reconnect;
    is($orm->connected_to, 'p1', "reconnect() starts from the top");
    $orm->disconnect;
    is(answer($orm), 'p1', "and so does the query after disconnect()");
    %down = ();
};

subtest setup_errors => sub {
    %connects = ();
    %broken   = (p1 => 1);
    like(
        dies { DBIx::QuickORM->new(pool => [node('p1', primary => 1), node('p2', primary => 2)]) },
        qr/^p1 setup failed\n    \(on the node 'p1'\)\n    \(from DBIx::QuickORM->new\(\) at /,
        "new() croaks when the session setup fails on the first node that connects, naming the node",
    );
    ok(!$connects{p2}, "without trying the next node");
    %broken = ();

    %none = (p1 => 1);
    is(DBIx::QuickORM->new(pool => [node('p1', primary => 1), node('p2', primary => 2)])->connected_to, 'p2', "new() moves past a node whose connect sub returns nothing");
    %none = ();
    my $file = __FILE__;
    like(
        dies {
            DBIx::QuickORM->new(connect => sub { undef })
        },
        qr/^The connect sub of the node 'primary' returned no database handle at \Q$file\E line \d+\.\n\z/,
        "a single connect sub that returns nothing croaks at the caller"
    );
    like(
        dies {
            DBIx::QuickORM->new(connect => sub { die "server down\n" })
        },
        qr/^server down\n    \(from DBIx::QuickORM->new\(\) at \Q$file\E line \d+\)\n\z/,
        "a single connect error that ends in a newline is rethrown as it is"
    );
    my $down_later = 0;
    my $flaky      = DBIx::QuickORM->new(connect => sub { die "server down\n" if $down_later; DBI->connect(dsn('p1'), '', '', {RaiseError => 1, AutoCommit => 1, PrintError => 0}) });
    $down_later = 1;
    is(dies { $flaky->reconnect }, "server down\n", "and so it is on reconnect()");
    my $undef_later = 0;
    my $later       = DBIx::QuickORM->new(connect => sub { $undef_later ? undef : DBI->connect(dsn('p1'), '', '', {RaiseError => 1, AutoCommit => 1, PrintError => 0}) });
    $undef_later = 1;
    like(dies { $later->reconnect }, qr/^The connect sub of the node 'primary' returned no database handle at \Q$file\E line \d+\.\n\z/, "and so does reconnect()");

    my $object      = bless({}, 'My::SetupError');
    my $obj_connect = sub {
        my $dbh = DBI->connect(dsn('p1'), '', '', {RaiseError => 1, AutoCommit => 1, PrintError => 0});
        $dbh->{Callbacks} = {map { ($_ => sub { die $object }) } qw/do prepare selectrow_array/};
        return $dbh;
    };
    is(dies { DBIx::QuickORM->new(pool => [a => {primary => 1, connect => $obj_connect}, node('p2', primary => 2)]) }, exact_ref($object), "an error object from the session setup passes through as it is");

    my $single_broken = 0;
    my $single        = DBIx::QuickORM->new(
        connect => sub {
            my $dbh = DBI->connect(dsn('p1'), '', '', {RaiseError => 1, AutoCommit => 1, PrintError => 0});
            $dbh->{Callbacks} = {map { ($_ => sub { die "single setup failed\n" }) } qw/do prepare selectrow_array/} if $single_broken;
            return $dbh;
        },
    );
    $single_broken = 1;
    my $single_err = dies { $single->reconnect };
    like($single_err, qr/^single setup failed\n/, "a single connect form's setup error croaks on reconnect()");
    unlike($single_err, qr/\(on the node/, "without naming a node");

    %broken = ();
    my $orm = DBIx::QuickORM->new(pool => [node('p1', primary => 1), node('p2', primary => 2), node('r1', replica => 1)]);
    %connects = ();
    %broken   = (p1 => 1);
    like(dies { $orm->reconnect }, qr/^p1 setup failed\n    \(on the node 'p1'\)\n/, "reconnect() croaks the same way, naming the node");
    ok(!$connects{p2}, "without trying the next node");
    is($orm->connected_to, undef, "and connected_to() returns undef");

    %none = (p1 => 1);
    $orm->reconnect;
    is($orm->connected_to, 'p2', "reconnect() moves past a node whose connect sub returns nothing");
    %none = %broken = ();

    %broken = (r1 => 1);
    like(dies { $orm->handle('k')->replica('r1')->all }, qr/^r1 setup failed\n    \(on the node 'r1'\)\n/, "a replica whose session setup fails croaks, naming the node");
    like(dies { $orm->ensure_connected },                qr/^r1 setup failed/,                             "and so does ensure_connected()");
    %broken = ();

    is($orm->handle('k')->replica->no_cache->where({id => 'x1'})->one->field('name'), 'r1', "the replica works once fixed");
    $orm->disconnect;
    %down = (r1 => 1);
    like(dies { $orm->handle('k')->replica('r1')->all }, qr/^The replica 'r1' could not connect: r1 is down at \Q$file\E line \d+\.\n\z/, "a named replica that is down croaks at the caller");
    %down = ();

    $orm->disconnect;
    %broken = (p1 => 1);
    like(dies { $orm->ensure_connected }, qr/^p1 setup failed\n    \(on the node 'p1'\)\n/, "ensure_connected() croaks when the main node's session setup fails");
    %broken = ();

    $orm->disconnect;
    %none = (r1 => 1);
    like(dies { $orm->handle('k')->replica('r1')->all }, qr/^The replica 'r1' could not connect: The connect sub of the node 'r1' returned no database handle at /, "a replica whose connect sub returns nothing is down");
    $orm->disconnect;
    my $w = warnings { is($orm->handle('k')->replica('first')->no_cache->where({id => 'x1'})->one->field('name'), 'p1', "a strategy falls back to the main connection") };
    like($w, [qr/^The replica 'r1' could not connect, so queries skip it for 30 seconds\. The error: The connect sub of the node 'r1' returned no database handle at /], "with one warning");
    %none = ();
};

subtest setup_error_after_a_down_replica => sub {
    my $orm = DBIx::QuickORM->new(pool => [node('p1', primary => 1), node('r1', replica => 1), node('r2', replica => 1)]);
    %down   = (r1 => 1);
    %broken = (r2 => 1);
    my $err;
    my $w = warnings {
        $err = dies { $orm->handle('k')->replica('first')->all }
    };
    like($err, qr/^r2 setup failed\n    \(on the node 'r2'\)\n/,                             "a later replica's session setup error croaks");
    like($w,   [qr/^The replica 'r1' could not connect, so queries skip it for 30 seconds/], "after the warning for the replica found down");
    %down = %broken = ();
};

subtest dbh_never_fails_over => sub {
    my $orm = DBIx::QuickORM->new(dbh => DBI->connect(dsn('p1'), '', '', {RaiseError => 1, AutoCommit => 1}));
    is($orm->connected_to, 'primary', "a dbh ORM is on the node named primary");
    like(dies { $orm->reconnect }, qr/^This ORM was given a 'dbh', so it cannot open another database connection/, "it cannot open another connection");
    is($orm->connected_to, 'primary', "so it stays on that node");
};

subtest canon => sub {
    my $orm = DBIx::QuickORM->new(pool => [node('p1', primary => 1), node('p2', primary => 2)], ping_after => 0);
    my $row = $orm->find(k => 'x1');
    ok($orm->is_canon(k => $row), "a row is canonical before the reconnect");

    $orm->reconnect;
    is($orm->connected_to, 'p1', "reconnect() lands on the same node");
    ok(!$orm->is_canon(k => $row), "and the row is no longer canonical");
    like(dies { $row->update({name => 'z'}) }, qr/canon/i, "so writing it croaks under Identity");
    $row->refresh;
    ok($orm->is_canon(k => $row), "refresh() makes the row canonical again");

    %down = (p1 => 1);
    drop($orm);
    is(answer($orm), 'p2', "a drop moves the main connection to p2");
    ok(!$orm->is_canon(k => $row),                  "the row is not canonical either");
    ok(lives { $row->cas_update({name => 'p2b'}) }, "and cas_update() still writes it");
    %down = ();
};

subtest transactions => sub {
    my $orm = DBIx::QuickORM->new(pool => [node('p1', primary => 1), node('p2', primary => 2)], ping_after => 0);
    $orm->txn(sub {
        %down = (p1 => 1);
        drop($orm);
        is(answer($orm),       'p1', "inside a transaction the main connection never switches");
        is($orm->connected_to, 'p1', "and stays on its node");
    });
    is(answer($orm), 'p2', "after the transaction, the next query switches");
    %down = ();
};

subtest second_connections => sub {
    skip_all "fork is emulated with threads on Windows" if $Config{d_pseudofork};

    my $orm = DBIx::QuickORM->new(pool => [node('p1', primary => 1), node('p2', primary => 2)], ping_after => 0);
    %down = (p1 => 1);
    drop($orm);
    answer($orm);
    is([map { $_->field('name') } $orm->handle('k')->forked->all],                   ['p2'], "forked() reads the current main node");
    is(in_child(sub { answer($orm) eq 'p2' && $orm->connected_to eq 'p2' ? 0 : 1 }), 0,      "a forked child connects the main node again");
    %down = ();
};

subtest second_connection_errors => sub {
    skip_all "fork is emulated with threads on Windows" if $Config{d_pseudofork};

    my $orm = DBIx::QuickORM->new(pool => [node('p1', primary => 1), node('p2', primary => 2), node('r1', replica => 1)]);
    is($orm->handle('k')->replica('r1')->count, 1, "the replica is open");

    %broken = (p1 => 1);
    like(dies { $orm->handle('k')->forked->all }, qr/^The forked query failed: p1 setup failed\n    \(on the node .p1.\)\n/, "a main-node forked() whose session setup fails names the node");
    %broken = ();

    %none = (p1 => 1);
    like(dies { $orm->handle('k')->forked->all }, qr/^The forked query failed: The connect sub of the node .p1. returned no database handle at /, "a main-node forked() whose connect sub returns nothing croaks");
    %none = (r1 => 1);
    like(dies { $orm->handle('k')->replica('r1')->forked->all }, qr/^The forked query failed: The connect sub of the node .r1. returned no database handle at /, "so does a replica forked()");
    %none = ();
};

subtest replica_error_text => sub {
    my $orm = DBIx::QuickORM->new(pool => [node('p1', primary => 1), node('r1', replica => 1)]);
    %broken = (r1 => 1);
    my ($named, $strategy) = map {
        my @replica = @$_;
        dies { $orm->handle('k')->replica(@replica)->all }
    } ['r1'], [first => 'r1'];
    is($strategy, $named, "a replica setup error reads the same for a named replica and a strategy");
    my $find = dies { $orm->handle('k')->replica('r1')->find(1) };
    my $line = __LINE__ - 1;
    like($find, qr/\(from find\(\) at \Q${\__FILE__}\E line $line\)\n\z/, "and names the call of find(), not a line inside the ORM");
    %broken = ();

    my $false = bless({}, 'My::FalseError');
    my $orm2  = DBIx::QuickORM->new(
        pool => [
            node('p1', primary => 1),
            r9 => {
                replica => 1,
                connect => sub {
                    my $dbh = DBI->connect(dsn('r1'), '', '', {RaiseError => 1, AutoCommit => 1, PrintError => 0});
                    $dbh->{Callbacks} = {map { ($_ => sub { die $false }) } qw/do prepare selectrow_array/};
                    return $dbh;
                },
            },
        ],
    );
    ok(!eval { $orm2->handle('k')->replica('first')->all; 1 },                "an error object that is false still fails the query");
    ok(ref($@) && Scalar::Util::refaddr($@) == Scalar::Util::refaddr($false), "and passes through as it is");
};

subtest configuration_errors => sub {
    my $bad = sub {
        my ($handle) = @_;
        return (b => {primary => 2, connect => sub { die "b is down\n" if $down{b}; $handle->() }});
    };
    for my $case (
        ["a non-handle",   sub { 'not a handle' }, qr/^The connect sub of the node 'b' returned a handle the ORM cannot use: The connection did not produce a DBI database handle/],
        ["RaiseError off", sub { DBI->connect(dsn('p2'),     '', '', {RaiseError => 0, PrintError => 0, AutoCommit => 1}) }, qr/^The connect sub of the node 'b' returned a handle the ORM cannot use: The database handle must have RaiseError on/],
        ["another driver", sub { DBI->connect('dbi:Sponge:', '', '', {RaiseError => 1, AutoCommit => 1}) }, qr/^The node 'b' uses the driver 'Sponge', but the ORM's first connection uses 'SQLite'\. Every node must use the same driver/],
        )
    {
        my ($name, $handle, $error) = @$case;
        my $orm = DBIx::QuickORM->new(pool => [node('p1', primary => 1), $bad->($handle)], ping_after => 0);
        %down = (p1 => 1);
        drop($orm);
        like(dies { answer($orm) }, $error, "a node whose connect sub returns $name croaks");
        %down = ();
    }
};

subtest replica_choice => sub {
    my $orm = DBIx::QuickORM->new(pool => [node('p1', primary => 1), 4 => {dsn => dsn('r1'), replica => 1}]);
    is($orm->handle('k')->replica('4')->where({id => 'x1'})->one->field('name'), 'r1', "a replica is found by its name, even an all-digit one");
    like(dies { my $h = $orm->handle('k')->replica('5') },  qr/^No replica is named '5'\. The replicas: 4 at/,          "an unknown name croaks");
    like(dies { my $h = $orm->handle('k')->replica('p1') }, qr/^The node 'p1' is not a replica\. Give it replica => 1/, "a node that is not a replica croaks");

    my $none = DBIx::QuickORM->new(credentials => {dsn => dsn('p1')});
    like(dies { my $h = $none->handle('k')->replica('r1') }, qr/^No replica is named 'r1'\. This ORM has no replica nodes at/, "a name on an ORM without replicas croaks");
    my $w = warnings { is($none->handle('k')->replica->where({id => 'x1'})->one->field('name'), 'p1', "replica() without replica nodes reads the main connection") };
    is($w, [], "without a warning");
};

subtest pinning => sub {
    my $orm = DBIx::QuickORM->new(pool => [node('p1', primary => 1), node('p2', primary => 2), node('r1', replica => 1)], ping_after => 0);
    like(dies { $orm->reconnect('nope') }, qr/^No node is named 'nope'\. The nodes: p1, p2, r1 at/, "reconnect() croaks on an unknown node");
    is($orm->connected_to, 'p1', "and keeps its connection");
    like(dies { $orm->reconnect(undef) }, qr/^A node name is required, got undef/, "reconnect(undef) croaks");

    $orm->reconnect('r1');
    is([$orm->connected_to, answer($orm)], ['r1', 'r1'], "reconnect(\$name) moves the main connection to any node, a replica too");
    unless ($Config{d_pseudofork}) {
        is([map { $_->field('name') } $orm->handle('k')->forked->all],                   ['r1'], "background queries follow it");
        is(in_child(sub { answer($orm) eq 'r1' && $orm->connected_to eq 'r1' ? 0 : 1 }), 0,      "a forked child connects the pinned node again");
    }

    drop($orm);
    is(answer($orm), 'r1', "a drop reconnects the pinned node");
    %down = (r1 => 1);
    drop($orm);
    like(dies { answer($orm) }, qr/^r1 is down/, "and croaks when it is down, without moving to another node");
    %down = ();
    is(answer($orm), 'r1', "the pin holds");
    drop($orm);
    $orm->ensure_connected;
    is($orm->connected_to, 'r1', "ensure_connected() replaces a dropped connection on the pinned node");
    %down = (r1 => 1);
    drop($orm);
    like(dies { $orm->ensure_connected }, qr/^r1 is down/, "and croaks when that node is down");
    %down = ();

    $orm->reconnect;
    is($orm->connected_to, 'p1', "reconnect() with no name ends the pin and walks from the top");

    like(dies { $orm->connect('p2') }, qr/^The main connection is already open to the node 'p1'\. Call reconnect\(\$name\) to move it, or disconnect\(\) and then connect\(\$name\)/, "connect() croaks while connected");
    $orm->disconnect;
    $orm->connect('p2');
    is($orm->connected_to, 'p2', "connect(\$name) after disconnect() opens to that node");
    $orm->disconnect;
    $orm->connect;
    is($orm->connected_to, 'p1', "connect() with no name walks from the top");

    my $to = DBIx::QuickORM->new(pool => [node('p1', primary => 1), node('r1', replica => 1)], connect_to => 'r1');
    is($to->connected_to, 'r1', "new(connect_to => \$name) connects to that node");
    like(dies { DBIx::QuickORM->new(pool => [node('p1', primary => 1)], connect_to => 'nope') }, qr/^No node is named 'nope'/, "and croaks on an unknown node");
    %down = (r1 => 1);
    like(dies { DBIx::QuickORM->new(pool => [node('p1', primary => 1), node('r1', replica => 1)], connect_to => 'r1') }, qr/^r1 is down/, "or when that node is down, without trying another");
    %down = ();
};

subtest connect_to_undef => sub {
    %connects = ();
    my $orm = DBIx::QuickORM->new(pool => [node('p1', primary => 1), node('r1', replica => 1)], connect_to => undef);
    is(\%connects,         {},    "new(connect_to => undef) connects nothing");
    is($orm->connected_to, undef, "connected_to() returns undef");
    my $pending = qr/^This ORM has not connected yet \(it was built with connect_to => undef, or by clone\(\)\)\. Call connect\(\) or connect\(\$name\) first/;
    like(dies { answer($orm) },           $pending, "a query croaks");
    like(dies { $orm->db_map },           $pending, "so does db_map()");
    like(dies { $orm->ensure_connected }, $pending, "and ensure_connected()");
    ok(lives { $orm->disconnect }, "disconnect() has nothing to close");
    is(\%connects, {}, "nothing connected");
    $orm->connect;
    is([$orm->connected_to, answer($orm)], ['p1', 'p1'], "connect() opens it");

    my $re = DBIx::QuickORM->new(pool => [node('p1', primary => 1), node('r1', replica => 1)], connect_to => undef);
    $re->reconnect('r1');
    is($re->connected_to, 'r1', "reconnect(\$name) opens a waiting ORM too");
};

subtest first_connect_errors => sub {
    my $db = DBI->connect(dsn('p2'), '', '', {RaiseError => 1});
    $db->do('CREATE TABLE m (id INTEGER PRIMARY KEY)');

    # Only p2 has the table 'm', so the map setup for read_back fails on p1.
    my $builds = 0;
    my $orm    = DBIx::QuickORM->new(pool => [node('p2', primary => 1), node('p1', primary => 2)], connect_to => undef, rescan => 1, read_back => {m => 'full'}, _build_schema => sub { $builds++ });
    like(dies { $orm->connect('p1') }, qr/^'read_back' names the table 'm', which is not in the database map/, "a map setup error croaks");
    is($orm->connected_to, undef, "and leaves the ORM not connected");
    like(dies { answer($orm) }, qr/^This ORM has not connected yet/, "so a query croaks");
    $orm->connect('p2');
    is([$orm->connected_to, answer($orm)], ['p2', 'p2'], "connect() runs the first connect again");
    is($builds,                            1,            "without building the schema again");

    my $tries = 0;
    my $died  = DBIx::QuickORM->new(pool => [node('p1', primary => 1)], connect_to => undef, _build_schema => sub { die "build failed\n" unless $tries++ });
    like(dies { $died->connect }, qr/^build failed/, "a failed build croaks");
    $died->connect;
    is([$died->connected_to, $tries], ['p1', 2], "and builds again on the next connect");

    $db->do('DROP TABLE m');
};

subtest clone => sub {
    my $scans = 0;
    my $scan  = \&DBIx::QuickORM::Dialect::scan;
    no warnings 'redefine';
    local *DBIx::QuickORM::Dialect::scan = sub { $scans++; $scan->(@_) };
    use warnings 'redefine';

    my $orm = DBIx::QuickORM->new(pool => [node('p1', primary => 1), node('r1', replica => 1)], rescan => 1);
    my $row = $orm->find(k => 'x1');
    is($scans, 1, "new() scans");
    $orm->handle('k')->replica('r1')->count;

    %connects = ();
    my $clone = $orm->clone;
    is($clone->connected_to, undef, "a clone is not connected");
    $clone->connect('r1');
    is(\%connects,           {r1 => 1}, "connecting a clone to a replica never calls the primary's connect sub");
    is($scans,               1,         "and reuses the original's cached scan instead of scanning");
    is($clone->connected_to, 'r1',      "the clone is pinned to r1");
    is($orm->connected_to,   'p1',      "the source is still on p1");
    ok(!$clone->is_canon(k => $row), "the source's rows are not canonical in the clone");

    my $theirs = $clone->find(k => 'x1');
    ok($clone->is_canon(k => $theirs), "the clone's own rows are canonical in it");
    $theirs->update({name => 'r1b'});
    is($clone->handle('k')->no_cache->one->field('name'), 'r1b', "a clone's row writes through the clone");
    is(answer($orm),                                      'p1',  "not through the source");
    $theirs->update({name => 'r1'});

    $orm->disconnect;
    is($clone->connected_to,                                                             'r1', "closing the source leaves the clone open");
    is(in_child(sub { answer($clone) eq 'r1' && $clone->connected_to eq 'r1' ? 0 : 1 }), 0,    "a forked child of the clone connects the pinned node again")
        unless $Config{d_pseudofork};

    my $re = $orm->clone(rescan => 1, connect_to => 'p1');
    is([$re->connected_to, $scans],                                       ['p1', 2], "clone(rescan => 1) scans again");
    is($orm->clone->clone->connect('r1')->db_map->table_ref('k') ? 1 : 0, 1,         "a clone of a clone keeps the map");
    is($scans,                                                            2,         "without scanning");
    DBIx::QuickORM::Connection->_forget_scans;
    is([$orm->clone->connect('r1')->db_map->table_ref('k') ? 1 : 0, $scans], [1, 3], "once the original's scan is no longer cached, a clone scans its own database");
    like(dies { $orm->clone(pool => []) }, qr/^clone\(\) takes only 'connect_to' and 'rescan', not 'pool'\. Build an ORM with other settings with new\(\) at \Q${\__FILE__}\E line ${\__LINE__}\.$/, "clone() takes no other new() argument");

    like(dies { DBIx::QuickORM->new(dbh => DBI->connect(dsn('p1'), '', '', {RaiseError => 1, AutoCommit => 1}))->clone }, qr/^An ORM given a 'dbh' cannot be cloned, since the clone would share the handle\. Build the ORM with 'connect'/, "an ORM given a dbh cannot be cloned");

    my $memory = DBIx::QuickORM->new(credentials => {dsn => 'dbi:SQLite::memory:'});
    like(dies { $memory->clone }, qr/^This ORM's database cannot be opened by a second connection \(an in-memory SQLite database, or DuckDB\), so clone\(\) cannot be used/, "a connected in-memory ORM cannot be cloned");
    ok(lives { DBIx::QuickORM->new(credentials => {dsn => 'dbi:SQLite::memory:'}, connect_to => undef)->clone }, "one that never connected is not checked");

    # The scan cache key does not hold the dialect, so the clone gets the dialect the original was given.
    is(ref(DBIx::QuickORM->new(credentials => {dsn => dsn('p1')}, dialect => 'DBIx::QuickORM::Test::Dialect::Acme')->clone->clone->connect->dialect), 'DBIx::QuickORM::Test::Dialect::Acme', "a clone keeps the dialect");
};

done_testing;
