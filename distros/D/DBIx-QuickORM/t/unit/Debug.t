# Test origin: AI
use Test2::V0;

use DBIx::QuickORM::Debug;
use DBIx::QuickORM::LookupTable::Identity;

{

    package DBIx::QuickORM::TestEntry;    # stands for the ORM's own code
    sub save  { my ($class, $debug) = @_; return $class->_save($debug) }
    sub _save { $_[1]->caller }
    sub txn   { $_[1]->() }

    package My::RowCache;
    our @ISA = ('DBIx::QuickORM::LookupTable::Identity');
    sub store { $_[1]->caller }
}

my $FILE = __FILE__;
my $none = do { package DBIx::QuickORM::TestEntry; DBIx::QuickORM::Debug->new->caller };

my $one = ['main', 'one.pl', 1, 'DBIx::QuickORM::find'];
my $two = ['main', 'two.pl', 2, 'DBIx::QuickORM::clear_cache'];

subtest caller => sub {
    my $debug = DBIx::QuickORM::Debug->new;
    my $save  = 'DBIx::QuickORM::TestEntry::save';

    is(DBIx::QuickORM::TestEntry->save($debug), ['main', $FILE, __LINE__, $save], "The call from outside the library is found below the library's own");

    my $line;
    my $got = DBIx::QuickORM::TestEntry->txn(sub {
        $line = __LINE__ + 1;
        eval { DBIx::QuickORM::TestEntry->save($debug) }
    });
    is($got, ['main', $FILE, $line, $save], "In a block that the library runs, the call in the block is found, not the one that runs it");

    $got = DBIx::QuickORM::TestEntry->txn(sub { My::RowCache->store($debug) });
    is($got->[0], 'main', "A lookup table class of the user's own counts as the library's code");
    is($none,     undef,  "Without a call from outside there is no frame");
};

subtest notes => sub {
    my $debug = DBIx::QuickORM::Debug->new;
    my $data  = {id => 1};

    is($debug->decanon($data),    undef, "No note at first");
    is($debug->deleted_by($data), undef, "nor a deleting call");

    $debug->note_decanon(replaced => $data);
    is($debug->decanon($data), ['replaced', ['main', $FILE, __LINE__ - 1, 'DBIx::QuickORM::Debug::note_decanon']], "A note holds the call that led to it");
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
    is($debug->deleted_by($data)->[2], __LINE__ - 1, "A later delete replaces the older frame");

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
    is($debug->last_clear('posts')->[2], __LINE__ - 1, "A later clear of that table replaces the frame");

    { local $debug->{caller} = $one; $debug->note_clear }
    is($debug->last_clear('users'), $one, "Clearing everything resets the table records");
};

subtest with_caller => sub {
    my $debug = DBIx::QuickORM::Debug->new;
    my @got   = $debug->with_caller(['A', 'a.pl', 1, 'x'], sub { ($debug->caller->[0], wantarray ? 'list' : 'scalar') });
    is(\@got,               ['A', 'list'], "with_caller gives the frame to the code, which runs in the caller's context");
    is($debug->caller->[0], 'main',        "and takes it back after");

    my $inner;
    $debug->with_caller(
        ['Outer', 'o.pl', 1, 'x'],
        sub {
            $debug->with_caller(['Inner', 'i.pl', 2, 'y'], sub { $inner = $debug->caller->[0] });
        }
    );
    is($inner, 'Outer', "the outermost given frame wins");

    like(
        dies {
            $debug->with_caller(sub { 1 })
        },
        qr/^with_caller\(\) takes a frame arrayref and a code reference/,
        "It needs both"
    );
};

done_testing;
