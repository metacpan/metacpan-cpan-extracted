use strict;
use warnings;
use Test::More tests => 22;
use Tie::Hash;
use Set::Object qw(set weak_set ish_int);

my @warnings;
$SIG{__WARN__} = sub { push @warnings, @_ };

# RT #141460: a string argument to intersection segfaulted
{
    my $s = Set::Object->new("foo");
    is($s->intersection("bar")->size, 0, "intersection with a string");
    is($s->intersection("foo")->size, 1, "intersection with a member string");
    is(set("0", "a")->intersection("0")->size, 1, "intersection with a false string");
    isa_ok(set(1)->new(2), "Set::Object", "new on an instance");
}

# RT #93516: the set() function dropped a leading set argument
{
    is(set(set())->size, 1, "set(set())");
    is(set(set(2, 4, 6), "foo")->size, 2, "set(set(...), 'foo')");
    is(set(set(), set())->size, 2, "set(set(), set())");
    { package WeakUser; Set::Object::Weak->import('set'); }
    my $inner = set();
    is(WeakUser::set($inner, "x")->size, 2, "Set::Object::Weak's set(set(), ...)");
}

# RT #144734 / #90070: @{} overload
{
    my $s = set();
    is(scalar(@$s), 0, "\@\$set of an empty set");
    $s = set(3, 1, 2);
    is_deeply([@$s], [1, 2, 3], "\@\$set is sorted");
    my $sorts = 0;
    my $members = Set::Object->can("members");
    no warnings 'redefine';
    local *Set::Object::members = sub { $sorts++; goto &$members };
    my @copy = @$s;
    is($sorts, 1, "\@\$set sorts once, not for every element");
    my $r = \@$s;
    push @$r, 4;
    is_deeply([@$r], [1, 2, 3, 4], "\@\$set re-sorts after a change");
}

# tied array SPLICE inserted its offset and length as members
{
    my $s = set(4, 5, 6);
    my @removed = splice @$s, 1, 1, 9;
    is_deeply([sort @$s], [4, 6, 9], "splice \@\$set");
    is_deeply(\@removed, [5], "splice \@\$set returns the removed members");
}

# weak sets kept dangling pointers to freed members
{
    my $s = weak_set();
    {
        my $str = "string";
        $s->insert(\$str);
    }
    is($s->size, 0, "weak set drops a freed scalar referent");

    $s = set({}, [], "x");
    $s->weaken;
    is($s->size, 1, "weaken drops members only the set referenced");
}

# a weak set dying before its (tied) member
{
    my %tied;
    tie %tied, 'Tie::StdHash';
    {
        my $s = set(\%tied);
        $s->weaken;
        is_deeply(Set::Object::get_magic(\%tied), [$$s], "magic cast");
    }
    is(Set::Object::get_magic(\%tied), undef, "magic dispelled");
}

# strings with the same characters are equal regardless of their encoding
{
    my ($bytes, $utf8) = ("\xe9", "\xe9");
    utf8::upgrade($utf8);
    is(set($bytes, $utf8)->size, 1, "latin1 and utf8 strings are equal");
    my $smiley = "\x{263a}";
    is((set($smiley)->members)[0], $smiley, "wide character member");
}

is(ish_int(-1.5), undef, "ish_int(-1.5)");

is_deeply(\@warnings, [], "no warnings");
