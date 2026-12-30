# Data::Dig

Walk a chain of methods, hash keys and array indexes, stopping at the first
undef.

    use Data::Dig qw(dig dig_m);

    my $city = dig( $order, qw(customer address city) ) || 'unknown';

    # instead of
    # my $city = $order
    #     && $order->customer
    #     && $order->customer->address
    #     && $order->customer->address->city
    #     || 'unknown';

`dig` calls a method on an object, reads a key from an unblessed hash and an
index from an unblessed array, deciding from the start at each step.
`dig_m` treats every integer step as an array index and every other step as a
method call. Both work on Perl 5.8.1 and later. See the POD in
`lib/Data/Dig.pm` for the details.

# INSTALLATION

Data::Dig needs Perl 5.8.1 or later. From a checkout:

    perl Makefile.PL
    make
    make test
    make install
