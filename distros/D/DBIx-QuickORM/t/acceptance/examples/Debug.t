# Test origin: AI
use Test2::Require::AuthorTesting;
# This test runs copies of the code examples in lib/DBIx/QuickORM/Debug.pm. Whenever an example there
# changes, change its copy here to match: t/acceptance/Examples.t fails while any example has no copy
# in an example test.
use Test2::V0;
use lib 't/lib';

use DBIx::QuickORM;
use DBIx::QuickORM::Debug;
use DBIx::QuickORM::Test::Examples;

do_for_pg {
    my ($db) = @_;
    $db->connect->do($SCHEMA);
    my %credentials = (dsn => $db->connect_string, user => $db->username, pass => $db->password);

    # The caller slot
    my $orm = DBIx::QuickORM->new(credentials => \%credentials, debug => 1);
    my $seen;
    my $save = sub {
        my $debug = $orm->debug;
        local $debug->{caller} = [(caller(0))[0 .. 3]] if $debug && !$debug->{caller};
        $seen = $debug->caller;
    };
    $save->();
    is($seen->[0],          'main', "the slot holds the caller's frame");
    is($orm->debug->caller, undef,  "and clears on return");

    # with_caller
    {
        my $debug = $orm->debug;
        $debug->with_caller([(caller(0))[0 .. 3]], sub { $orm->clear_cache('users') });
        my $who = $debug->last_clear('users');    # names this frame

        ok($who, "the clear is noted with the frame given");
        is($debug->caller, undef, "and the slot clears on return");
    }

    # SYNOPSIS
    {
        my $orm   = DBIx::QuickORM->new(credentials => \%credentials, debug => 1);
        my $debug = $orm->debug;
        my $frame = $debug->caller;                                                  # [$package, $file, $line, $method] or undef

        isa_ok($debug, ['DBIx::QuickORM::Debug'], "debug => 1 builds one");
        is($frame, undef, "no call in progress");
    }

    # decanon
    {
        my $debug = DBIx::QuickORM::Debug->new;
        my $data  = {id => 1, name => 'Ann'};
        {
            local $debug->{caller} = ['My::App', 'lib/My/App.pm', 12, 'DBIx::QuickORM::find'];
            $debug->note_decanon(replaced => $data);
        }

        my $note = $debug->decanon($data);
        # ['replaced', ['My::App', 'lib/My/App.pm', 12, 'DBIx::QuickORM::find']]

        is($note, ['replaced', ['My::App', 'lib/My/App.pm', 12, 'DBIx::QuickORM::find']], "the note");
    }

    # deleted_by
    {
        my $debug = DBIx::QuickORM::Debug->new;
        my $data  = {id => 1, name => 'Ann'};
        {
            local $debug->{caller} = ['main', 'app.pl', 7, 'DBIx::QuickORM::Row::delete'];
            $debug->note_deleted($data);
        }
        my $by = $debug->deleted_by($data);    # ['main', 'app.pl', 7, 'DBIx::QuickORM::Row::delete']

        is($by, ['main', 'app.pl', 7, 'DBIx::QuickORM::Row::delete'], "the frame");
    }

    # last_clear
    {
        my $debug = DBIx::QuickORM::Debug->new;
        {
            local $debug->{caller} = ['main', 'app.pl', 3, 'DBIx::QuickORM::clear_cache'];
            $debug->note_clear;    # everything
        }
        $debug->note_clear('posts');    # one table, with no call in progress

        my $users = $debug->last_clear('users');    # ['main', 'app.pl', 3, 'DBIx::QuickORM::clear_cache']
        my $posts = $debug->last_clear('posts');    # undef, because the table's own record is newer

        is($users, ['main', 'app.pl', 3, 'DBIx::QuickORM::clear_cache'], "the clear of everything");
        is($posts, undef,                                                "the newer table record wins");
    }
};

done_testing;
