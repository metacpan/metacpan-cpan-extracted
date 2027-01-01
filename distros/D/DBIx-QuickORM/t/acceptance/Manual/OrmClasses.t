# Test origin: AI
use Test2::Require::AuthorTesting;
# This test runs copies of the code examples in lib/DBIx/QuickORM/Manual/OrmClasses.pm. Whenever an
# example there changes, change its copy here to match: t/acceptance/Examples.t fails while any
# example has no copy in an example test.
use Test2::V0;

use lib 't/lib';

use File::Path qw/make_path/;
use File::Temp qw/tempdir/;

# The page's modules, written where Perl finds them, since an ORM class finds its table classes on disk.
my $LIB;

BEGIN {
    $LIB = tempdir(CLEANUP => 1);
    my %modules = (
        'My/App.pm' => <<'PERL',
package My::App;
use DBIx::QuickORM::DSL ':orm';

orm {
    row_class 'My::App::Row';    # the row class for every table that does not set a row class

    table posts => sub {
        default_fields qw/title status/;    # and the primary key
    };
};

1;
PERL
        'My/App/Row.pm' => <<'PERL',
package My::App::Row;
use DBIx::QuickORM::DSL ':row';

row {
    parent;    # DBIx::QuickORM::Row
};

sub label { my $self = shift; $self->table . ' #' . $self->field('id') }

1;
PERL
        'My/App/Users.pm' => <<'PERL',
package My::App::Users;
use DBIx::QuickORM::DSL qw/:table :row/;

table users => sub {
    omit 'prefs';             # selected only when read
    type created => undef;    # plain text, not a DateTime
};

row {
    parent 'My::App::Row';
};

no DBIx::QuickORM::DSL;    # removes the keywords, so methods may reuse their names

sub display_name {
    my $self = shift;
    return $self->field('name') . ' <' . $self->field('email') . '>';
}

1;
PERL
    );

    for my $file (sort keys %modules) {
        make_path("$LIB/" . ($file =~ s{/[^/]+$}{}r));
        open(my $fh, '>', "$LIB/$file") or die "Could not write $file: $!";
        print $fh $modules{$file};
        close($fh);
    }
}

use lib $LIB;

use DBIx::QuickORM::Test::Examples;

# NAMING THE TABLE CLASSES
{

    package My::Listed;
    use DBIx::QuickORM::DSL ':orm';

    orm {
        tables ['My::App::Users'];    # only these, and nothing under My::Listed:: is searched
    };

    1;
}

# A TABLE IN ITS OWN CLASS: the renamed keyword
{
    my $code = <<'    EOT';
    # frees 'type' for a method of that name
    use DBIx::QuickORM::DSL qw/:table :row/, type => {-as => 'col_type'};
    EOT
    eval "package My::Renamed; $code; table users => sub { col_type created => undef }; sub type { 'mine' } 1" or die $@;
    is(DBIx::QuickORM::DSL->table_spec('My::Renamed')->{types}, {created => undef}, "the renamed keyword works");
    is(My::Renamed->type,                                       'mine',             "and the name is free for a method");
}

do_for_pg {
    my ($db) = @_;
    my %credentials = (dsn => $db->connect_string, user => $db->username, pass => $db->password);
    $db->connect->do($SCHEMA);

    # AN ORM CLASS
    use My::App;

    my $orm = My::App->new(credentials => \%credentials);

    # A TABLE IN ITS OWN CLASS
    my $ann = $orm->insert(users => {name => 'Ann', email => 'ann@example.com'});
    my $who = $ann->display_name;                                                   # 'Ann <ann@example.com>', from My::App::Users

    my $post  = $orm->insert(posts => {user_id => $ann->field('id'), title => 'Hi'});
    my $label = $post->label;                                                           # 'posts #1', from My::App::Row

    is($who,   'Ann <ann@example.com>', "the table class is its table's row class");
    is($label, 'posts #1',              "other tables get the ORM's row class");
    isa_ok($ann,  ['My::App::Users', 'My::App::Row', 'DBIx::QuickORM::Row'], "users rows");
    isa_ok($post, ['My::App::Row'],                                          "posts rows");
    ok(!$post->isa('My::App::Users'), "posts rows are not users rows");
    is($orm->db_map->table_ref('posts')->{default_fields}, [qw/id status title/],            "the inline table's default_fields apply");
    is($orm->db_map->table_ref('users')->{default_fields}, [qw/created email id name uuid/], "the table class's omit applies");
    ok(!ref($ann->field('created')), "type undef leaves created untyped");

    # PRECEDENCE
    my $other = My::App->new(
        credentials => \%credentials,
        omit        => {users => ['prefs', 'email']},    # for this ORM only, in place of the omit in My::App::Users
    );

    is($other->db_map->table_ref('users')->{default_fields}, [qw/created id name uuid/], "new's omit replaces the table class's");
    is($other->db_map->table_ref('posts')->{default_fields}, [qw/id status title/],      "and other tables keep theirs");

    # NAMING THE TABLE CLASSES
    my $listed = My::Listed->new(credentials => \%credentials);
    is($listed->db_map->table_ref('users')->{default_fields}, [qw/created email id name uuid/], "the listed class applies");
    is($listed->db_map->table_ref('posts')->{default_fields}, undef,                            "nothing else does");
};

done_testing;
