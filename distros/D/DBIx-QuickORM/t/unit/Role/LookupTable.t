# Test origin: AI
use Test2::V0;

use DBIx::QuickORM::Role::LookupTable;

{

    package My::Lookup;
    use Role::Tiny::With;

    our @LOOKED;
    sub new    { my $class = shift; bless {@_}, $class }
    sub debug  { $_[0]->{debug} }
    sub lookup { push @LOOKED => [@_[1, 2]]; 'found' }
    {
        no strict 'refs';
        *{"My::Lookup::$_"} = sub { }
            for qw/caches ingest ingest_many store update_entry gone forget clear remove_table is_canon canon_status begin_root push_level commit_level rollback_level clear_txn_levels/;
    }

    with 'DBIx::QuickORM::Role::LookupTable';
}

subtest requires => sub {
    like(
        dies {

            package My::Partial;
            Role::Tiny->apply_roles_to_package('My::Partial', 'DBIx::QuickORM::Role::LookupTable');
        },
        qr/missing caches, debug, ingest/,
        "A class missing the required methods cannot compose it",
    );
};

subtest lookup_value => sub {
    my $lookup = My::Lookup->new;
    is($lookup->lookup_value(users => id => 7), 'found',                "lookup_value calls lookup");
    is(\@My::Lookup::LOOKED,                    [[users => {id => 7}]], "with the key as a hash");
};

subtest differ => sub {
    my $LT = 'My::Lookup';
    ok(!$LT->differ(undef, undef), "NULL equals NULL");
    ok($LT->differ(undef,  ''),    "NULL differs from an empty string");
    ok($LT->differ('0',    undef), "A value differs from NULL");
    ok(!$LT->differ(1,     '1'),   "Equal as strings do not differ");
    ok($LT->differ('1.0',  1),     "Values unequal as strings differ, even when numerically equal");
    ok(!My::Lookup->new->differ('x', 'x'), "Callable on an instance");
};

subtest canon_reason => sub {
    my $plain  = My::Lookup->new;
    my $traced = My::Lookup->new(debug => 1);
    my $frame  = ['main', 'x.pl', 3, 'DBIx::QuickORM::find'];

    is($plain->canon_reason({cause => 'txn'}), 'it was read before the open transaction began, and rows from before a transaction are not canonical in it.', "A cause with no call to name");
    is(
        $plain->canon_reason({cause => 'replaced'}),
        'the row was fetched or written again elsewhere in the code, leaving this copy stale. Construct the ORM with debug => 1 to record which call did it.',
        "Without debug it says how to record the call",
    );
    is($traced->canon_reason({cause => 'replaced'}),                         'the row was fetched or written again elsewhere in the code, leaving this copy stale.',                                                                                                                                                                                 "With debug and no call known, just the cause");
    is($traced->canon_reason({cause => 'deleted', by => $frame}),            'the row was deleted. Deleted by DBIx::QuickORM::find call in x.pl at line 3.',                                                                                                                                                                                         "The call that did it");
    is($traced->canon_reason({cause => 'not_cached', last_clear => $frame}), 'the row cache holds no copy of it (another copy took its place and is gone now, it was read around the cache or before a reconnect or a fork, its transaction rolled back, or the cache was cleared). Last cache clear: DBIx::QuickORM::find call in x.pl at line 3.', "The last clear for a row not cached");
    is($plain->canon_reason({cause => 'mine'}),                              "the cause is 'mine'.",                                                                                                                                                                                                                                                 "An unknown cause is named");
};

done_testing;
