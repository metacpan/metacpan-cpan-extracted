use strict;
use warnings;
use Test2::V0;
use Test2::Require::Module 'Test2::Tools::FastCheck';
use Test2::Tools::FastCheck;
use JSON::UnblessObject qw(unbless_object);

package Local::Row {
    sub a { $_[0]{a} }
    sub b { $_[0]{b} }
}

# A recipe: a plain value, an object with the accessors a and b, or an iterator
sub recipe {
    my ($depth) = @_;
    my $leaf = fc->tuple(fc->constant('leaf'), fc->constant_from(undef, 0, '', 'x', 12));
    return $leaf unless $depth;
    my $child = recipe($depth - 1);
    return fc->oneof(
        $leaf,
        fc->tuple(fc->constant('row'), fc->tuple($child, $child)),
        fc->tuple(fc->constant('list'), fc->array($child, max_length => 3)),
    );
}

# The object, its spec and the plain value expected from them
sub build {
    my ($node) = @_;
    my ($kind, $value) = @$node;
    return ($value, 1, $value) if $kind eq 'leaf';

    my @children = map { [ build($_) ] } @$value;
    # undef ends an iterator, so a list has none
    @children = grep { defined $_->[0] } @children if $kind eq 'list';
    my @objects = map { $_->[0] } @children;
    my @specs = map { $_->[1] } @children;
    my @expected = map { $_->[2] } @children;

    return (
        bless({ a => $objects[0], b => $objects[1], secret => 1 }, 'Local::Row'),
        { a => $specs[0], b => $specs[1] },
        { a => $expected[0], b => $expected[1] },
    ) if $kind eq 'row';

    return (bless({ items => [@objects] }, 'Local::Iterator'), \@specs, \@expected);
}

package Local::Iterator {
    sub next { shift @{ $_[0]{items} } }
}

property 'the fields named by the spec are projected' => [ recipe(3) ], sub {
    my ($recipe) = @_;
    my ($object, $spec, $expected) = build($recipe);
    is unbless_object($object, $spec), $expected;
};

done_testing;
