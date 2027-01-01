# Test origin: AI
use Test2::Require::AuthorTesting;
# This test runs copies of the code examples in lib/DBIx/QuickORM/Role/Type.pm. Whenever an example
# there changes, change its copy here to match: t/acceptance/Examples.t fails while any example has
# no copy in an example test.
use Test2::V0;

use lib 't/lib';

use DBIx::QuickORM;
use DBIx::QuickORM::Test::Examples;

do_for_pg {
    my ($db) = @_;
    $db->connect->do($SCHEMA);
    my %credentials = (dsn => $db->connect_string, user => $db->username, pass => $db->password);

    package My::Type::Email;
    use Role::Tiny::With qw/with/;
    with 'DBIx::QuickORM::Role::Type';

    # takes fields named email
    sub db_type_map { {patterns => [qr/^email\z/]} }

    sub inflate { my ($class, $raw,   $field, $conn) = @_; $raw }
    sub deflate { my ($class, $value, $field, $conn) = @_; lc $value }

    # needed on a primary key field
    sub canonical_key_value { my ($class, $value, $field, $conn) = @_; lc $value }

    sub is_inflated                     { 1 }    # deflate every plain value sent
    sub inflated_is_immutable_for_cache { 1 }    # plain strings: nothing to copy

    package main;

    my $orm = DBIx::QuickORM->new(
        credentials     => \%credentials,
        append_autotype => ['+My::Type::Email'],
    );

    my $ann = $orm->insert(
        users => {
            name  => 'Ann',
            email => 'Ann@Example.COM',
        },
    );

    my $email = $ann->field('email');    # ann@example.com

    is($email,                                            'ann@example.com', "the type deflates what is written");
    is($orm->db_map->field(users => 'email')->{orm_type}, 'My::Type::Email', "autotype chose it by name");

    # Generated key values
    {

        package My::Type::RequestId;    # 32 hex digits, stored in lower case
        use Role::Tiny::With qw/with/;
        with 'DBIx::QuickORM::Role::Type';

        sub inflate             { my ($class, $raw,   $field, $conn) = @_; $raw }
        sub deflate             { my ($class, $value, $field, $conn) = @_; lc $value }
        sub canonical_key_value { my ($class, $value, $field, $conn) = @_; lc $value }

        sub is_inflated { 1 }           # deflate every plain value sent, given or generated

        # an id, not a secret: rand is predictable
        sub generate_key_value {
            my ($class, $field, $conn) = @_;
            return join '' => map { sprintf('%02X', int rand 256) } 1 .. 16;
        }

        package main;

        my $requests = $orm->temp_table(sub {
            my $t = shift;
            $t->add_column(
                'id', {
                    db_type     => 'char(32)',
                    primary_key => 1,
                    type        => '+My::Type::RequestId',
                }
            );
            $t->add_column('note', {db_type => 'text'});
        });

        my $row = $requests->handle->insert({note => 'ci'});
        my $id  = $row->field('id');                           # 32 new hex digits, in lower case

        like($id, qr/^[0-9a-f]{32}\z/, "32 new hex digits, in lower case");
    }

    # clone_inflated
    {

        package My::Type::Tags;                                # 'a,b' text as ['a', 'b']
        use Carp qw/croak/;
        use Role::Tiny::With qw/with/;
        with 'DBIx::QuickORM::Role::Type';

        sub inflate { my ($class, $raw, $field, $conn) = @_; [split /,/ => $raw] }

        # a tag must be non-empty and hold no comma, or it would not read back
        sub deflate {
            my ($class, $value, $field, $conn) = @_;
            croak "A tag must be non-empty and hold no comma" if grep { !length || m/,/ } @$value;
            return join ',' => @$value;
        }

        # an array of plain strings: a shallow copy is enough, and faster than dclone
        sub clone_inflated { my ($class, $value) = @_; [@$value] }

        package main;

        my $temp = $orm->temp_table(sub {
            my $t = shift;
            $t->add_column(
                'id', {
                    db_type     => 'integer',
                    primary_key => 1,
                }
            );
            $t->add_column(
                'tags', {
                    db_type => 'text',
                    type    => '+My::Type::Tags',
                }
            );
        });

        my $row = $temp->handle->insert({
            id   => 1,
            tags => ['a', 'b'],
        });

        push @{$row->field('tags')} => 'c';    # changes a copy
        my $tags = $row->field('tags');        # still ['a', 'b']

        is($tags, ['a', 'b'], "a reader's change stays in its copy");
    }

    # TO_JSON
    {

        package My::Type::Cents;               # whole cents in the database, a Math::BigFloat in Perl
        use Math::BigFloat;
        use Role::Tiny::With qw/with/;
        with 'DBIx::QuickORM::Role::Type';

        sub inflate { my ($class, $raw,   $field, $conn) = @_; Math::BigFloat->new($raw) / 100 }
        sub deflate { my ($class, $value, $field, $conn) = @_; $value->copy->bmul(100)->bstr }

        sub clone_inflated { my ($class, $value) = @_; $value->copy }

        # JSON gets the dollars as a string, which keeps every digit
        sub TO_JSON { my $class = shift; $class->inflate($_[-1])->bstr }

        package main;

        my $temp = $orm->temp_table(sub {
            my $t = shift;
            $t->add_column('id',    {db_type => 'integer', primary_key => 1});
            $t->add_column('price', {db_type => 'bigint',  type        => '+My::Type::Cents'});
        });
        my $row = $temp->handle->insert({id => 1, price => Math::BigFloat->new('12.34')});
        is($row->raw_field('price'), 1234,    "Money is stored in cents");
        is($row->field('price'),     '12.34', "and inflated to dollars");
        is($row->TO_JSON->{price},   '12.34', "and TO_JSON() returns the dollars as a string");
    }

    # db_type_map
    {

        package My::Type::IP;

        sub db_type_map {
            return {
                common_names => ['ip_address'],
                dialects     => {postgresql => 'inet'},
                db_types     => ['varchar.45'],
                claims       => [{postgresql => 'inet'}],
                patterns     => [qr/_ip\z/],
            };
        }

        use Role::Tiny::With qw/with/;
        with 'DBIx::QuickORM::Role::Type';
        sub inflate { $_[1] }
        sub deflate { $_[1] }

        package main;

        require DBIx::QuickORM::Process::TypeMapper;
        my (%got, %takes);
        for my $name (qw/sqlite postgresql/) {
            my $dialect = DBIx::QuickORM::Dialect->for_name($name);
            my $mapper  = DBIx::QuickORM::Process::TypeMapper->new(dialect => $dialect, types => ['My::Type::IP']);
            $got{$name}   = $mapper->db_type_for({name => 'c', type => 'My::Type::IP'});
            $takes{$name} = [map { $mapper->orm_type_for(@$_[0], $dialect->field_facts($_->[1])) ? 1 : 0 } [addr => 'inet'], [src_ip => 'varchar(45)'], [src_ip => 'integer']];
        }
        is(\%got, {sqlite => 'varchar(45)', postgresql => 'inet'}, "PostgreSQL gets inet, SQLite a varchar");
        is(\%takes, {sqlite => [0, 1, 0], postgresql => [1, 1, 0]}, "fields taken by column type and by name");
    }

    # inflate and deflate
    {

        package My::Type::List;
        use Role::Tiny::With qw/with/;
        with 'DBIx::QuickORM::Role::Type';

        sub inflate { my ($class, $raw, $field, $conn) = @_; [split /,/ => $raw] }

        sub deflate { my ($class, $value, $field, $conn) = @_; join ',' => @$value }

        package main;

        is(My::Type::List->inflate('a,b'),      ['a', 'b'], "inflate");
        is(My::Type::List->deflate(['a', 'b']), 'a,b',      "deflate");
    }

    # inflate_on_each_read
    {

        package My::Type::Doc;
        use Role::Tiny::With qw/with/;
        with 'DBIx::QuickORM::Role::Type';
        sub inflate { $_[1] }
        sub deflate { $_[1] }

        # the JSON type returns 1, since decoding beats deep-copying the decoded data
        sub inflate_on_each_read { 1 }

        package main;

        is(My::Type::Doc->inflate_on_each_read, 1, "inflate_on_each_read");
    }

    # is_inflated
    {

        package My::Type::Compact;
        use Role::Tiny::With qw/with/;
        with 'DBIx::QuickORM::Role::Type';
        sub inflate { $_[1] }
        sub deflate { (my $v = $_[1]) =~ s/-//g; $v }

        # dates written 2024-02-03 are inflated, stored ones (20240203) are not
        sub is_inflated {
            my ($class, $value) = @_;
            return $value =~ m/^\d{4}-\d\d-\d\d\z/ ? 1 : 0;
        }

        package main;

        ok(My::Type::Compact->is_inflated('2024-02-03'), "a written date is inflated");
        ok(!My::Type::Compact->is_inflated('20240203'),  "a stored one is not");
    }

    # validate_raw
    {

        package My::Type::Hex32;
        use Role::Tiny::With qw/with/;
        with 'DBIx::QuickORM::Role::Type';
        sub inflate { $_[1] }
        sub deflate { lc $_[1] }

        # 32 hex digits in lower case
        sub validate_raw {
            my ($class, $raw, %params) = @_;
            return $raw =~ m/^[0-9a-f]{32}\z/ ? 1 : 0;
        }

        package main;

        ok(My::Type::Hex32->validate_raw('0' x 32),  "32 hex digits fit");
        ok(!My::Type::Hex32->validate_raw('A' x 32), "upper case does not");
    }

    # deflate_in_queries
    {

        package My::Type::Queried;
        use Role::Tiny::With qw/with/;
        with 'DBIx::QuickORM::Role::Type';
        sub inflate { $_[1] }
        sub deflate { $_[1] }

        # the UUID type returns 1, so a UUID string in a where() matches a binary(16) column too
        sub deflate_in_queries { 1 }

        package main;

        is(My::Type::Queried->deflate_in_queries, 1, "deflate_in_queries");

        require DateTime;
        $orm->insert(
            users => {
                name    => 'Uma',
                uuid    => '0190a6e8-1d2c-7c3b-9f00-123456789abc',
                created => DateTime->new(year => 2024, month => 1, day => 2),
            },
        );

        use DateTime;

        my $uuid   = '0190a6e8-1d2c-7c3b-9f00-123456789abc';
        my $cutoff = DateTime->new(year => 2024, month => 6, day => 1);

        my $ann    = $orm->handle('users')->where({uuid    => $uuid})->first;
        my @before = $orm->handle('users')->where({created => {'<' => $cutoff}})->all;

        is($ann->field('name'),                 'Uma',   "a UUID string finds the row");
        is([map { $_->field('name') } @before], ['Uma'], "a DateTime is deflated in the where");
    }

    # inflate_is_identity
    {

        package My::Type::Hex;
        use Role::Tiny::With qw/with/;
        with 'DBIx::QuickORM::Role::Type';
        sub inflate { my ($class, $raw,   $field) = @_; ($field->{affinity} // '') eq 'binary' ? unpack('H*', $raw) : $raw }
        sub deflate { my ($class, $value, $field) = @_; ($field->{affinity} // '') eq 'binary' ? pack('H*', $value) : $value }

        # the UUID type's rule: inflate changes binary values only
        sub inflate_is_identity {
            my ($class, $field) = @_;
            return ($field->{affinity} // '') ne 'binary';
        }

        package main;

        ok(My::Type::Hex->inflate_is_identity({affinity  => 'string'}), "text passes through");
        ok(!My::Type::Hex->inflate_is_identity({affinity => 'binary'}), "binary does not");
    }
};

done_testing;
