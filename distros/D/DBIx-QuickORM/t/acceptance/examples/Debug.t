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

    # SYNOPSIS
    {
        my $orm   = DBIx::QuickORM->new(credentials => \%credentials, debug => 1);
        my $debug = $orm->debug;

        $orm->clear_cache('users');
        my $frame = $debug->last_clear('users');    # [$package, $file, $line, 'DBIx::QuickORM::clear_cache']

        isa_ok($debug, ['DBIx::QuickORM::Debug'], "debug => 1 builds one");
        is($frame, ['main', __FILE__, __LINE__ - 4, 'DBIx::QuickORM::clear_cache'], "and it names the call");
    }

    # caller
    {
        {

            package My::RowCache;
            use parent 'DBIx::QuickORM::LookupTable::Identity';

            # Also says which call cleared the cache.
            sub forget {
                my $self = shift;
                if (my $debug = $self->debug) {
                    my ($package, $file, $line, $method) = @{$debug->caller};
                    warn "$method cleared the row cache at $file line $line\n";
                }
                return $self->SUPER::forget(@_);
            }
        }

        local $INC{'My/RowCache.pm'} = __FILE__;
        my $orm     = DBIx::QuickORM->new(credentials => \%credentials, debug => 1, lookup => '+My::RowCache');
        my $cleared = warning { $orm->clear_cache('users') };
        is($cleared, "DBIx::QuickORM::clear_cache cleared the row cache at ${\__FILE__} line ${\(__LINE__ - 1)}\n", "a row cache of your own can name the call");
    }

    # with_caller
    {
        my $orm   = DBIx::QuickORM->new(credentials => \%credentials, debug => 1);
        my $debug = $orm->debug;
        $debug->with_caller([(caller(0))[0 .. 3]], sub { $orm->clear_cache('users') });
        my $who = $debug->last_clear('users');    # names this frame

        is($who->[0], 'DBIx::QuickORM::Test::Examples', "the clear is recorded with the frame given");
    }

    # decanon
    {
        my $debug = DBIx::QuickORM::Debug->new;
        my $data  = {id => 1, name => 'Ann'};
        my $frame = ['My::App', 'lib/My/App.pm', 12, 'DBIx::QuickORM::find'];
        $debug->with_caller($frame, sub { $debug->note_decanon(replaced => $data) });

        my $note = $debug->decanon($data);
        # ['replaced', ['My::App', 'lib/My/App.pm', 12, 'DBIx::QuickORM::find']]

        is($note, ['replaced', ['My::App', 'lib/My/App.pm', 12, 'DBIx::QuickORM::find']], "the note");
    }

    # deleted_by
    {
        my $debug = DBIx::QuickORM::Debug->new;
        my $data  = {id => 1, name => 'Ann'};
        my $frame = ['main', 'app.pl', 7, 'DBIx::QuickORM::Row::delete'];
        $debug->with_caller($frame, sub { $debug->note_deleted($data) });
        my $by = $debug->deleted_by($data);    # ['main', 'app.pl', 7, 'DBIx::QuickORM::Row::delete']

        is($by, ['main', 'app.pl', 7, 'DBIx::QuickORM::Row::delete'], "the frame");
    }

    # last_clear
    {
        my $debug  = DBIx::QuickORM::Debug->new;
        my @frames = map { ['main', 'app.pl', $_, 'DBIx::QuickORM::clear_cache'] } 3, 9;
        $debug->with_caller($frames[0], sub { $debug->note_clear });             # everything
        $debug->with_caller($frames[1], sub { $debug->note_clear('posts') });    # one table

        my $users = $debug->last_clear('users');                                 # ['main', 'app.pl', 3, 'DBIx::QuickORM::clear_cache']
        my $posts = $debug->last_clear('posts');                                 # ['main', 'app.pl', 9, 'DBIx::QuickORM::clear_cache']

        is($users, ['main', 'app.pl', 3, 'DBIx::QuickORM::clear_cache'], "the clear of everything");
        is($posts, ['main', 'app.pl', 9, 'DBIx::QuickORM::clear_cache'], "the newer table record wins");
    }
};

done_testing;
