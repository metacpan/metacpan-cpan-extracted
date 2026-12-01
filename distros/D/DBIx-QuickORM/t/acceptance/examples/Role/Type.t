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
    $db->connect->do("CREATE TABLE tokens (token CHAR(36) PRIMARY KEY, note TEXT)");    # for the field hints example, before the first scan
    $db->connect->do("CREATE TABLE requests (id CHAR(32) PRIMARY KEY, note TEXT)");       # for the generated key values example
    $db->connect->do("CREATE TABLE hosts (id SERIAL PRIMARY KEY, addr INET)");               # for the base_types example
    my %credentials = (dsn => $db->connect_string, user => $db->username, pass => $db->password);

    package My::Type::Email;
    use Role::Tiny::With qw/with/;
    with 'DBIx::QuickORM::Role::Type';

    # claims fields named email
    sub matches { my ($class, $name, $field, $dialect) = @_; $name eq 'email' }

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

    # Field hints
    {
        # CREATE TABLE tokens (token CHAR(36) PRIMARY KEY, note TEXT)
        # -- a legacy table: UUIDs in upper case
        my $orm = DBIx::QuickORM->new(
            credentials => \%credentials,
            types       => {
                tokens => {
                    token => {
                        class  => 'UUID',
                        format => sub { uc $_[0] },
                    },
                },
            },
        );

        my $id = '0190a6e8-1d2c-7c3b-9f00-123456789abc';

        # stores 0190A6E8-...
        my $token = $orm->insert(
            tokens => {
                token => $id,
                note  => 'legacy',
            },
        );

        # looks up 0190A6E8-...
        my $same = $orm->find(
            tokens => $id,
            cache  => 0,
        );

        is($token->field('token'), uc($id),  "the upper case form is stored");
        is($same->field('note'),   'legacy', "and a lower case key finds it");

        my %args = (
            type_options => {UUID => {format => sub { uc $_[0] }}},
        );
        my $all = DBIx::QuickORM->new(credentials => \%credentials, %args, types => {tokens => {token => 'UUID'}});
        is($all->find(tokens => $id)->field('note'), 'legacy', "type_options formats every field of the type");
    }

    # Generated key values
    {
        package My::Type::RequestId;    # 32 hex digits, stored in lower case
        use Role::Tiny::With qw/with/;
        with 'DBIx::QuickORM::Role::Type';

        sub inflate             { my ($class, $raw,   $field, $conn) = @_; $raw }
        sub deflate             { my ($class, $value, $field, $conn) = @_; lc $value }
        sub canonical_key_value { my ($class, $value, $field, $conn) = @_; lc $value }

        sub is_inflated { 1 }    # deflate every plain value sent, given or generated

        # an id, not a secret: rand is predictable
        sub generate_key_value {
            my ($class, $field, $conn) = @_;
            return join '' => map { sprintf('%02X', int rand 256) } 1 .. 16;
        }

        package main;

        # CREATE TABLE requests (id CHAR(32) PRIMARY KEY, note TEXT)
        my $orm = DBIx::QuickORM->new(
            credentials => \%credentials,
            types       => {requests => {id => '+My::Type::RequestId'}},
        );

        my $row = $orm->insert(requests => {note => 'ci'});
        my $id  = $row->field('id');    # 32 new hex digits, in lower case

        my $given = $orm->insert(
            requests => {
                id   => 'ABCDEF0123456789ABCDEF0123456789',
                note => 'given',
            },
        );    # stored in lower case

        is($given->field('id'), 'abcdef0123456789abcdef0123456789', "a given key is deflated");
        is(scalar($db->connect->selectrow_array("SELECT id FROM requests WHERE note = 'given'")), 'abcdef0123456789abcdef0123456789', "and stored in lower case");

        my ($stored) = $db->connect->selectrow_array("SELECT id FROM requests WHERE note = 'ci'");
        like($stored, qr/^[0-9a-f]{32}\z/, "a left-out key gets a generated value, deflated to lower case");
        is($id, $stored, "the row holds the stored key");
    }

    # clone_inflated
    {
        package My::Type::Tags;    # 'a,b' text as ['a', 'b']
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
            $t->add_column('id', {
                db_type     => 'integer',
                primary_key => 1,
            });
            $t->add_column('tags', {
                db_type => 'text',
                type    => '+My::Type::Tags',
            });
        });

        my $row = $temp->handle->insert({
            id   => 1,
            tags => ['a', 'b'],
        });

        push @{$row->field('tags')} => 'c';    # changes a copy
        my $tags = $row->field('tags');        # still ['a', 'b']

        is($tags,                   ['a', 'b'], "a reader's change stays in its copy");
        is($row->raw_field('tags'), 'a,b',      "the field is stored deflated");
    }

    # db_type_for
    {
        package My::Type::Short;
        use Role::Tiny::With qw/with/;
        with 'DBIx::QuickORM::Role::Type';
        sub inflate { $_[1] }
        sub deflate { $_[1] }

        # text, but a column MySQL and MariaDB can index whole
        sub db_type_for {
            my ($class, $dialect) = @_;
            return $dialect->name =~ m/^(?:MySQL|MariaDB)\z/ ? 'varchar(255)' : 'text';
        }

        package main;

        require DBIx::QuickORM::Dialect;
        is(My::Type::Short->db_type_for(DBIx::QuickORM::Dialect->for_name('mariadb')),    'varchar(255)', "MariaDB gets a varchar");
        is(My::Type::Short->db_type_for(DBIx::QuickORM::Dialect->for_name('postgresql')), 'text',         "PostgreSQL gets text");
    }

    # base_types
    {
        package My::Type::Inet;
        use Role::Tiny::With qw/with/;
        with 'DBIx::QuickORM::Role::Type';
        sub inflate { $_[1] }
        sub deflate { $_[1] }

        # claims every inet column
        sub base_types { 'inet' }

        package main;

        my $orm = DBIx::QuickORM->new(credentials => \%credentials, append_autotype => ['+My::Type::Inet']);
        is($orm->db_map->field(hosts => 'addr')->{orm_type}, 'My::Type::Inet', "autotype gives the inet column the type");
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

    # inflate_is_identity
    {
        package My::Type::Hex;
        use Role::Tiny::With qw/with/;
        with 'DBIx::QuickORM::Role::Type';
        sub inflate { my ($class, $raw, $field) = @_; ($field->{affinity} // '') eq 'binary' ? unpack('H*', $raw) : $raw }
        sub deflate { my ($class, $value, $field) = @_; ($field->{affinity} // '') eq 'binary' ? pack('H*', $value) : $value }

        # as UUID does: inflate changes binary values only
        sub inflate_is_identity {
            my ($class, $field) = @_;
            return ($field->{affinity} // '') ne 'binary';
        }

        package main;

        ok(My::Type::Hex->inflate_is_identity({affinity => 'string'}),  "text passes through");
        ok(!My::Type::Hex->inflate_is_identity({affinity => 'binary'}), "binary does not");
    }
};

done_testing;
