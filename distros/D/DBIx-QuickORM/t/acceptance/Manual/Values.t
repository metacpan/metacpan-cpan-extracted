# Test origin: AI
use Test2::Require::AuthorTesting;
# This test runs copies of the code examples in lib/DBIx/QuickORM/Manual/Values.pm. Whenever an
# example there changes, change its copy here to match: t/acceptance/Examples.t fails while any
# example has no copy in an example test.
use Test2::V0;

use lib 't/lib';

use DateTime;

use DBIx::QuickORM;
use DBIx::QuickORM::Test::Examples;

do_for_pg {
    my ($db) = @_;
    $db->connect->do($SCHEMA);
    my $orm = DBIx::QuickORM->new(connect => sub { $db->connect });

    # THE BUILT-IN TYPES
    {
        my $typed = $orm->insert(
            users => {
                name    => 'Typed',
                uuid    => '0190a6e8-1d2c-7c3b-9f00-123456789abc',
                prefs   => {theme => 'dark'},
                created => '2024-01-02 03:04:05',
            },
        );
        my $id = $typed->field('id');

        my $row = $orm->find(users => $id);

        my $uuid  = $row->field('uuid');                       # '0190a6e8-1d2c-7c3b-9f00-123456789abc'
        my $theme = $row->field('prefs')->{theme};             # 'dark'
        my $year  = $row->field('created')->datetime->year;    # 2024

        is($uuid,  '0190a6e8-1d2c-7c3b-9f00-123456789abc', "a UUID is the string of 36 characters");
        is($theme, 'dark',                                 "JSON is Perl data");
        is($year,  2024,                                   "datetime() has DateTime's methods");

        $row->field('prefs')->{theme} = 'light';
        is($row->field('prefs')->{theme}, 'dark', "a change to the returned data does not change the row");
        like(dies { $row->field('created')->year }, qr/Can't locate object method "year"/, "the lazy DateTime does not have them");
        ref_is($row->field('created')->datetime_ref, $row->field('created')->datetime_ref, "datetime_ref() returns the shared object");
        ref_is_not($row->field('created')->datetime, $row->field('created')->datetime, "and datetime() a copy");
        $row->delete;
    }

    # DEFLATION
    use DateTime;

    my $ann = $orm->insert(
        users => {
            name    => 'Ann',
            prefs   => {theme => 'dark'},                                    # deflated to JSON text
            created => DateTime->new(year => 2024, month => 1, day => 2),    # deflated to the database's text
        }
    );

    my $json = $ann->raw_field('prefs');      # JSON text, as the database holds it
    my $text = $ann->raw_field('created');    # '2024-01-02 00:00:00+00'

    my $bob = $orm->insert(users => {name => 'Bob', prefs => '{"theme":"light"}'});    # JSON text already: sent as given

    like($json, qr/^\{"theme":\s*"dark"\}$/, "a hashref on a JSON field is deflated to JSON text");
    is($text,                '2024-01-02 00:00:00+00', "a DateTime to the database's text");
    is($ann->field('prefs'), {theme => 'dark'},  "and inflates back");
    is($bob->field('prefs'), {theme => 'light'}, "a plain value went as given, and inflates");

    # INFLATION
    my $prefs = $ann->field('prefs');                                                  # {theme => 'dark'}
    my $day   = $ann->field('created')->datetime_ref->day;                             # 2

    is($prefs, {theme => 'dark'}, "field() inflates a JSON field");
    is($day,   2,                 "and a timestamp");

    # THE sql() MARKER
    use DBIx::QuickORM::Value qw/raw inflated binary sql/;

    my $cy   = $orm->insert(users => {name => 'Cy', created => sql('now() - ?::interval', '1 day')});
    my $when = $cy->field('created');                                                                   # what the database computed, read back by RETURNING

    $cy->update({name => sql('upper(name)')});

    my $post   = $orm->insert(posts => {user_id => $cy->field('id'), title => 'Hi'});
    my $bumped = $orm->handle('posts')->where({user_id => $cy->field('id')})->update({views => sql('views + 1')});    # 1

    my @recent = $orm->handle('users')->where({created => {'>=' => sql('now() - ?::interval', '1 hour')}})->all;

    isa_ok($when, ['DBIx::QuickORM::Type::DateTime::Lazy'], "the computed value comes back and inflates");
    ok($when < DateTime->now, "as the database computed it");
    is($cy->field('name'),                  'CY',    "sql() in an update");
    is($bumped,                             1,       "sql() in a bulk update changed the one post");
    is($post->refresh->field('views'),      1,       "which the database incremented");
    is([map { $_->field('name') } @recent], ['Bob'], "sql() in a where, with binds");                                 # Bob was inserted now, Ann in 2024, Cy a day ago

    # THE raw() MARKER AND THE raw OPTION
    my $eve = $orm->insert(
        users => {
            name    => 'Eve',
            prefs   => '{}',
            created => '2024-01-02 03:04:05',
        },
        raw => 1,    # every value is in database form
    );

    $eve->update({created => raw('2024-02-03 04:05:06')});    # one value

    is($eve->field('created')->datetime_ref->month, 2, "a row's update takes raw() per value");

    # THE inflated() MARKER
    my $fay = $orm->insert(
        users => {
            name    => 'Fay',
            created => '2024-01-02 03:04:05',
            prefs   => inflated({theme => 'dark'}),    # deflate this one anyway
        },
        raw => 1,
    );

    my $cutoff = DateTime->new(year => 2024, month => 6, day => 1);
    my @before = $orm->handle('users')->where({created => {'<' => inflated($cutoff)}})->order_by('id')->all;    # deflated, even if the type does not deflate query values

    is($fay->field('prefs'),                {theme => 'dark'},     "inflated() is deflated under raw => 1");
    is([map { $_->field('name') } @before], ['Ann', 'Eve', 'Fay'], "inflated() in a where is deflated through the field's type");

    # OBJECTS THAT DEFLATE THEMSELVES
    {

        package My::UserId;
        sub new          { my ($class, $id)     = @_; bless {id => $id}, $class }
        sub qorm_deflate { my ($self,  %params) = @_; $self->{id} }

        package main;

        my $id = My::UserId->new($ann->field('id'));

        my $post  = $orm->insert(posts => {user_id => $id, title => 'Mine'});
        my @mine  = $orm->handle('posts')->where({user_id => $id})->all;
        my $count = $orm->handle('posts')->where(sql('user_id = ?', $id))->count;

        is($post->field('user_id'),            $ann->field('id'), "the insert sent the object's id");
        is([map { $_->field('title') } @mine], ['Mine'],          "a where() value deflates it");
        is($count,                             1,                 "and so does an sql() bind");
    }
};

do_for_pg {
    my ($db) = @_;
    $db->connect->do($EXTENDED_SCHEMA);
    my $orm = DBIx::QuickORM->new(connect => sub { $db->connect });

    use DBIx::QuickORM::Value qw/binary/;

    # THE binary() MARKER
    my $bytes = pack('C*', 0, 255, 10, 13);
    my $file  = $orm->insert(files => {name => 'blob', data => $bytes});    # the ORM sends the value of a binary field as binary

    my $same = $orm->handle('files')->where({data => $bytes})->only;    # the same in where() on a table

    # a query over raw SQL has no fields, so mark the bytes
    my $found = $orm->handle(\'SELECT * FROM files')->where({data => binary($bytes)})->only;

    is($file->raw_field('data'), $bytes, "bytes to a binary column round-trip");
    is($same->field('name'),     'blob', "a where on the table binds them as binary");
    is($found->field('name'),    'blob', "binary() does the same in a query");
};

done_testing;
