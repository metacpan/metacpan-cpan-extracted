#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use File::Raw::JSON qw(file_json_decode file_json_encode);

{
    package Counted;
    sub TIESCALAR { my ($class, $value) = @_; bless { value => $value, fetches => 0 }, $class }
    sub FETCH     { $_[0]{fetches}++; $_[0]{value} }
    sub STORE     { $_[0]{value} = $_[1] }
}

require Tie::Array;
require Tie::Hash;

subtest 'decode reads a substr argument' => sub {
    my $padded = 'xx{"a":[1,2]}';
    is_deeply(file_json_decode(substr $padded, 2), { a => [1, 2] },
        'two argument substr');
    is_deeply(file_json_decode(substr($padded, 2, 11)), { a => [1, 2] },
        'three argument substr');
    is($padded, 'xx{"a":[1,2]}', 'the source string is unchanged');

    my $forward = sub { file_json_decode($_[0]) };
    is_deeply($forward->(substr $padded, 2), { a => [1, 2] },
        'substr forwarded through @_');

    my $lines = qq(xx{"a":1}\n{"a":2}\n);
    is_deeply(file_json_decode(substr($lines, 2), mode => 'lines'),
        [{ a => 1 }, { a => 2 }], 'substr in lines mode');
};

subtest 'decode reads a tied scalar once' => sub {
    my $object = tie my $tied, 'Counted', '{"b":2}';
    is_deeply(file_json_decode($tied), { b => 2 }, 'tied scalar decoded');
    is($object->{fetches}, 1, 'one FETCH');

    tie my $empty, 'Counted', undef;
    is(file_json_decode($empty), undef, 'tied undef decodes to undef');
};

subtest 'decode reads the current capture' => sub {
    'a[1]' =~ /a(.*)/;
    is_deeply(file_json_decode($1), [1], 'first capture');
    'b[1,2,3]' =~ /b(.*)/;
    is_deeply(file_json_decode($1), [1, 2, 3], 'capture after a second match');
};

subtest 'encode reads a magical scalar' => sub {
    my $padded = 'xxhello';
    is(file_json_encode(substr($padded, 2), allow_nonref => 1), '"hello"',
        'substr as the top value');

    my $object = tie my $tied, 'Counted', 'text';
    is(file_json_encode($tied, allow_nonref => 1), '"text"',
        'tied scalar as the top value');
    is($object->{fetches}, 1, 'one FETCH');

    tie my $number, 'Counted', 42;
    is(file_json_encode($number, allow_nonref => 1), '42',
        'tied scalar holding a number');

    tie my $holder, 'Counted', [1, { k => 'v' }];
    is(file_json_encode($holder), '[1,{"k":"v"}]',
        'tied scalar holding a reference');

    'zzworld' =~ /zz(.*)/;
    is(file_json_encode($1, allow_nonref => 1), '"world"', 'capture');
};

subtest 'encode walks a tied array' => sub {
    tie my @tied, 'Tie::StdArray';
    @tied = (1, 'x', undef, [2, 3], { k => 'v' });
    is(file_json_encode(\@tied), '[1,"x",null,[2,3],{"k":"v"}]',
        'tied array at the top');
    is(file_json_encode({ list => \@tied }), '{"list":[1,"x",null,[2,3],{"k":"v"}]}',
        'tied array inside a hash');

    tie my @none, 'Tie::StdArray';
    is(file_json_encode(\@none), '[]', 'empty tied array');

    tie my @records, 'Tie::StdArray';
    @records = ({ a => 1 }, { a => 2 });
    is(file_json_encode(\@records, mode => 'lines'), qq({"a":1}\n{"a":2}\n),
        'tied array of records in lines mode');
};

subtest 'encode walks a tied hash' => sub {
    tie my %tied, 'Tie::StdHash';
    %tied = (b => [1], a => 'x');
    is(file_json_encode(\%tied, sort_keys => 1), '{"a":"x","b":[1]}',
        'tied hash with sorted keys');

    tie my %single, 'Tie::StdHash';
    %single = (only => 1);
    is(file_json_encode(\%single), '{"only":1}', 'tied hash in one pass');
};

done_testing;
