package DBIx::QuickORM::Manual::MoneyTypes;
use strict;
use warnings;

our $VERSION = '0.000042';

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

DBIx::QuickORM::Manual::MoneyTypes - Writing a money type of your own

=head1 DESCRIPTION

DBIx::QuickORM does not ship a money or currency type, and will not. Such a
type must decide how to round, how many digits to keep, and which currency an
amount is in. We do not want to make those decisions about your money.

This page shows how to write a type that never turns an amount into a floating
point number. B<It is not complete.> It says nothing about tax, exchange
rates, accounting rules, or the law where you work. If you store money in a
database, you need to know those things yourself, and you are responsible for
testing your type.

=head1 WHY NOT STORE MONEY AS A PERL NUMBER?

A Perl number with a fraction is a binary floating point number, which cannot
hold most decimal amounts exactly:

=for highlighter language=perl

    my $total = 0;
    $total += $_ for '0.10', '0.10', '0.10';
    my $same = $total == 0.30 ? 'equal' : 'not equal';    # 'not equal'

Keep amounts as strings, as objects such as L<Math::BigFloat>, or as a whole
number of the smallest unit, such as cents.

=head1 A MONEY TYPE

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
                sqlite => 'text',              # DECIMAL is floating point there
                duckdb => 'text',              # DBD::DuckDB reads DECIMAL as floating point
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

    1;

This example uses a table that is not in the documentation schemas:

=for highlighter language=sql

    CREATE TABLE invoices (
        id       integer          PRIMARY KEY,
        total    decimal(19,4)
    );

On SQLite and DuckDB, use the column type C<text> for C<total>. There,
C<My::Type::Money> croaks for a decimal column
(L</"AMOUNTS READ FROM THE DATABASE">).

=for highlighter language=perl

    my $orm = DBIx::QuickORM->new(
        credentials => {
            dsn  => $dsn,
            user => $user,
            pass => $pass,
        },
        types       => {invoices => {total => '+My::Type::Money'}},
    );

    my $invoice = $orm->insert(invoices => {id => 1, total => '19.99'});

    my $total  = $invoice->field('total');             # a Math::BigFloat
    my $triple = $total * 3;                           # exactly 59.97
    $invoice->update({total => $triple});

    my $count = $orm->handle('invoices')->where({total => '59.97'})->count;    # 1

    # Each of these croaks, and writes nothing: a floating point number, too many digits, a division not yet rounded
    my @errors;
    for my $amount (19.99, '0.00001', $total / 3) {
        push @errors => $@ unless eval { $orm->insert(invoices => {id => 2, total => $amount}); 1 };
    }

To store the result of a division, round it first, in the way that your
business requires:

    my $third = ($total / 3)->bfround(-4, 'even');    # 6.6633
    $orm->insert(invoices => {id => 2, total => $third});

    my $cents = ($total / 3)->bfround(-2, 'even');    # 6.66, stored as 6.6600
    $orm->insert(invoices => {id => 3, total => $cents});

=head1 AMOUNTS READ FROM THE DATABASE

The ORM never does arithmetic on values from the database, and never converts
them to numbers. It calls C<inflate()> with exactly what the driver returned.

Drivers return an exact decimal column as a string, with these exceptions:

=over 4

=item * SQLite stores a C<DECIMAL> or C<NUMERIC> value as floating point, unless it is a whole number of at most 18 digits. Use a C<TEXT> column.

=item * DBD::DuckDB reads C<DECIMAL> as floating point. Use a C<VARCHAR> column until the driver is fixed (L<https://github.com/giterlizzi/perl-DBD-DuckDB/issues/61>).

=back

C<check_column()> in the example croaks for both of these. It calls
C<type_facts()> on the dialect, which returns C<inexact> as true for a decimal
column type that may lose digits (L<DBIx::QuickORM::Dialect>). See
L<DBIx::QuickORM::Manual::Dialects/NUMBERS> for the other column types whose
values may lose digits.

=head1 PITFALLS

=over 4

=item 1.

Perl turns a string into a floating point number as soon as you do arithmetic on it. C<< $row->field('total') * 2 >> is safe only if the field's value is an object.

=item 2.

A literal such as C<19.99> in Perl code is already floating point. Write C<'19.99'>.

=item 3.

A JSON number becomes floating point in most languages. By default, C<TO_JSON()> on a type returns the raw value, which is a string here.

=item 4.

In a C<TEXT> column, the database compares and sorts amounts as text, so C<'9.0000'> sorts after C<'10.0000'>. C<SUM()> on a C<TEXT> column uses floating point on SQLite, and is an error on DuckDB and PostgreSQL. Add the amounts in Perl, or store a whole number of cents in a C<BIGINT> column.

=item 5.

C<SUM()> and C<AVG()> on a decimal column may return more digits than the column has. Give the result a type, or treat it as a string (L<DBIx::QuickORM::Manual::Aggregates>).

=item 6.

An amount means nothing without its currency. Store the currency in a column of its own, and never add amounts of different currencies. Not every currency has two digits after the point.

=item 7.

The C<MONEY> column type of PostgreSQL returns text in the format of the server's locale, such as C<$1,234.50>, which the type above refuses to read. SQL Server's C<MONEY> rounds the steps of a calculation to 4 digits. A decimal column has neither problem.

=item 8.

A database rounds an amount to the digits of its column without an error. C<1.2345> in a C<decimal(10,2)> column is stored as C<1.23>. Give the column as many digits as the type keeps.

=item 9.

C<< Math::BigFloat->precision() >> and C<< Math::BigFloat->accuracy() >> change every L<Math::BigFloat> in the process. If any module sets a precision or an accuracy, amounts are rounded when they are read and written.

=back

=head1 SEE ALSO

L<DBIx::QuickORM::Manual::Types> and L<DBIx::QuickORM::Role::Type> for writing
types. L<DBIx::QuickORM::Manual::Dialects/COLUMN TYPES> for how a column type
is chosen.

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
