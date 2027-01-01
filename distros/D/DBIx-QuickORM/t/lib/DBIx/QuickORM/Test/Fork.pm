package DBIx::QuickORM::Test::Fork;
use strict;
use warnings;

use Test2::V0;

use POSIX ();

use DBIx::QuickORM;

use Exporter qw/import/;
our @EXPORT = qw/fork_checks/;

=pod

=encoding UTF-8

=head1 NAME

DBIx::QuickORM::Test::Fork - Check that a forked child leaves its parent's connection alone.

=head1 DESCRIPTION

C<fork_checks($db)> creates its own table. It forks after different calls of the
ORM, lets the child free the ORM, and checks that the parent can still use its
connection. The Oracle, SQL Server, Firebird, and Exasol docker tests run it.

=head1 SYNOPSIS

    use DBIx::QuickORM::Test::Fork;

    fork_checks($db);

=head1 EXPORTS

=over 4

=item fork_checks($db)

C<$db> is any object with a C<connect()> method that returns a new database
handle, such as a L<DBIx::QuickDB> driver or the object from C<docker_db()>.

=back

=head1 NOTES

=over 4

=item 1.

The child ends with C<POSIX::_exit()>. With C<exit()>, Perl would also free the
handles that the test holds itself.

=back

=cut

sub fork_checks {
    my ($db) = @_;

    my $dbh = $db->connect;
    my $q   = sub { $dbh->quote_identifier($_[0]) };
    $dbh->do('CREATE TABLE ' . $q->('forks') . ' (' . $q->('id') . ' INTEGER NOT NULL PRIMARY KEY, ' . $q->('name') . ' VARCHAR(20))');

    my $id  = 0;
    my $row = sub { +{id => ++$id, name => 'ann'} };
    DBIx::QuickORM->new(connect => sub { $db->connect }, rescan => 1)->insert(forks => $row->());

    my %calls = (
        'insert_many()' => sub { $_[0]->insert_many(forks => [$row->(), $row->()], count => 1) },
        'insert()'      => sub { $_[0]->insert(forks => $row->()) },
        'a read'        => sub { $_[0]->handle('forks')->where({name => 'ann'})->count },
    );
    for my $call (sort keys %calls) {
        for my $uses (0, 1) {
            my $orm = DBIx::QuickORM->new(connect => sub { $db->connect }, rescan => 1);
            $calls{$call}->($orm);

            my $pid = fork // die "Could not fork: $!";
            unless ($pid) {
                eval { $orm->handle('forks')->count } if $uses;
                undef $orm;
                POSIX::_exit(0);
            }
            waitpid($pid, 0);

            my $child = 'a child that ' . ($uses ? 'uses and ' : '') . 'frees the ORM';
            my $count = eval { $orm->handle('forks')->where({id => 1})->count } // $@;
            is($count, 1, "After $call, the connection survives $child");
            ok(lives { $calls{$call}->($orm) }, "and so does the kept statement of $call") or diag($@);
        }
    }
    return;
}

1;
