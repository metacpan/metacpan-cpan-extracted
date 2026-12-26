use strict;
use warnings;

# Skipped without the libraries: the other tests of this distribution only need Test::More
BEGIN {
    unless (eval { require Test2::V0; require Test2::Tools::FastCheck; 1 }) {
        require Test::More;
        Test::More::plan(skip_all => 'Test2::V0 and Test2::Tools::FastCheck are needed');
    }
}

use Test2::V0;
use Test2::Tools::FastCheck;
use Type::Alias ();
use Types::Standard qw(Int Str Tuple Dict);

# A declaration ([...] is a tuple, {...} a dict) and the same type written by hand
sub declaration {
    my ($depth) = @_;
    my $leaf = fc->constant_from([ Int, Int, 1 ], [ Str, Str, 'a' ]);
    return $leaf unless $depth;
    my $child = declaration($depth - 1);
    return fc->oneof(
        $leaf,
        fc->tuple($child, $child)->map(sub {
            my ($x, $y) = @{ $_[0] };
            [ [ $x->[0], $y->[0] ], Tuple[ $x->[1], $y->[1] ], [ $x->[2], $y->[2] ] ];
        }),
        $child->map(sub {
            my ($given, $type, $valid) = @{ $_[0] };
            [ { key => $given }, Dict[ key => $type ], { key => $valid } ];
        }),
    );
}

my $value = fc->constant_from(1, 'a', undef, [], {}, [ 1, 'a' ], [ 'a', 1 ], { key => 1 }, { key => 'a' });

property 'to_type builds the type written by hand' => [ declaration(2), $value ], sub {
    my ($declared, $other) = @_;
    my ($given, $type, $valid) = @$declared;
    my $built = Type::Alias::to_type($given);
    ok $built->check($valid), 'accepts a valid value';
    is !!$built->check($other), !!$type->check($other), 'agrees on another value';
};

done_testing;
