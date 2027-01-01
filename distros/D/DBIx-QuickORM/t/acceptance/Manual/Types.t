# Test origin: AI
use Test2::Require::AuthorTesting;
# This test runs copies of the code examples in lib/DBIx/QuickORM/Manual/Types.pm. Whenever an
# example there changes, change its copy here to match: t/acceptance/Examples.t fails while any
# example has no copy in an example test.
use Test2::V0;

use lib 't/lib';

use DBIx::QuickORM;
use DBIx::QuickORM::Test::Examples;

do_for_pg {
    my ($db) = @_;
    $db->connect->do($EXTENDED_SCHEMA);
    my ($dsn, $user, $pass) = ($db->connect_string, $db->username, $db->password);

    # A SMALL TYPE
    {
        my %credentials = (dsn => $dsn, user => $user, pass => $pass);

        package My::Type::LowerCase;
        use Role::Tiny::With qw/with/;
        with 'DBIx::QuickORM::Role::Type';

        sub inflate { my ($class, $raw)   = @_; $raw }         # from the database
        sub deflate { my ($class, $value) = @_; lc $value }    # to the database

        sub is_inflated { 1 }    # call deflate() for plain strings too

        package main;

        my $orm = DBIx::QuickORM->new(
            credentials => \%credentials,
            types       => {users => {email => '+My::Type::LowerCase'}},
        );

        my $ann   = $orm->insert(users => {name => 'Ann', email => 'Ann@Example.com'});
        my $email = $ann->field('email');    # 'ann@example.com'

        is($email, 'ann@example.com', "the type stores text in lower case");
        $ann->delete;
    }

    # A VALUE OBJECT
    package My::Email;
    use Hash::Util qw/lock_hashref/;
    use overload '""' => sub { $_[0]->address }, fallback => 1;

    sub new {
        my ($class, $address) = @_;
        my ($user, $domain) = split /@/, lc $address;
        return lock_hashref(bless {user => $user, domain => $domain}, $class);
    }

    sub user    { $_[0]->{user} }
    sub domain  { $_[0]->{domain} }
    sub address { "$_[0]->{user}\@$_[0]->{domain}" }

    package My::Type::Email;
    use Role::Tiny::With qw/with/;
    with 'DBIx::QuickORM::Role::Type';

    # takes every text field named email
    sub db_type_map {
        return {
            db_types => ['text'],
            patterns => [qr/^email\z/],
        };
    }

    sub inflate { my ($class, $raw,   $field, $conn) = @_; My::Email->new($raw) }
    sub deflate { my ($class, $value, $field, $conn) = @_; ref($value) ? $value->address : lc $value }

    sub is_inflated { 1 }    # deflate plain addresses too, so they are stored in lower case

    sub inflated_is_immutable_for_cache { 1 }    # read-only: every read can share one object

    package main;

    my $orm = DBIx::QuickORM->new(
        credentials => {
            dsn  => $dsn,
            user => $user,
            pass => $pass,
        },
        append_autotype => ['+My::Type::Email'],
    );

    my $ann    = $orm->insert(users => {name => 'Ann', email => 'Ann@Example.com'});
    my $email  = $ann->field('email');                                                 # a My::Email
    my $domain = $email->domain;                                                       # 'example.com'
    my $stored = $ann->raw_field('email');                                             # 'ann@example.com'

    use DBIx::QuickORM::Value qw/inflated/;

    my $none  = $orm->handle('users')->where({email => 'Ann@Example.com'})->count;              # 0: sent as given, Email does not deflate query values
    my $found = $orm->handle('users')->where({email => inflated('Ann@Example.com')})->count;    # 1: deflated first

    for my $case (['varchar(20)', 'a@b.c', 'My::Email'], ['integer', 5, '']) {
        my ($db_type, $value, $class) = @$case;
        my $temp = $orm->temp_table(sub { $_[0]->add_column('id', {db_type => 'integer', primary_key => 1}); $_[0]->add_column('email', {db_type => $db_type}) });
        is(ref($temp->handle->insert({id => 1, email => $value})->field('email')), $class, "with db_types, the pattern takes a text column only: $db_type");
    }

    is($orm->db_map->field(users => 'email')->{orm_type}, 'My::Type::Email',            "a pattern takes the email column");
    is($orm->db_map->field(users => 'prefs')->{orm_type}, 'DBIx::QuickORM::Type::JSON', "append_autotype keeps the built-in types");
    isa_ok($email, ['My::Email'], "the field inflates to the object");
    ref_is($ann->field('email'), $email, "immutable for the cache: every read is the one object");
    is($domain, 'example.com',     "the object's method");
    is($stored, 'ann@example.com', "a plain address was deflated to lower case");
    is($none,   0,                 "a where value is sent as given");
    is($found,  1,                 "inflated() deflates it");
    like(dies { $email->{user} = 'x' }, qr/read-only|disallowed/, "the object is locked");

    # A MUTABLE VALUE
    package My::Type::Prefs;
    use JSON::PP ();
    use Role::Tiny::With qw/with/;
    with 'DBIx::QuickORM::Role::Type';

    sub db_type_map { return {claims => ['json', 'jsonb']} }    # takes every json and jsonb field

    sub inflate { my ($class, $raw,   $field, $conn) = @_; JSON::PP::decode_json($raw) }
    sub deflate { my ($class, $value, $field, $conn) = @_; ref($value) ? JSON::PP::encode_json($value) : $value }

    # flat values: a shallow copy is enough, and cheaper than the default deep copy
    sub clone_inflated { my ($class, $value) = @_; return {%$value} }

    package main;

    my $prefs_orm = DBIx::QuickORM->new(
        credentials => {
            dsn  => $dsn,
            user => $user,
            pass => $pass,
        },
        types => {users => {prefs => '+My::Type::Prefs'}},    # this one field
    );

    my $bob   = $prefs_orm->insert(users => {name => 'Bob', prefs => {theme => 'dark'}});
    my $prefs = $bob->field('prefs');                                                       # a copy
    $prefs->{theme} = 'light';                                                              # changes the copy only
    my $theme = $bob->field('prefs')->{theme};                                              # 'dark'
    $bob->update({prefs => $prefs});                                                        # write the change back

    is($prefs_orm->db_map->field(users => 'prefs')->{orm_type},                  'My::Type::Prefs',  "types gives the field its type");
    is(My::Type::Prefs->is_inflated('{}'),                                       undef,              "is_inflated is the role's undef");
    is(My::Type::Prefs->inflated_is_immutable_for_cache,                         0,                  "not immutable");
    is($theme,                                                                   'dark',             "the change to the copy left the row alone");
    is($bob->field('prefs'),                                                     {theme => 'light'}, "the update wrote it");
    is($prefs_orm->find(users => $bob->field('id'), cache => 0)->field('prefs'), {theme => 'light'}, "in the database too");

    # TYPES ON PRIMARY KEYS
    my $post_id = $orm->insert(posts => {user_id => $ann->field('id'), title => 'Tagged'})->field('id');

    package My::Type::Tag;
    use Role::Tiny::With qw/with/;
    with 'DBIx::QuickORM::Role::Type';

    sub db_type_map { return {patterns => [qr/^tag\z/]} }

    sub inflate             { my ($class, $raw,   $field, $conn) = @_; $raw }
    sub deflate             { my ($class, $value, $field, $conn) = @_; lc $value }
    sub canonical_key_value { my ($class, $value, $field, $conn) = @_; lc $value }

    sub is_inflated         { 1 }    # deflate every plain tag
    sub inflate_is_identity { 1 }    # a read returns the stored text, and inflate() is not called

    package main;

    my $tagged = DBIx::QuickORM->new(
        credentials => {
            dsn  => $dsn,
            user => $user,
            pass => $pass,
        },
        append_autotype => ['+My::Type::Tag'],
    );

    my $tag  = $tagged->insert(post_tags => {post_id => $post_id, tag => 'Perl'});    # stored as 'perl'
    my $held = $tagged->find(post_tags => {post_id => $post_id, tag => 'PERL'});      # the cached row, with no query
    my $same = $held->row_data == $tag->row_data;                                     # true: one key

    my $queries = 0;
    my $watch   = on_execute { $queries++ };
    $tagged->find(post_tags => {post_id => $post_id, tag => 'pErL'});
    undef $watch;

    is($tagged->db_map->field(post_tags => 'tag')->{orm_type}, 'My::Type::Tag', "a pattern takes the key field");
    is($tag->raw_field('tag'),                                 'perl',          "stored in lower case");
    is($queries,                                               0,               "find used the cached row");
    ok($same, "the same row data");

    my $ok = eval {
        DBIx::QuickORM->new(
            credentials => {
                dsn  => $dsn,
                user => $user,
                pass => $pass,
            },
            types => {post_tags => {tag => '+My::Type::Email'}},    # croaks: Email has no canonical_key_value()
        );
        1;
    };
    my $error = $@;

    ok(!$ok, "a type without canonical_key_value cannot sit on a primary key");
    like($error, qr/The primary key field 'tag' of the table 'post_tags' has the type 'My::Type::Email', which has no canonical_key_value\(\)\. Pass types => \{'post_tags' => \{'tag' => undef\}\} to key it by its plain value/, "the croak names the field and the way out");

    # REGISTERING TYPES
    my $shop = DBIx::QuickORM->new(
        credentials => {
            dsn  => $dsn,
            user => $user,
            pass => $pass,
        },
        append_autotype => ['+My::Type::Email', '+My::Type::Tag'],                            # tried after UUID, JSON, DateTime, and Boolean
        types           => {users              => {prefs  => '+My::Type::Prefs'}},            # this field, whatever claims it
        type_options    => {'+My::Type::Email' => {format => sub { $_[0] =~ s/\s+//gr }}},    # strips spaces from every Email field
    );

    my $only = DBIx::QuickORM->new(
        credentials => {
            dsn  => $dsn,
            user => $user,
            pass => $pass,
        },
        autotype => ['+My::Type::Prefs', 'UUID'],                                             # in place of the built-in list: DateTime fields are plain now
    );

    is($shop->db_map->field(users => 'prefs')->{orm_type}, 'My::Type::Prefs', "types wins over the JSON claim");
    is($shop->db_map->field(users => 'email')->{orm_type}, 'My::Type::Email', "the appended type claims");
    my $cy = $shop->insert(users => {name => 'Cy', email => 'Cy @Example.com'});
    is($cy->raw_field('email'), 'cy@example.com', "type_options' format ran on the deflated text");

    is($only->db_map->field(users => 'prefs')->{orm_type},   'My::Type::Prefs',            "a claim takes the jsonb column");
    is($only->db_map->field(users => 'uuid')->{orm_type},    'DBIx::QuickORM::Type::UUID', "a bare name is a built-in type");
    is($only->db_map->field(users => 'created')->{orm_type}, undef,                        "the types left out are not asked");
};

done_testing;
