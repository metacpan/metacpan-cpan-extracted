package DBIx::QuickORM::Test::Numbers;
use strict;
use warnings;

use Test2::V0;

use B();
use DBIx::QuickORM;
use DBIx::QuickORM::Process::TypeMapper;

use Exporter qw/import/;
our @EXPORT = qw/number_checks money_checks/;

=pod

=encoding UTF-8

=head1 NAME

DBIx::QuickORM::Test::Numbers - Check that numbers with a fraction are read as the driver returned them.

=head1 DESCRIPTION

C<number_checks($db)> reads decimal and floating point columns through the ORM
and through the driver, and compares the two. C<money_checks($db)> runs the
money type of L<DBIx::QuickORM::Manual::MoneyTypes>. The acceptance tests run
both on every database set, and the docker tests run them too.

=head1 EXPORTS

=over 4

=item number_checks($db)

=item money_checks($db)

C<$db> is any object with a C<connect()> method that returns a new database
handle.

=back

=cut

sub _kind {
    my $flags = B::svref_2object(\$_[0])->FLAGS;
    return $flags & B::SVf_POK ? 'string' : $flags & B::SVf_NOK ? 'float' : 'integer';
}

sub _create {
    my ($db, $table, @columns) = @_;
    my $dbh = $db->connect;
    my $q   = sub { DBIx::QuickORM::Dialect->quote_identifier($_[0]) };
    $q = sub { "`$_[0]`" }
        if $dbh->{Driver}->{Name} =~ m/^(?:mysql|MariaDB)\z/;
    my @sql;
    while (my ($name, $type) = splice @columns, 0, 2) { push @sql => $q->($name) . " $type" }
    $dbh->do('CREATE TABLE ' . $q->($table) . ' (' . $q->('id') . ' integer NOT NULL, ' . join(', ' => @sql) . ', PRIMARY KEY (' . $q->('id') . '))');
    return ($dbh, $q);
}

sub number_checks {
    my ($db)    = @_;
    my $dialect = DBIx::QuickORM->new(connect => sub { $db->connect })->connection->dialect;
    my $name    = $dialect->name;

    # Before version 12, PostgreSQL sends 15 digits of a double unless told otherwise (Manual::Dialects).
    my $connect = sub {
        my $dbh = $db->connect;
        $dbh->do('SET extra_float_digits = 3') if $name eq 'PostgreSQL';
        return $dbh;
    };
    my %double = (Oracle => 'binary_double', SQLServer => 'float');
    my ($dbh, $q) = _create($db, 'nm_read', d => 'decimal(30,6)', f => $double{$name} // 'double precision');

    my @decimals = ('12345678901234567.01',  '-0.000001',            '0.1', '99999999999999999999.999999');
    my @doubles  = ('3.0000000000000004e-1', '3.333333333333333e-1', '1.5', '-1.7976931348623157e100');

    # The same doubles as bytes. Before 5.30, perl may be off by one bit when it turns such text into a number.
    my @exact = map { unpack 'd>', pack 'H*', $_ } qw/3fd3333333333334 3fd5555555555555 3ff8000000000000 d4c0701bd527b497/;
    for my $id (0 .. $#decimals) {
        my $double = $name eq 'Oracle' ? "to_binary_double('$doubles[$id]')" : $doubles[$id];
        $dbh->do('INSERT INTO ' . $q->('nm_read') . " VALUES ($id, $decimals[$id], $double)");
    }

    $dbh = $connect->();
    my $orm = DBIx::QuickORM->new(connect => $connect, rescan => 1);
    for my $id (0 .. $#decimals) {
        my ($d, $f) = $dbh->selectrow_array('SELECT ' . $q->('d') . ', ' . $q->('f') . ' FROM ' . $q->('nm_read') . ' WHERE ' . $q->('id') . " = $id");
        my $row = $orm->find(nm_read => $id);
        my @got = map { $row->field($_) } qw/d f/;
        is([map { _kind($_) } @got], [map { _kind($_) } $d, $f], "$name: the ORM leaves the driver's strings and numbers as they are ($decimals[$id])");
        ok($got[0] eq $d && pack('d', $got[1]) eq pack('d', $f), "and their values");

        # The losses on DuckDB, SQLite and Exasol are documented in Manual::Dialects. The DuckDB check fails once DBD::DuckDB is fixed, and then the
        # 'inexact' fact, the notes in Manual::Dialects and Manual::MoneyTypes, and this exception must go.
        if ($dialect->type_facts('decimal')->{inexact}) {
            ok(_plain($got[0]) ne $decimals[$id], "$name: the decimal's digits are lost before the ORM gets it") if $id == 0;
        }
        else {
            is(_kind($got[0]),  'string',       "$name returns a decimal as a string");
            is(_plain($got[0]), $decimals[$id], "with every digit");
        }
        my $exact = pack('d', $got[1]) eq pack('d', $exact[$id]);

        # DBD::MariaDB and DBD::mysql use perl's own conversion, which may be off by one bit before 5.30 (Manual::Dialects).
        $exact ||= abs($got[1] / $exact[$id] - 1) < 1e-15 if $] < 5.030 && $dbh->{Driver}->{Name} =~ m/^(?:mysql|MariaDB)\z/;
        if    ($name ne 'Exasol') { ok($exact,  "$name returns a double exactly") }
        elsif ($id == 1)          { ok(!$exact, "Exasol's ODBC driver returns a double with fewer digits") }
    }

    # Text that looks like a number stays as it is
    my @text = ('02134', '1.50', '1e5', '12345678901234567890123');
    undef $_ for $orm, $dbh;    # DuckDB cannot have a file open twice in one process
    _create($db, 'nm_text', v => 'varchar(30)');
    $orm = DBIx::QuickORM->new(connect => $connect, rescan => 1);
    $orm->insert_many(nm_text => [map { {id => $_, v => $text[$_]} } 0 .. 2]);
    $orm->insert(nm_text => {id => 3, v => $text[3]});
    my $sth = $orm->connection->dbh->prepare('SELECT ' . $q->('v') . ' FROM ' . $q->('nm_text') . ' ORDER BY ' . $q->('id'));
    $sth->execute;
    is([map { $_->[0] } @{$sth->fetchall_arrayref}],     \@text, "$name stores text that looks like a number as it is");
    is($orm->handle('nm_text')->where({v => $_})->count, 1,      "and finds '$_'") for @text;
    $orm->find(nm_text => 0)->update({v => '007'});
    is($orm->handle('nm_text')->where({v => '007'})->count, 1, "and updates it");
    return if $name eq 'SQLite';    # its DECIMAL is floating point

    # Numbers are stored with every digit, and compare as numbers
    my $bigint = $name =~ m/^(?:Oracle|Exasol)\z/ ? 'decimal(19)' : 'bigint';
    undef $_ for $orm, $sth;
    _create($db, 'nm_write', n => $bigint, d => 'decimal(30,10)');
    $orm = DBIx::QuickORM->new(connect => $connect, rescan => 1);
    my @rows = (['9007199254740993', '12345678901234567.0123456789'], ['2', '123456789.123'], ['-9223372036854775807', '1.23']);
    $orm->insert_many(nm_write => [map { {id => $_, n => $rows[$_][0], d => $rows[$_][1]} } 0, 1]);
    $orm->insert(nm_write => {id => 2, n => $rows[2][0], d => $rows[2][1]});
    my $as_text = $name eq 'Oracle' ? sub { "to_char($_[0])" } : sub { "CAST($_[0] AS " . ($dialect->name =~ m/^(?:MySQL|MariaDB)\z/ ? 'char' : 'varchar') . "(60))" };
    my $stored  = $orm->connection->dbh->selectall_arrayref('SELECT ' . $as_text->($q->('n')) . ', ' . $as_text->($q->('d')) . ' FROM ' . $q->('nm_write') . ' ORDER BY ' . $q->('id'));
    is([map { [$_->[0], _plain($_->[1])] } @$stored], \@rows, "$name stores every digit of a number");

    my $count = sub { $orm->handle('nm_write')->where({@_})->count };
    is($count->(n => '9007199254740993'), 1, "$name finds a large integer");
    is($count->(n => '9007199254740992'), 0, "and not the one next to it");
    is($count->(d => $rows[0][1]),        1, "and a long decimal");
    return if $name =~ m/^(?:PostgreSQL|SQLServer|Firebird)\z/;    # they refuse a fraction here, or round it
    is($count->(n => {'<' => '2.4', '>' => 0}), 1, "$name compares an integer with a fraction");
}

# The same amount in one form: Oracle writes .1 for 0.1, and most databases add zeros at the end.
sub _plain {
    my ($n) = @_;
    $n =~ s/^(-?)\./${1}0./;
    $n =~ s/0+\z// if $n =~ m/\./;
    $n =~ s/\.\z//;
    return $n;
}

{
    # The type from Manual::MoneyTypes, as it is there.
    package My::Type::Money;
    use Carp qw/croak/;
    use B();
    use Math::BigFloat;
    use Role::Tiny::With qw/with/;
    with 'DBIx::QuickORM::Role::Type';

    # Up to 15 digits before the point, and 4 after it
    sub db_type_map {
        return {
            common_names => ['money_amount'],
            dialects     => {
                sqlite => 'text',            # DECIMAL is floating point there
                duckdb => 'text',            # DBD::DuckDB reads DECIMAL as floating point
                any    => 'decimal(19,4)',
            },
        };
    }

    sub inflate {
        my ($class, $raw, $field, $conn) = @_;
        $class->check_column($field, $conn);
        my $amount = Math::BigFloat->new("$raw");
        croak "'$raw' is not an amount" if $amount->is_nan;
        return $amount;
    }

    sub deflate {
        my ($class, $value, $field, $conn) = @_;
        $class->check_column($field, $conn);

        croak "Give an amount as a string or a Math::BigFloat, not as a floating point number" if is_float($value);
        my $amount = Math::BigFloat->new("$value");

        # Refuse an amount that would be rounded, so that the caller decides how to round
        my $fixed = $amount->copy->bfround(-4);
        croak "'$value' is not an amount with up to 15 digits before the point and 4 after it"
            if $amount->is_nan || $amount->is_inf || $fixed->bcmp($amount) || $fixed->copy->babs->bcmp('1e15') >= 0;
        return $fixed->bstr;    # always 4 digits, so that equal amounts are equal text
    }

    # Check plain strings too, and values given to where(). A value may be deflated twice, which gives the same text.
    sub is_inflated        { 1 }
    sub deflate_in_queries { 1 }

    sub clone_inflated { my ($class, $value) = @_; $value->copy }

    # Refuse a column that is not known to hold decimals or text exactly
    sub check_column {
        my ($class, $field, $conn) = @_;
        my $type  = $field->{type} // return;
        my $facts = $conn->dialect->type_facts($type);
        croak "The column type '$type' may not hold an exact amount, so do not store money in it"
            unless $facts && !$facts->{inexact} && $facts->{category} =~ m/^(?:decimal|string)\z/;
    }

    # True for a number that Perl holds as floating point, such as 19.99 or 3.0
    sub is_float {
        my ($value) = @_;
        return 0 if ref $value;
        my $flags = B::svref_2object(\$value)->FLAGS;
        return $flags & B::SVf_NOK && !($flags & B::SVf_POK) ? 1 : 0;
    }
}

sub money_checks {
    my ($db)    = @_;
    my $dialect = DBIx::QuickORM->new(connect => sub { $db->connect })->connection->dialect;
    my $name    = $dialect->name;
    my $type    = DBIx::QuickORM::Process::TypeMapper->new(dialect => $dialect)->db_type_for({name => 'total', type => 'My::Type::Money'});
    my ($dbh, $q) = _create($db, 'invoices', total => $type, price => 'decimal(19,4)', rate => $name eq 'Oracle' ? 'binary_double' : $name eq 'SQLServer' ? 'float' : 'double precision');

    my %args    = (connect => sub { $db->connect }, rescan => 1, types => {invoices => {map { $_ => '+My::Type::Money' } qw/total price rate/}});
    my $orm     = DBIx::QuickORM->new(%args);
    my $invoice = $orm->insert(invoices => {id => 1, total => '19.99'});
    my $total   = $invoice->field('total');
    isa_ok($total, ['Math::BigFloat'], "$name: an amount");
    my $triple = $total * 3;
    is("$triple", '59.97', "Arithmetic on it is exact");
    $invoice->update({total => $triple});
    is($orm->handle('invoices')->where({total => '59.97'})->count, 1, "$name finds the row by its amount");

    my $large = '-123456789012345.6789';
    $orm->insert(invoices => {id => 3, total => $large});
    my $read = DBIx::QuickORM->new(%args)->find(invoices => 3)->field('total');
    is($read->bstr, $large, "$name: a new ORM reads every digit of a large amount");

    like(dies { $orm->insert(invoices => {id => 2, total => 19.99}) }, qr/^Give an amount as a string or a Math::BigFloat/, "A Perl floating point number croaks");
    like(dies { $orm->insert(invoices => {id => 2, total => $_}) }, qr/is not an amount with up to 15 digits/, "'$_' croaks") for '0.00001', '1000000000000000', 'abc', $total / 3;
    my $third = ($total / 3)->bfround(-4, 'even');
    is("$third", '6.6633', "A division is rounded first");
    ok(lives { $orm->insert(invoices => {id => 2, total => $third}) }, "and then stored") or diag $@;
    $orm->insert(invoices => {id => 5, total => ($total / 3)->bfround(-2, 'even')});
    is($orm->handle('invoices')->where({total => '6.66'})->count, 1, "$name finds an amount that was rounded to cents");

    like(dies { $orm->insert(invoices => {id => 4, total => '1', rate => '1'}) }, qr/may not hold an exact amount/, "A floating point column croaks");
    if ($dialect->type_facts('decimal')->{inexact}) {
        like(dies { $orm->insert(invoices => {id => 4, total => '1', price => '1'}) }, qr/^The column type 'decimal' may not hold an exact amount/, "$name: so does DECIMAL");
    }
    else {
        ok(lives { $orm->insert(invoices => {id => 4, total => '1', price => '1.5'}) }, "$name: DECIMAL is exact") or diag $@;
    }
    is($orm->handle('invoices')->count, $dialect->type_facts('decimal')->{inexact} ? 4 : 5, "The refused inserts wrote nothing");
}

1;

__END__

=head1 SOURCE

The source code repository for DBIx-QuickORM can be found at
L<https://github.com/exodist/DBIx-QuickORM>.

=head1 MAINTAINERS

=over 4

=item Chad Granum E<lt>exodist7@gmail.comE<gt>

=back

=head1 AUTHORS

=over 4

=item Chad Granum E<lt>exodist7@gmail.comE<gt>

=back

=head1 COPYRIGHT

Copyright Chad Granum E<lt>exodist7@gmail.comE<gt>.

This program is free software; you can redistribute it and/or
modify it under the same terms as Perl itself.

See L<https://dev.perl.org/licenses/>

=cut
