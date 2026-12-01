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

            my $ok = eval {
                $orm->insert(
                    users => {
                        name  => $name,
                        email => $email,
                    },
                );
                1;
            };
            my $err = $@;
            unless ($ok) {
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

        sub worth_retrying {
            my ($err) = @_;
            return 0 unless blessed($err) && $err->isa('DBIx::QuickORM::Exception::DB');
            return $err->retriable;
        }

        eval { $orm->insert(users => {email => 'nobody@example.com'}) };
        my $not_null = worth_retrying($@);    # 0: users.name is NOT NULL, so it fails every time

        eval { $orm->handle(\'SELECT * FROM no_such_table')->all };
        my $missing = worth_retrying($@);     # undef: the dialect cannot classify it

        is($not_null, 0, "a constraint violation is not retriable");
        my $err = dies { $orm->insert(users => {email => 'nobody@example.com'}) };
        is($err->kind, 'not_null_violation', "the insert fails as a NOT NULL violation");

        is($missing, undef, "an unclassified error: retriable is undef");
        $err = dies { $orm->handle(\'SELECT * FROM no_such_table')->all };
        isa_ok($err, ['DBIx::QuickORM::Exception::DB'], "a missing table is a database error");
        is($err->kind, undef, "of unknown kind");
    }
};

done_testing;
