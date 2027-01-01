# Test origin: AI
use Test2::Require::AuthorTesting;
# This test runs copies of the code examples in lib/DBIx/QuickORM/Manual/MoneyTypes.pm. Whenever an example there
# changes, change its copy here to match: t/acceptance/Examples.t fails while any example has no copy in an example
# test. t/acceptance/Numbers.t runs the same type on every database.
use Test2::V0;

use lib 't/lib';

use DBIx::QuickORM;
use DBIx::QuickORM::Test::Examples;

{
    my $total = 0;
    $total += $_ for '0.10', '0.10', '0.10';
    my $same = $total == 0.30 ? 'equal' : 'not equal';    # 'not equal'
    is($same, 'not equal', "Adding amounts as numbers is not exact");
}

{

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

    1;

}

do_for_pg {
    my ($db) = @_;
    $db->connect->do(<<~'    SQL');
    CREATE TABLE invoices (
        id       integer          PRIMARY KEY,
        total    decimal(19,4)
    );
    SQL
    my ($dsn, $user, $pass) = ($db->connect_string, $db->username, $db->password);

    {
        my $orm = DBIx::QuickORM->new(
            credentials => {
                dsn  => $dsn,
                user => $user,
                pass => $pass,
            },
            types => {invoices => {total => '+My::Type::Money'}},
        );

        my $invoice = $orm->insert(invoices => {id => 1, total => '19.99'});

        my $total  = $invoice->field('total');    # a Math::BigFloat
        my $triple = $total * 3;                  # exactly 59.97
        $invoice->update({total => $triple});

        my $count = $orm->handle('invoices')->where({total => '59.97'})->count;    # 1

        # Each of these croaks, and writes nothing: a floating point number, too many digits, a division not yet rounded
        my @errors;
        for my $amount (19.99, '0.00001', $total / 3) {
            push @errors => $@ unless eval { $orm->insert(invoices => {id => 2, total => $amount}); 1 };
        }

        is([$triple->bstr, $count],         ['59.97', 1],                                                            "An exact amount, found again");
        is(\@errors,                        [match(qr/not as a floating point/), (match(qr/is not an amount/)) x 2], "All three croak");
        is($orm->handle('invoices')->count, 1,                                                                       "and writes nothing");

        my $third = ($total / 3)->bfround(-4, 'even');                             # 6.6633
        $orm->insert(invoices => {id => 2, total => $third});

        my $cents = ($total / 3)->bfround(-2, 'even');                             # 6.66, stored as 6.6600
        $orm->insert(invoices => {id => 3, total => $cents});
        is($orm->handle('invoices')->where({total => $_})->count, 1, "A rounded amount is stored ($_)") for '6.6633', '6.66';
    }
};

# t/lib/DBIx/QuickORM/Test/Numbers.pm runs the same type on every database
{
    my $code = sub {
        my ($file) = @_;
        open(my $fh, '<:encoding(UTF-8)', $file)                                                      or die "Could not open $file: $!";
        my ($type) = join('' => <$fh>) =~ m/(package My::Type::Money;.*?sub is_float \{.*?POK.*?\})/s or die "No money type in $file";
        return $type =~ s/\s+//gr;
    };
    is($code->('t/lib/DBIx/QuickORM/Test/Numbers.pm'), $code->('lib/DBIx/QuickORM/Manual/MoneyTypes.pm'), "The copy in Test::Numbers is the same");
}

done_testing;
