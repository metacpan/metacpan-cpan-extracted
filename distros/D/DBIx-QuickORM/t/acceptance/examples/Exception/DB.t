# Test origin: AI
use Test2::Require::AuthorTesting;
# This test runs copies of the code examples in lib/DBIx/QuickORM/Exception/DB.pm. Whenever an example
# there changes, change its copy here to match: t/acceptance/Examples.t fails while any example has
# no copy in an example test.
use Test2::V0;

use lib 't/lib';

use DBIx::QuickORM;
use DBIx::QuickORM::Test::Examples;

# The SYNOPSIS's handler for an email already taken.
our @REGISTERED;
sub already_registered { push @REGISTERED => $_[0]; return 'taken' }

do_for_pg {
    my ($db) = @_;
    $db->connect->do($SCHEMA);
    my $orm = DBIx::QuickORM->new(connect => sub { $db->connect });

    $orm->insert(users => {name => 'Ann', email => 'ann@example.com'});

    # SYNOPSIS
    {
        my $register = sub {
            my ($name, $email) = @_;

            use Scalar::Util qw/blessed/;

            my $ok = eval { $orm->insert(users => {name => $name, email => $email}); 1 };
            unless ($ok) {
                my $err = $@;
                die $err unless blessed($err) && $err->isa('DBIx::QuickORM::Exception::DB');
                return already_registered($email) if ($err->kind // '') eq 'unique_violation';
                die $err;
            }

            return 'new';
        };

        is($register->('Bob', 'bob@example.com'), 'new',   "a new email is inserted");
        is($register->('Imp', 'ann@example.com'), 'taken', "a unique violation is classified");
        is(\@REGISTERED, ['ann@example.com'], "and handled");
    }

    # retriable
    {
        use Scalar::Util qw/blessed/;

        eval { $orm->insert(users => {email => 'nobody@example.com'}) };
        my $not_null = blessed($@) && $@->retriable;    # 0, because users.name is NOT NULL and the insert fails every time

        eval { $orm->handle(\'SELECT * FROM no_such_table')->all };
        my $missing = blessed($@) && $@->retriable;     # undef, because the dialect cannot classify it

        is($not_null, 0,     "a constraint violation is not retriable");
        is($missing,  undef, "an unclassified error: retriable is undef");
    }
};

done_testing;
