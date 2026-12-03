# Test origin: AI
use Test2::V0;

use DBIx::QuickORM::Debug;

my $one = ['main', 'one.pl', 1, 'DBIx::QuickORM::find'];
my $two = ['main', 'two.pl', 2, 'DBIx::QuickORM::clear_cache'];

subtest caller => sub {
    my $debug = DBIx::QuickORM::Debug->new;
    is($debug->caller, undef, "No call in progress at first");
    {
        local $debug->{caller} = $one;
        is($debug->caller, $one, "The slot is set with local");
    }
    is($debug->caller, undef, "and clears with its scope");
};

subtest notes => sub {
    my $debug = DBIx::QuickORM::Debug->new;
    my $data  = {id => 1};

    is($debug->decanon($data),    undef, "No note at first");
    is($debug->deleted_by($data), undef, "nor a deleting call");

    $debug->note_decanon(replaced => $data);
    is($debug->decanon($data), ['replaced', undef], "A note without a call in progress has no frame");
    {
        local $debug->{caller} = $one;
        $debug->note_decanon(cache_cleared => $data);
        $debug->note_deleted($data);
        $debug->note_decanon(replaced => undef);
    }
    is($debug->decanon($data),    ['cache_cleared', $one], "A later note replaces it, with the call");
    is($debug->deleted_by($data), $one,                    "The deleting call is noted");
    is($data,                     {id => 1},               "Nothing is stored in the hash");

    $debug->note_deleted($data);
    is($debug->deleted_by($data), undef, "A later delete with no call in progress replaces the older frame");

    is(DBIx::QuickORM::Debug->new->decanon($data), undef, "Notes belong to their Debug object");
};

subtest clears => sub {
    my $debug = DBIx::QuickORM::Debug->new;
    is($debug->last_clear('users'), undef, "No clear at first");

    { local $debug->{caller} = $one; $debug->note_clear }
    is($debug->last_clear('users'), $one, "Clearing everything counts for every table");

    { local $debug->{caller} = $two; $debug->note_clear('users') }
    is($debug->last_clear('users'), $two, "A table's own clear wins");
    is($debug->last_clear('posts'), $one, "and leaves the others");

    $debug->note_clear('posts');
    is($debug->last_clear('posts'), undef, "A table clear with no call in progress still wins");

    { local $debug->{caller} = $one; $debug->note_clear }
    is($debug->last_clear('users'), $one, "Clearing everything resets the table records");
};

subtest with_caller => sub {
    my $debug = DBIx::QuickORM::Debug->new;
    my @got   = $debug->with_caller(['A', 'a.pl', 1, 'x'], sub { ($debug->caller->[0], wantarray ? 'list' : 'scalar') });
    is(\@got,          ['A', 'list'], "with_caller sets the slot for the code, which runs in the caller's context");
    is($debug->caller, undef,         "and clears it after");

    my $inner;
    $debug->with_caller(
        ['Outer', 'o.pl', 1, 'x'],
        sub {
            $debug->with_caller(['Inner', 'i.pl', 2, 'y'], sub { $inner = $debug->caller->[0] });
        }
    );
    is($inner, 'Outer', "the outermost frame wins");

    like(
        dies {
            $debug->with_caller(sub { 1 })
        },
        qr/^with_caller\(\) takes a frame arrayref and a code reference/,
        "It needs both"
    );
};

done_testing;
