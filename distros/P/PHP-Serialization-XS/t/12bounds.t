#!/usr/bin/env perl
use strict;
use warnings;

use Test::More;
use PHP::Serialization::XS qw(unserialize);

sub fails {
    my ($input, $name) = @_;
    my $value = eval { unserialize($input) };
    ok !defined $value && $@ =~ /^ERROR/, $name
        or diag explain [$value, $@];
}

fails('O:2720:"', 'object length beyond input');
fails('s:-1:"abc";', 'negative string length');
fails('a:-1:{}', 'negative array count');

my $token = 'marker-5d1e77';
eval { unserialize("s:" . length($token) . ":\"$token\";") };
my $value = eval { unserialize('O:2720:"') };
unlike($@, qr/\Q$token\E/, 'error does not contain an earlier input token');

done_testing;
