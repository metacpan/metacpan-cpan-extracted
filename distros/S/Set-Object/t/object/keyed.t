use strict;
use warnings;
use Test::More tests => 22;
use Set::Object qw(set weak_set);

my $by_hello = sub { $_[0]{hello} };

# RT #69288
my $set = set({ hello => 1 }, { hello => 1 }, { hello => 2 }, "str");
is($set->size, 4, "unkeyed set compares by address");
is($set->key_by($by_hello), $set, "key_by returns the set");
is($set->size, 3, "key_by drops duplicates by key");
is($set->key_function, $by_hello, "key_function");

ok($set->includes({ hello => 1 }), "includes another object with the same key");
ok(!$set->includes({ hello => 3 }), "does not include an unknown key");
ok($set->includes("str"), "scalars still compare as strings");
is($set->insert({ hello => 2 }), 0, "insert of a duplicate key");
is($set->insert({ hello => 3 }), 1, "insert of a new key");
is($set->remove({ hello => 3 }), 1, "remove by another object with the same key");
is($set->size, 3, "size after remove");

my $first = (grep { ref && $_->{hello} == 1 } $set->members)[0];
$first->{hello} = 42;    # changes its key
is($set->remove($first), 1, "remove the same object after its key changed");
ok(!$set->includes({ hello => 1 }), "its old key is gone");

my $other = set({ hello => 2 }, { hello => 5 });
my $inter = $set * $other;
is($inter->size, 1, "intersection uses the key function");
is($inter->key_function, $by_hello, "result of a set operation is keyed");
is(($set + $other)->size, 3, "union uses the key function");
ok($set->equal(set({ hello => 2 }, "str")), "equal uses the key function");

is($set->key_by(undef)->key_function, undef, "key_by(undef)");
is($set->insert({ hello => 2 }), 1, "unkeyed again");

eval { set()->key_by("nope") };
like($@, qr/code reference/, "key_by needs a code reference");
eval { set()->key_by(sub { undef })->insert({}) };
like($@, qr/returned undef/, "key function returning undef");

# a weak keyed set forgets the key of a freed member
my $weak = weak_set()->key_by($by_hello);
{
    my $obj = { hello => 7 };
    $weak->insert($obj);
}
my $obj = { hello => 7 };
is($weak->insert($obj), 1, "freed member's key is released");
