#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use Crypt::Symmetric::Primitives;

sub bytes { $_[0] eq '-' ? '' : pack 'H*', $_[0] }

is(unpack('H*', Crypt::Symmetric::Primitives::argon2id(
        password => "\x01" x 32, salt => "\x02" x 16, secret => "\x03" x 8, data => "\x04" x 12,
        memory => 32, passes => 3, lanes => 4, bytes => 32)),
    '0d640df58d78766c08c037a34a8b53c9d01ef0452d75b65eb52520e96b01e659',
    'the RFC 9106 section 5.3 vector');

open my $fh, '<', 't/data/argon2id.txt' or die "cannot read t/data/argon2id.txt: $!";
my ($rows, $note) = (0, '');
while (my $line = <$fh>) {
    chomp $line;
    if ($line =~ /^# (.*)/) { $note = $1; next }
    my ($memory, $passes, $lanes, $bytes, $password, $salt, $secret, $data, $want) = split /\t/, $line;
    $rows++;
    my %in = (
        password => bytes($password), salt => bytes($salt),
        memory => $memory, passes => $passes, lanes => $lanes, bytes => $bytes,
    );
    $in{secret} = bytes($secret) if $secret ne '-';
    $in{data}   = bytes($data)   if $data ne '-';
    is(unpack('H*', Crypt::Symmetric::Primitives::argon2id(%in)), $want,
        "$note: $memory KiB, $passes passes, $lanes lanes, $bytes bytes");
}
close $fh;
is($rows, 34, 'the pinned rows are all there');

my %base = (password => 'password', salt => 'saltsalt', memory => 16, passes => 1);
my $tag  = Crypt::Symmetric::Primitives::argon2id(%base);

is(length $tag, 32, '32 bytes when no length is given');
ok(!utf8::is_utf8($tag), 'a tag is bytes');
is(Crypt::Symmetric::Primitives::argon2id(%base), $tag, 'the same inputs give the same tag');
is(Crypt::Symmetric::Primitives::argon2id(%base, lanes => 1, bytes => 32), $tag, 'one lane and 32 bytes are the defaults');
is(Crypt::Symmetric::Primitives::argon2id(%base, secret => undef, data => undef), $tag, 'undef secret and data are none');
is(Crypt::Symmetric::Primitives::argon2id(%base, secret => '', data => ''), $tag, 'empty secret and data are none');

for my $change (
    [ password => 'passwore' ], [ salt => 'saltsalu' ], [ memory => 17 ], [ memory => 20 ],
    [ passes => 2 ], [ lanes => 2 ], [ secret => 's' ], [ data => 'd' ],
) {
    isnt(Crypt::Symmetric::Primitives::argon2id(%base, @$change), $tag, "a different $change->[0] is a different tag");
}
isnt(Crypt::Symmetric::Primitives::argon2id(%base, secret => 'x'), Crypt::Symmetric::Primitives::argon2id(%base, data => 'x'),
    'a secret is not data');
is(Crypt::Symmetric::Primitives::argon2id(%base, secret => 'y', secret => 'x'), Crypt::Symmetric::Primitives::argon2id(%base, secret => 'x'),
    'of a name given twice the last one stands');
is(Crypt::Symmetric::Primitives::argon2id(%base, secret => 'x', secret => undef), $tag, 'so a secret given and then given as undef is no secret');
is(Crypt::Symmetric::Primitives::argon2id(%base, data => 'x', data => undef), $tag, 'and the same for data');
isnt(substr(Crypt::Symmetric::Primitives::argon2id(%base, bytes => 64), 0, 32), $tag, '32 bytes is not the first half of 64');

my @refusals = (
    [ [ 'password' ],                         qr/\ACrypt::Symmetric::Primitives::argon2id takes name and value pairs/, 'an odd list' ],
    [ [ %base, cost => 1 ],                   qr/\ACrypt::Symmetric::Primitives::argon2id does not know 'cost'/,       'an unknown option' ],
    [ [ salt => 'saltsalt', memory => 16, passes => 1 ],     qr/\Aargon2id needs a password/,           'no password' ],
    [ [ %base, password => undef ],           qr/\Aargon2id needs a password/,                          'an undef password' ],
    [ [ password => 'p', memory => 16, passes => 1 ],        qr/\Aargon2id needs a salt/,               'no salt' ],
    [ [ password => 'p', salt => 'saltsalt', passes => 1 ],  qr/\Aargon2id needs a memory cost/,        'no memory' ],
    [ [ password => 'p', salt => 'saltsalt', memory => 16 ], qr/\Aargon2id needs a number of passes/,   'no passes' ],
    [ [ %base, salt => 'sevench' ],           qr/\Aan argon2id salt is at least 8 bytes/,               'a 7 byte salt' ],
    [ [ %base, bytes => 3 ],                  qr/\Aargon2id: bytes is a whole number from 4 to 1048576 at /,   'a 3 byte tag' ],
    [ [ %base, bytes => 1024 * 1024 + 1 ],    qr/\Aargon2id: bytes is a whole number from 4 to 1048576 at /,   'a tag over 1 MiB' ],
    [ [ %base, memory => 7 ],                 qr/\Aargon2id: memory is a whole number from 8 to 4294967295 at /, '7 KiB' ],
    [ [ %base, memory => 15, lanes => 2 ],    qr/\Aargon2id needs at least 8 KiB of memory a lane/,     '15 KiB for two lanes' ],
    [ [ %base, passes => 0 ],                 qr/\Aargon2id: passes is a whole number from 1 to 4294967295 at /, 'no passes at all' ],
    [ [ %base, lanes => 0 ],                  qr/\Aargon2id: lanes is a whole number from 1 to 16777215 at /,  'no lanes' ],
    [ [ %base, lanes => 16777216 ],           qr/\Aargon2id: lanes is a whole number from 1 to 16777215 at /,  '2**24 lanes' ],
    [ [ %base, memory => 2**32 ],             qr/\Aargon2id: memory is a whole number from 8 to 4294967295 at /, 'memory past 32 bits, which is not taken for less' ],
    [ [ %base, passes => 2**32 ],             qr/\Aargon2id: passes is a whole number from 1 to 4294967295 at /, 'passes past 32 bits' ],
    [ [ %base, passes => -1 ],                qr/\Aargon2id: passes is a whole number from 1 to 4294967295 at /, 'passes below zero, which is not taken for a great many' ],
    [ [ %base, memory => '64M' ],             qr/\Aargon2id: memory is a whole number from 8 to 4294967295 at /, 'a memory cost with a letter after it' ],
    [ [ %base, memory => 16.9 ],              qr/\Aargon2id: memory is a whole number from 8 to 4294967295 at /, 'a memory cost with a fraction, which is not cut off' ],
    [ [ %base, passes => 'one' ],             qr/\Aargon2id: passes is a whole number from 1 to 4294967295 at /, 'passes as a word' ],
    [ [ %base, memory => undef ],             qr/\Aargon2id needs a memory cost/,                       'an undef memory cost, which is one not given' ],
    [ [ %base, password => "\x{263a}" ],      qr/\AWide character/,                                     'a wide character in the password' ],
);
for my $case (@refusals) {
    my ($args, $pattern, $name) = @$case;
    my $lived = eval { Crypt::Symmetric::Primitives::argon2id(@$args); 1 };
    ok(!$lived, "$name is refused");
    like($@, $pattern, "$name says why");
}

{
    Crypt::Symmetric::Primitives::_allocator_hook(-1);
    my $hooked = Crypt::Symmetric::Primitives::argon2id(%base);
    my ($calls, $live) = (Crypt::Symmetric::Primitives::_allocator_calls(), Crypt::Symmetric::Primitives::_allocator_live());
    Crypt::Symmetric::Primitives::_allocator_restore();
    is($hooked, $tag, 'the tag is the same through a counting allocator');
    is($calls, 1, 'one allocation for the whole derivation');
    is($live, 0, 'and it is given back');
}

{
    Crypt::Symmetric::Primitives::_allocator_hook(0);
    my $got   = eval { Crypt::Symmetric::Primitives::argon2id(%base) };
    my $error = $@;
    my $live  = Crypt::Symmetric::Primitives::_allocator_live();
    Crypt::Symmetric::Primitives::_allocator_restore();
    is($got, undef, 'no tag when the memory cannot be had');
    like($error, qr/\Aargon2id could not get 16 KiB of memory at /, 'and the error names the amount');
    is($live, 0, 'nothing is left held');
    is(Crypt::Symmetric::Primitives::argon2id(%base), $tag, 'the next call works');
}

SKIP: {
    skip 'a perl with 64 bit sizes can map this', 2 if length(pack 'J', 0) > 4;
    my $got = eval { Crypt::Symmetric::Primitives::argon2id(%base, memory => 4_194_304) };
    is($got, undef, 'four gibibytes on a 32 bit perl gives no tag');
    like($@, qr/\Aargon2id could not get 4194304 KiB of memory/, 'and fails cleanly');
}

done_testing;
