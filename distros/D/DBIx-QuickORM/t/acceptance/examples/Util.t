# Test origin: AI
use Test2::Require::AuthorTesting;
# This test runs copies of the code examples in lib/DBIx/QuickORM/Util.pm. Whenever an example
# there changes, change its copy here to match: t/acceptance/Examples.t fails while any example has
# no copy in an example test.
use Test2::V0;

# SYNOPSIS
{
    package My::Things;
    my %THINGS = (ann => 1);
    sub lookup { $THINGS{$_[0]} // die "No thing named '$_[0]' at Things.pm line 3.\n" }

    use DBIx::QuickORM::Util qw/croak_at rethrow_at/;

    sub find_thing {
        my @frame = caller();    # the user's call

        croak_at(\@frame, "find_thing() needs a name") unless @_;

        my $thing = eval { lookup(@_) };
        rethrow_at(\@frame, 'find_thing()', $@) unless $thing;
        return $thing;
    }
}

is(My::Things::find_thing('ann'), 1, "find_thing() finds a thing");
like(dies { My::Things::find_thing() },      qr/^find_thing\(\) needs a name at \S+ line \d+\.\n\z/,                                    "croak_at names the caller's line");
like(dies { My::Things::find_thing('bob') }, qr/^No thing named 'bob' at Things\.pm line 3\.\n    \(from find_thing\(\) at \S+ line \d+\)\n\z/, "rethrow_at adds the caller's line");

# croak_at
{
    use DBIx::QuickORM::Util qw/croak_at/;

    my @frame = ('main', 'app.pl', 12);
    my $err   = eval { croak_at(\@frame, "Bad value"); 1 } ? '' : $@;    # "Bad value at app.pl line 12.\n"

    is($err, "Bad value at app.pl line 12.\n", "the frame's file and line");
}

# rethrow_at
{
    use DBIx::QuickORM::Util qw/rethrow_at/;

    my @frame = ('main', 'app.pl', 12);
    my $err   = eval { rethrow_at(\@frame, 'temp_table()', "No columns at Lib.pm line 40.\n"); 1 } ? '' : $@;
    # "No columns at Lib.pm line 40.\n    (from temp_table() at app.pl line 12)\n"

    is($err, "No columns at Lib.pm line 40.\n    (from temp_table() at app.pl line 12)\n", "keeps its location and adds the call's");
}

# user_call
{

    package DBIx::QuickORM::TestReader;
    use DBIx::QuickORM::Util qw/rethrow_at user_call/;
    sub read_rows { die "No rows at Lib.pm line 40.\n" }

    sub all {
        my $rows = eval { read_rows() };
        rethrow_at(user_call(), 'all()', $@) unless $rows;    # adds "(from all() at app.pl line 8)"
        return $rows;
    }

    package main;
    like(dies { DBIx::QuickORM::TestReader::all() }, qr/^No rows at Lib\.pm line 40\.\n    \(from all\(\) at \Q${\__FILE__}\E line ${\__LINE__}\)\n\z/, "names the call from outside the ORM");
}

# is_marker
{
    use DBIx::QuickORM::Util qw/is_marker is_sql/;
    use DBIx::QuickORM::Value qw/raw sql/;

    my $marked = is_marker(raw('{}'));    # 1
    my $plain  = is_marker('text');       # 0

    is([$marked, $plain], [1, 0], "is_marker");

    # is_sql
    my $literal = is_sql(sql('NOW()'));    # 1
    my $other   = is_sql(raw('NOW()'));    # 0

    is([$literal, $other], [1, 0], "is_sql");
}

# load_class
{
    use DBIx::QuickORM::Util qw/load_class/;

    my $ok   = load_class('The JSON type', 'DBIx::QuickORM::Type::JSON');
    my $have = load_class('My plugin', 'My::Optional::Plugin', 1);    # 0, because it is not installed

    is([$ok, $have], [1, 0], "load_class");
}

done_testing;
