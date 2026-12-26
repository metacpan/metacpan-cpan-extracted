use strict;
use warnings;
use Test2::V0;
use JSON::UnblessObject qw(unbless_object);

# Test2 loads Carp, so the module is loaded alone in another perl
is system($^X, (map { "-I$_" } grep { !ref } @INC), '-e', 'require JSON::UnblessObject'), 0, 'loads alone';

package Local::Collection {
    use overload '@{}' => sub {
        use warnings FATAL => 'all';
        my (undef, $other, $swapped) = @_;
        die 'expected the arguments of an overload' unless @_ == 3 && !defined $other && $swapped == 0;
        $_[0]->{items};
    }, fallback => 1;
}

is unbless_object(bless({ items => [] }, 'Local::Collection'), []), [], 'an object overloading @{}';

{
    my $zero = bless { secret => 1 }, '0';
    is unbless_object($zero, {}), {}, 'an object of the package 0';
    like dies { unbless_object(bless({}, 'Local::Row'), $zero) }, qr/object not supported spec/, 'a spec of the package 0';
}

done_testing;
