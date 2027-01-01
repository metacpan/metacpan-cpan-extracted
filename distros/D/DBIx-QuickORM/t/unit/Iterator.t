# Test origin: AI
use Test2::V0;

use Config qw/%Config/;
use DBIx::QuickORM::Iterator;

my $it = DBIx::QuickORM::Iterator->_from_query({rows => [{id => 1}, {id => 2}, {id => 3}], build => sub { "row $_[0]->{id}" }});

is($it->next,  'row 1', "next hands out the first row through build");
is($it->next,  'row 2', "then the second");
is($it->first, 'row 1', "first does not move the position");
is($it->last,  'row 3', "neither does last");
is($it->next,  'row 3', "next continues");
is($it->next,  undef,   "and is undef at the end");
is($it->next,  undef,   "and stays undef");
$it->reset;
is($it->next,  'row 1',                     "reset starts again");
is([$it->all], ['row 1', 'row 2', 'row 3'], "all hands out every row");
is($it->next,  'row 2',                     "without moving the position");
like(dies { $it->only }, qr/^only\(\) found more than one row/, "only croaks on more than one row");

my $plain = DBIx::QuickORM::Iterator->_from_query({rows => [{id => 1}]});
ref_is($plain->only, $plain->rows->[0], "Without build the row data is handed out; only gives the one row");
is($plain->build,                undef,   "so build() returns undef");
is($it->build->($it->rows->[1]), 'row 2', "With one, build() returns the code that builds a row");

my $empty = DBIx::QuickORM::Iterator->_from_query({rows => []});
is([$empty->next, $empty->first, $empty->last, $empty->only], [undef, undef, undef, undef], "An empty iterator gives undef");
is([$empty->all],                                             [],                           "and no rows");

subtest single => sub {
    my $one = DBIx::QuickORM::Iterator->_from_query({rows => [{id => 1}]}, 'single');
    is($one->only, {id => 1}, "only works under single");
    is($one->next, {id => 1}, "next gives the row");
    is($one->next, undef, "and asking again past the end is not misuse");

    my $two = DBIx::QuickORM::Iterator->_from_query({rows => [{id => 1}, {id => 2}]}, 'single');
    is($two->next, {id => 1}, "The first row of a single iterator is fine");
    like(dies { $two->next }, qr/^This iterator is for a single row/, "asking for a second croaks");
    like(dies { $two->all },  qr/^This iterator is for a single row/, "and so does all");
    like(dies { $two->last }, qr/^This iterator is for a single row/, "and last");
};

subtest multi => sub {
    my $multi = DBIx::QuickORM::Iterator->_from_query({rows => [{id => 1}]}, 'multi');
    like(dies { $multi->only }, qr/^only\(\) does not work here, because this link can lead to many rows/, "only always croaks under multi");
    is($multi->next, {id => 1}, "the rest works");
};

subtest methods_without_arguments => sub {
    my $it = DBIx::QuickORM::Iterator->_from_query({rows => [{id => 1}, {id => 2}]});
    for my $method (qw/next first last all only ready/) {
        my $expect = "$method() takes no arguments. Put a condition on the handle, with where() or and(), before you call iter() at " . __FILE__ . ' line ' . (__LINE__ + 1) . '.';
        like(dies { my @got = $it->$method({id => 2}) }, qr/^\Q$expect\E/, "$method() croaks for a condition");
    }
    is($it->next, {id => 1}, "The position does not move");
    like(dies { $it->reset(0) }, qr/^reset\(\) takes no arguments at \Q${\__FILE__}\E line/, "reset() croaks for a position");
};

subtest pending => sub {
    my ($ready, @calls) = (0);
    my $pending = sub {
        return {
            ready   => sub { push @calls => 'ready'; $ready },
            collect => sub {
                push @calls => 'collect';
                ([{id => 1}, {id => 2}], sub { "row $_[0]->{id}" });
            },
            cancel => sub { push @calls => 'cancel' },
        };
    };

    my $it = DBIx::QuickORM::Iterator->_from_query({pending => $pending->()});
    is($it->rows, undef, "A pending iterator has no rows yet");
    ok(!$it->ready, "ready is false while the query is not ready");
    $ready = 1;
    ok($it->ready, "and true once it is");
    is(\@calls,    [qw/ready ready collect/], "which collects the rows at once");
    is([$it->all], ['row 1', 'row 2'],        "the rows are built as usual");
    ok($it->ready, "a collected iterator stays ready");
    undef $it;
    is(\@calls, [qw/ready ready collect/], "and is not cancelled when freed");

    @calls = ();
    $it    = DBIx::QuickORM::Iterator->_from_query({pending => $pending->()});
    is($it->next, 'row 1',     "next waits for the rows");
    is(\@calls,   ['collect'], "collecting without asking whether it is ready");

    @calls = ();
    $it    = DBIx::QuickORM::Iterator->_from_query({pending => $pending->()});
    $it->reset;
    is(\@calls,   [],      "reset does not wait for a pending iterator's rows");
    is($it->next, 'row 1', "and the reads still collect them");

    @calls = ();
    $it    = DBIx::QuickORM::Iterator->_from_query({pending => $pending->()});
    undef $it;
    is(\@calls, ['cancel'], "A pending iterator freed before collection cancels its query");

    @calls = ();
    $it    = DBIx::QuickORM::Iterator->_from_query({pending => {%{$pending->()}, collect => sub { push @calls => "collect"; die "boom\n" }}});
    like(dies { $it->all }, qr/^boom/, "A failed collection throws");
    like(dies { $it->$_ },  qr/^boom/, "and $_ throws it again") for qw/next all first last only/;
    ok(lives { $it->reset }, "reset only rewinds, so it does not throw");
    is(\@calls, ["collect"], "collecting only once");

    # Fork is emulated with threads on Windows, and _exit there ends the whole test.
    subtest inherited => sub {
        skip_all "fork is only emulated here" if $Config{d_pseudofork};
        $it = DBIx::QuickORM::Iterator->_from_query({pending => $pending->()});
        my $pid = fork // die "Could not fork: $!";
        unless ($pid) {
            my $err = (dies { $it->next }) // '';
            undef $it;
            require POSIX;
            POSIX::_exit($err =~ m/^This iterator's query was started in process \d+, so it cannot be read in process $$/ && !grep({ $_ eq 'cancel' } @calls) ? 0 : 1);
        }
        waitpid($pid, 0);
        is($?, 0, "A child cannot collect or cancel an iterator it inherited");
    };

    subtest shared => sub {
        @calls = ();
        my $query = {pending => $pending->()};
        my $one   = DBIx::QuickORM::Iterator->_from_query($query);
        my $two   = DBIx::QuickORM::Iterator->_from_query($query);
        undef $one;
        is(\@calls,    [],      "Freeing one of two iterators over a pending query does not cancel it");
        is($two->next, 'row 1', "the other collects it");
        my $three = DBIx::QuickORM::Iterator->_from_query($query);
        is($three->next, 'row 1',     "a later iterator over the query reads the collected rows");
        is($two->next,   'row 2',     "each at its own position");
        is(\@calls,      ['collect'], "collected once for all of them");

        @calls = ();
        $query = {pending => $pending->()};
        $one   = DBIx::QuickORM::Iterator->_from_query($query);
        $two   = DBIx::QuickORM::Iterator->_from_query($query);
        undef $one;
        undef $two;
        is(\@calls, ['cancel'], "Freeing the last one cancels it");

        $query = {pending => {%{$pending->()}, collect => sub { die "boom\n" }}};
        $one   = DBIx::QuickORM::Iterator->_from_query($query);
        $two   = DBIx::QuickORM::Iterator->_from_query($query);
        like(dies { $one->all }, qr/^boom/, "A failed collection throws");
        like(dies { $two->all }, qr/^boom/, "for every iterator sharing the query");
    };
};

done_testing;
