use v5.36;
use Test::More;
use Scalar::Util qw(refaddr blessed);
use Steriol::Decoder::PP;
use Steriol::Dump qw(dump_steriol);

# The track flag where Sereal allows it besides on values: on PAD (Sereal
# spec f8d7f28f), where it gives the item after the run of PADs one more
# offset, and on hash keys and names (class names, REGEXP strings), where
# it has no effect. Every case runs in both decoders.

my @dec = ([ PP => 'Steriol::Decoder::PP' ]);
push @dec, [ XS => 'Steriol::Decoder::XS' ] if eval { require Steriol::Decoder::XS; 1 };
note('decoders: ' . join ' ', map { $_->[0] } @dec);

my $H = "=\xF3tl\x01\x00\x00";    # a Perl-page header
my $R = "=\xF3tl\x01\x04\x00";    # a rud1-page header
sub doc ($hex, $head = $H) { $head . pack 'H*', $hex =~ s/\s+//gr }

package Fz {
    sub FREEZE ($self, $s) { ($self->{x}) }
    sub THAW ($class, $s, $x) { bless { x => $x }, $class }
}

for my $d (@dec) {
    my ($b, $class) = @$d;
    my $dec = $class->new;
    my $v;

    # one tracked PAD before a value: a REFP to the PAD's offset
    $v = $dec->decode(doc('42 bf 01 29 02'));
    is(refaddr($v->[1]), refaddr(\$v->[0]), "$b: REFP to a tracked PAD is a reference to the value after it");

    # PADs, tracked and not, before one value: REFP and ALIAS to each
    $v = $dec->decode(doc('45 bf 3f bf 01 29 02 29 04 2e 02 2e 04'));
    is(refaddr($v->[1]), refaddr(\$v->[0]), "$b: REFP to the first tracked PAD");
    is(refaddr($v->[2]), refaddr(\$v->[0]), "$b: REFP to the second tracked PAD");
    is(refaddr(\$v->[3]), refaddr(\$v->[0]), "$b: ALIAS to the first tracked PAD");
    is(refaddr(\$v->[4]), refaddr(\$v->[0]), "$b: ALIAS to the second tracked PAD");

    # tracked PADs between REFN and ARRAY are the array
    $v = $dec->decode(doc('42 28 bf bf 2b 01 29 03 29 04'));
    is(refaddr($v->[0][0]), refaddr($v->[0]), "$b: REFP from inside the array to a tracked PAD before it");
    is(refaddr($v->[1]), refaddr($v->[0]), "$b: REFP after the array to the second tracked PAD");
    $v = $dec->decode(doc('42 28 bf 2a 01 61 61 01 29 03'));
    is(refaddr($v->[1]), refaddr($v->[0]), "$b: a tracked PAD before HASH is the hash");

    # a tracked PAD before a REFN: the scalar that holds the reference
    $v = $dec->decode(doc('42 bf 28 01 29 02'));
    is(refaddr($v->[1]), refaddr(\$v->[0]), "$b: a tracked PAD before REFN is the scalar holding the reference");

    # a tracked PAD before an object and before WEAKEN
    $v = $dec->decode(doc('42 bf 2c 63 46 6f 6f 28 2b 00 29 02'));
    is(blessed($v->[0]), 'Foo', "$b: a tracked PAD before OBJECT");
    is(refaddr($v->[1]), refaddr(\$v->[0]), "$b: REFP to it is a reference to the object's holder");

    # the track flag on class names, with OBJECTV and COPY to them
    for my $c ([ 'SHORT_BINARY', 'e3 46 6f 6f' ], [ 'BINARY', 'a6 03 46 6f 6f' ], [ 'STR_UTF8', 'a7 03 46 6f 6f' ]) {
        my ($what, $hex) = @$c;
        $v = $dec->decode(doc("43 2c $hex 28 2b 00 2d 03 28 2b 00 2f 03"));
        is(join(',', map { ref || $_ } @$v), 'Foo,Foo,Foo', "$b: tracked $what class name, OBJECTV and COPY to it");
        ok(refaddr($v->[0]) != refaddr($v->[1]), "$b: two objects");
    }
    $v = $dec->decode(doc('43 63 46 6f 6f 2c af 02 28 2b 00 2d 07 28 2b 00'));
    is(join(',', map { ref || $_ } @$v), 'Foo,Foo,Foo', "$b: a tracked COPY as class name, OBJECTV to it");
    $v = $dec->decode(doc('32 e2 46 7a 41 05'));
    is($v->{x}, 5, "$b: OBJECT_FREEZE with a tracked class name");
    is(blessed($v), 'Fz', "$b: thawed into its class");

    # the track flag on REGEXP strings and hash keys
    $v = $dec->decode(doc('42 28 b1 e3 61 2b 62 e1 69 2f 04'));
    is("${ $v->[0] }", '(?^i:a+b)', "$b: REGEXP with tracked pattern and modifiers");
    is($v->[1], 'a+b', "$b: COPY of the tracked pattern");
    $v = $dec->decode(doc('42 51 e1 61 01 2f 03'));
    is_deeply($v, [ { a => 1 }, 'a' ], "$b: a tracked hash key, COPY of it");

    # what stays refused
    my @bad = (
        [ 'REFP to a tracked class name',   doc('42 2c e3 46 6f 6f 28 2b 00 29 03'),
          'REFP to offset 3, which holds no tracked item', 16 ],
        [ 'ALIAS to a tracked class name',  doc('42 2c e3 46 6f 6f 28 2b 00 2e 03'),
          'ALIAS to offset 3, which holds no tracked item', 16 ],
        [ 'REFP to a tracked hash key',     doc('42 51 e1 61 01 29 03'),
          'REFP to offset 3, which holds no tracked item', 12 ],
        [ 'COPY to a tracked PAD',          doc('42 bf 63 61 62 63 2f 02'),
          'COPY of offset 2, which holds no string', 13 ],
        [ 'OBJECTV to a tracked PAD',       doc('42 2c bf 63 46 6f 6f 28 2b 00'),
          'the class name is not a string', 9 ],
        [ 'PAD before a hash key',          doc('51 3f 61 61 01'),
          'the hash key is not a string', 8 ],
        [ 'tracked PAD before an immortal', doc('28 bf 3b'),
          'a tracked immortal', 9 ],
        [ 'tracked PAD before ALIAS',       doc('42 01 bf 2e 02'),
          'a tracked ALIAS', 10 ],
        [ 'tracked PAD at the end',         doc('42 01 bf'),
          'truncated document', 10 ],
        [ 'WEAKEN, PAD, WEAKEN',            doc('42 28 ab 00 30 3f 30 29 03'),
          'WEAKEN of a WEAKEN', 11 ],
        [ 'tracked PAD on the rud1 page',   doc('bf 01', $R),
          'the rud1 page has no tracked items', 7 ],
        [ 'tracked key on the rud1 page',   doc('51 e1 61 01', $R),
          'the rud1 page has no tracked items', 8 ],
    );
    for my $c (@bad) {
        my ($what, $doc, $msg, $at) = @$c;
        eval { $dec->decode($doc) };
        like($@, qr/\ASteriol: \Q$msg\E at byte offset $at at /, "$b: $what is refused");
    }
}

# the dumper shows a tracked PAD's offset
my $text = dump_steriol(doc('45 bf 3f bf 01 29 02 29 04 2e 02 2e 04'));
like($text, qr/^000008  bf +  PAD\+T \@2  the next item$/m, 'the dumper shows a tracked PAD and its offset');
like($text, qr/^000009  3f +  PAD$/m, 'and an untracked PAD');

done_testing;
