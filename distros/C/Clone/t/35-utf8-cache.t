#!/usr/bin/perl

# Clone of a UTF-8 string with a populated PERL_MAGIC_utf8 cache: the
# clone carries no cache, and every character operation on it agrees
# with the original.

use strict;
use warnings;
use Test::More;
use Clone qw(clone);
use B;

sub has_utf8_cache {
    my ($ref) = @_;
    my $obj = B::svref_2object($ref);
    return 0 unless $obj->isa('B::PVMG');
    for (my $mg = $obj->MAGIC; $mg; $mg = $mg->MOREMAGIC) {
        return 1 if $mg->TYPE eq 'w';
    }
    return 0;
}

# Builds a decoded string of $n repetitions of a two-character unit
# (2- and 3-byte UTF-8 sequences), then warms its UTF-8 cache with
# length() and index() so both the length and the offset pairs are set.
sub warm_string {
    my ($n) = @_;
    my $s = "x" . ("\x{e9}\x{2603}" x $n);
    my $len = length($s);
    my $idx = index($s, "\x{2603}");
    return ($s, $len, $idx);
}

# Checks that $copy answers like a fresh, uncached copy of $orig.
sub same_chars {
    my ($copy, $orig, $label) = @_;
    my $plain = "$orig";    # fresh SV, no cache
    is(length($copy), length($plain), "$label: length");
    is(index($copy, "\x{2603}"), index($plain, "\x{2603}"), "$label: index");
    is(rindex($copy, "\x{e9}"), rindex($plain, "\x{e9}"), "$label: rindex");
    is(substr($copy, -3), substr($plain, -3), "$label: substr from the end");
    is(substr($copy, int(length($plain) / 2), 5),
       substr($plain, int(length($plain) / 2), 5), "$label: substr in the middle");
    ok($copy eq $plain, "$label: same content");
}

for my $n (10, 60, 5_000, 1_000_000) {
    my ($s, $len, $idx) = warm_string($n);
    my $label = "n=$n (" . length($s) . " chars)";
    is($len, 2 * $n + 1, "$label: length before clone");
    is($idx, 2, "$label: index before clone");
    ok(has_utf8_cache(\$s), "$label: original carries a UTF-8 cache");

    my $c = clone(\$s);
    ok(!has_utf8_cache($c), "$label: clone carries no UTF-8 cache");
    same_chars($$c, $s, "$label clone");
    same_chars($s, $s, "$label original after clone");

    # The clone rebuilds its own cache on use and stays correct.
    my $again = length($$c) + index($$c, "\x{e9}", 3);
    is($again, 2 * $n + 1 + 3, "$label: clone answers after rebuilding its cache");
}

# A string cloned by value (a scalar leaf, not a reference).
{
    my ($s) = warm_string(200);
    my $c = clone($s);
    same_chars($c, $s, "scalar leaf");
}

# pos() and //g matches populate the cache as well.
{
    my ($s) = warm_string(300);
    $s =~ /\x{2603}/g for 1 .. 7;
    my $pos = pos($s);
    is($pos, 15, "pos after seven //g matches");
    my $c = clone(\$s);
    same_chars($$c, $s, "after //g");
    pos($$c) = undef;
    my $count = () = $$c =~ /\x{2603}/g;
    is($count, 300, "clone: //g match count");
    pos($$c) = 50;
    $$c =~ /\x{e9}/g;
    is(pos($$c), 52, "clone: pos after a //g match from offset 50");
}

# Short string (fewer characters than the cache's byte size).
{
    my ($s) = warm_string(5);
    is(length($s), 11, "short string length");
    my $c = clone(\$s);
    same_chars($$c, $s, "short string");
    # Exercise the clone's cache across several offsets.
    my @got = map { substr($$c, $_, 1) } 0 .. 10;
    my @want = map { substr("$s", $_, 1) } 0 .. 10;
    is_deeply(\@got, \@want, "short string: every character by offset");
}

# Containers holding cached strings.
{
    my @strings;
    for my $n (3, 150, 2_000) {
        my ($s) = warm_string($n);
        push @strings, $s;
    }
    my %h = (map { ("k$_" => $strings[$_]) } 0 .. $#strings);
    my @a = @strings;
    my $data = { hash => \%h, array => \@a, nested => [ { s => $a[2] } ] };
    my $warm = 0;
    $warm += length($_) + index($_, "\x{2603}")
        for values %h, @a, $data->{nested}[0]{s};
    ok($warm > 0, "container strings warmed");
    ok(has_utf8_cache(\$a[1]), "array element carries a UTF-8 cache");

    my $c = clone($data);
    for my $i (0 .. $#strings) {
        same_chars($c->{hash}{"k$i"}, $strings[$i], "hash value k$i");
        same_chars($c->{array}[$i], $strings[$i], "array element $i");
    }
    same_chars($c->{nested}[0]{s}, $strings[2], "nested value");
}

done_testing;
