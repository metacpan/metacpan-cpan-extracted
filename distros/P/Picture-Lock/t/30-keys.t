#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use Picture::Lock;
use Crypt::Symmetric::Primitives;

# The engine, asked in the words of a vector file.
my $engine = do './t/vector-engine.pl'
    or die 'cannot load t/vector-engine.pl: ' . ($@ || $!);
# A second reading of the key schedule and the header, in Perl, written from
# the contract and not from the code under test. It is handed the engine's own
# hash, seal and key derivation, which have tests and published vectors of
# their own, so what is held to it here is how they are put together.
my $reference = do './t/keys-reference.pl'
    or die 'cannot load t/keys-reference.pl: ' . ($@ || $!);
my ($answer, $differences, $prim) = @{$engine}{qw(answer differences primitives)};
my $second = $reference->{answer};

my @rungs  = (0, 1, 4, 13, 40, 121, 364, 1093, 3280, 9841, 29524);
my $small  = '8,64,1,3,1,2,16';
my @small  = (8, 64, 1, 3, 1, 2, 16);

sub hexed   { length $_[0] ? unpack('H*', $_[0]) : '-' }
sub unpairs { @{ $_[0] } ? join(' ', map { "$_->[0],$_->[1]" } @{ $_[0] }) : '-' }
sub inputs  { my ($fields) = @_; return { map { $_ => $fields->{$_} } grep { !/\Awant/ } keys %$fields } }

# The same numbers on a 32 bit perl as on a 64 bit one.
my $state = 11;
sub roll {
    my ($below) = @_;
    use integer;
    $state = ($state * 1103515245 + 12345) & 0x7fffffff;
    return ($state >> 8) % $below;
}
sub rolled { join '', map { chr roll(256) } 1 .. $_[0] }

# The check at the end of a header, put right after a change as someone who
# meant the change would put it right.
sub mended {
    my ($header) = @_;
    return substr($header, 0, 299)
         . $prim->{blake2b}->(message => substr($header, 0, 299), bytes => 8, personal => 'piclock header');
}

# What the reference and the engine each say of one call, and where they part.
sub held {
    my ($kind, $fields, $parts, $met) = @_;
    my $theirs = $second->($prim, $kind, { %$fields });
    my $ours   = $answer->($kind, $fields);
    $met->{"$kind $theirs->{want}"}++ if $met;
    push @$parts, map { "$kind: $_ (" . join(' ', map { "$_=$fields->{$_}" } sort keys %$fields) . ')' }
        $differences->($theirs, $ours);
    return $theirs;
}

# ---- what the engine calls its refusals ----------------------------------- #

{
    my %message = Picture::Lock::_errors();
    is(scalar keys %message, Picture::Lock::_error_count(), 'every error the engine has is named');
    my %said;
    $said{$_}++ for values %message;
    is_deeply([ grep { $said{$_} > 1 } sort keys %said ], [], 'and no two of them say the same thing');
    is($message{PICLOCK_E_UNLOCK}, 'cannot unlock', 'a wrong secret is two words');
    is($message{PICLOCK_E_FORMAT}, 'not made by Picture::Lock', 'what is not a header is called that');
    is($message{PICLOCK_E_VERSION}, 'made by a later version of Picture::Lock', 'a later version is called that');
    is($message{PICLOCK_E_COST}, 'asks for more memory, passes or lanes than is allowed here', 'and so is a cost outside the limits');
    is_deeply([ Picture::Lock::_container_limits() ], [ 8192, 4194304, 1, 64, 1, 16, 16 ],
        'a locked file may ask for 8 MiB to 4 GiB, 1 to 64 passes, 1 to 16 lanes, and sixteen cells along its picture');
    is_deeply([ Picture::Lock::_container_cost() ], [ 262144, 3, 1 ], 'and asks for 256 MiB, 3 passes and 1 lane unless told');
    is_deeply([ grep { Picture::Lock::_radius_fits($_) } 0 .. 30000 ], \@rungs, 'eleven radii have a cell whose side is a power of 3');
}

# ---- the vectors ----------------------------------------------------------- #

{
    my @vectors = $engine->{read_file}->('t/data/keys.txt');
    my (%kinds, %rules, @unknown, @file, @wrong);
    for my $vector (@vectors) {
        my ($name, $kind, $fields) = @{$vector}{qw(name kind fields)};
        $kinds{$kind}++;
        $rules{ $fields->{want} }++;
        if (!$engine->{knows}->($kind) || $kind !~ /\A(?:header-|stream-key\z)/) {
            push @unknown, "$name is a $kind";
            next;
        }
        my $theirs = $second->($prim, $kind, inputs($fields));
        my %keys = map { $_ => 1 } grep { /\Awant/ } keys %$fields, keys %$theirs;
        push @file, map { "$name: $_ is " . ($fields->{$_} // 'not there') . ' and the reference has ' . ($theirs->{$_} // 'none') }
            grep { ($fields->{$_} // "\0") ne ($theirs->{$_} // "\0") } sort keys %keys;
        push @wrong, map { "$name: $_" } $differences->($fields, $answer->($kind, $fields));
    }
    is_deeply(\@unknown, [], 'every line of t/data/keys.txt is of a kind this test knows');
    cmp_ok($kinds{'header-build'} || 0, '>=', 30, 'the vectors for building a header are there');
    cmp_ok($kinds{'header-read'} || 0, '>=', 20, 'and for reading one');
    cmp_ok($kinds{'header-open'} || 0, '>=', 30, 'and for opening one');
    cmp_ok($kinds{'header-rekey'} || 0, '>=', 10, 'and for a rekey');
    is_deeply([ grep { !$rules{$_} } qw(ok F1 F2 F3 F4 F5 F6 B0 B1 O0 O2 O3 O5 K1) ], [],
        'every refusal that can be written down has a vector');
    is_deeply(\@file, [], 'the reference, on the engine\'s hash, seal and key derivation, gives every line of the file');
    is_deeply(\@wrong, [], 'and so does the engine: every header, every key and every refusal');
}

# ---- headers nobody chose -------------------------------------------------- #

{
    my (@parts, %met);
    for my $round (1 .. 120) {
        my ($w, $h) = (16 + roll(4000), 16 + roll(3000));
        my $longer = $w > $h ? $w : $h;
        my @fit = grep { (2 * $_ + 1) * 16 <= $longer } @rungs;
        my $r = roll(12) ? $fit[ roll(scalar @fit) ] : $rungs[ roll(11) ] + roll(2);
        my $n = roll(10) ? 4 + roll(13) : (3, 17)[ roll(2) ];
        my @clicks = map { [ roll($w + (roll(60) ? 0 : 2)), roll($h) ] } 1 .. $n;
        my $pass = roll(3) ? 'none' : hexed(rolled(roll(8) ? 1 + roll(40) : (0, 1024, 1025)[ roll(3) ]));
        my %secret = (image_hash => hexed(rolled(64)), clicks => unpairs(\@clicks), passphrase => $pass);
        my %build = (%secret, r => $r, w => $w, h => $h,
            m => 8 + roll(60), t => 1 + roll(3), p => 1 + roll(2), limits => $small,
            salt => hexed(rolled(16)), nonce => hexed(rolled(24)), prefix => hexed(rolled(19)), master => hexed(rolled(32)));
        my $built = held('header-build', \%build, \@parts, \%met);
        next unless $built->{want} eq 'ok';
        my $header = pack 'H*', $built->{want_header};
        my %open = (header => $built->{want_header}, %secret, longer => $longer, limits => $small);

        held('header-open', \%open, \@parts, \%met);
        my $side = 2 * $r + 1;
        held('header-open', { %open, longer => $side * 16 }, \@parts, \%met);
        held('header-open', { %open, longer => $side * 16 - 1 }, \@parts, \%met) if $side > 1;
        my @near = map { [ $_->[0] + (roll(2) ? $r : -$r), $_->[1] + (roll(2) ? $r : -$r) ] } @clicks;
        held('header-open', { %open, clicks => unpairs(\@near) }, \@parts, \%met);
        my @far = map { [ @$_ ] } @clicks;
        $far[ roll($n) ][ roll(2) ] += (roll(2) ? 1 : -1) * ($r + 1);
        held('header-open', { %open, clicks => unpairs(\@far) }, \@parts, \%met);
        held('header-open', { %open, clicks => unpairs([ reverse @clicks ]) }, \@parts, \%met);
        held('header-open', { %open, clicks => unpairs([ @clicks[ 1 .. $#clicks ] ]) }, \@parts, \%met);
        held('header-open', { %open, image_hash => hexed(rolled(64)) }, \@parts, \%met);
        held('header-open', { %open, passphrase => $pass eq 'none' ? '70' : 'none' }, \@parts, \%met);
        held('header-open', { %open, limits => '8,' . ($build{m} - 1 < 8 ? 8 : $build{m} - 1) . ',1,3,1,2,16' }, \@parts, \%met);
        held('header-open', { %open, longer => (0, 16777217)[ roll(2) ] }, \@parts, \%met);
        held('header-read', { header => $built->{want_header}, limits => $small }, \@parts, \%met);
        held('header-read', { header => $built->{want_header}, limits => '8192,4194304,1,64,1,16,16' }, \@parts, \%met);

        # One bit of it changed, as an accident would and as someone who meant
        # it would. Then cut short.
        for my $try (1 .. 6) {
            my $changed = $header;
            my $at = roll(299);
            vec($changed, 8 * $at + roll(8), 1) ^= 1;
            held('header-open', { %open, header => hexed($changed) }, \@parts, \%met) if $try == 1;
            $changed = mended($changed);
            held('header-read', { header => hexed($changed), limits => $small }, \@parts, \%met);
            held('header-open', { %open, header => hexed($changed) }, \@parts, \%met);
        }
        held('header-read', { header => hexed(substr $header, 0, roll(308)), limits => $small }, \@parts, \%met);

        # A rekey: the same clicks given again within the radius, then other
        # things changed one at a time.
        my %rekey = (%open, new_image_hash => $secret{image_hash}, new_clicks => unpairs(\@near),
            new_passphrase => roll(2) ? 'none' : hexed(rolled(1 + roll(20))),
            new_r => $r, new_w => $w, new_h => $h, new_m => 8 + roll(57), new_t => 1 + roll(3), new_p => 1,
            new_salt => hexed(rolled(16)), new_nonce => hexed(rolled(24)));
        my $again = held('header-rekey', \%rekey, \@parts, \%met);
        if ($again->{want} eq 'ok') {
            held('header-open', { header => $again->{want_header}, image_hash => $secret{image_hash}, clicks => $secret{clicks},
                passphrase => $rekey{new_passphrase}, longer => $longer, limits => $small }, \@parts, \%met);
        }
        held('header-rekey', { %rekey, new_w => 16 + roll($w), new_h => 16 + roll($h) }, \@parts, \%met);
        held('header-rekey', { %rekey, new_r => $fit[ roll(scalar @fit) ] }, \@parts, \%met);
        held('header-rekey', { %rekey, new_clicks => unpairs(\@far) }, \@parts, \%met);
        held('header-rekey', { %rekey, clicks => unpairs(\@far), new_r => 2 }, \@parts, \%met);
        held('header-rekey', { %rekey, clicks => unpairs(\@far) }, \@parts, \%met);
        held('header-rekey', { %rekey, image_hash => hexed(rolled(64)) }, \@parts, \%met);
        held('header-rekey', { %rekey, new_m => 70 }, \@parts, \%met);
    }
    is_deeply([ @parts[ 0 .. ($#parts > 9 ? 9 : $#parts) ] ], [],
        'the reference and the engine agree on ' . eval { my $all = 0; $all += $_ for values %met; $all } . ' calls nobody chose');
    for my $outcome ('header-build ok', 'header-build B0', 'header-build B1', 'header-open ok', 'header-open O5',
            'header-open O2', 'header-open O3', 'header-open O0', 'header-open F3', 'header-open F5', 'header-open F6',
            'header-read ok', 'header-read F1', 'header-read F3', 'header-read F5', 'header-rekey ok', 'header-rekey O5',
            'header-rekey B0', 'header-rekey K1') {
        ok($met{$outcome}, "and $outcome was met among them" . ($met{$outcome} ? ", $met{$outcome} times" : ''));
    }
}

# ---- the worked example ---------------------------------------------------- #

# The example of Picture::Lock::Format. Its hash, its click bytes, its unlock
# key, the two keys made from that, its key check, the check at its end and
# the key for the contents were each worked out a second time with another
# library's BLAKE2b and another program's Argon2id, and came out the same.
{
    my $hash = $prim->{blake2b}->(message => 'the picture', bytes => 64, personal => 'piclock image');
    is(unpack('H*', $hash),
        '1880d77a7f8747cc63346a722d7fdd9521c3bdd39dff049e64385db2dffceaf2'
      . '883ff898e11b4b03a7e6dcab8db8603114ba77cb737a0dda094aa78ab2b915da',
        'the hash of a picture is BLAKE2b of its bytes, under a personalisation of its own');
    my @clicks = ([412, 96], [1310, 540], [88, 901], [960, 333], [1702, 77]);
    my %seed = (salt => pack('C*', 0x00 .. 0x0f), nonce => pack('C*', 0x10 .. 0x27),
        prefix => pack('C*', 0x30 .. 0x42), master => pack('C*', 0x80 .. 0x9f));
    my %cost = (memory => 8192, passes => 1, lanes => 1);
    my $header = Picture::Lock::_header_build(image_hash => $hash, clicks => \@clicks, radius => 13,
        width => 1920, height => 1080, %cost, %seed);
    is(unpack('H*', $header),
        '5049434c4f434b01000000000020000001000000010000000d00000005000000'
      . '000102030405060708090a0b0c0d0e0f1500000002000000010000000e000000'
      . '150000001800000002000000170000000f0000000a0000000000000000000000'
      . '0000000000000000000000000000000000000000000000000000000000000000'
      . '0000000000000000000000000000000000000000000000000000000000000000'
      . '00000000000000000000000000000000303132333435363738393a3b3c3d3e3f'
      . '404142101112131415161718191a1b1c1d1e1f2021222324252627f987188646'
      . '48637f2842a1a1c3e3497ca84014fa3a99a08a40ad9e2e278711044d81f9a8f2'
      . 'b94c8093e8d98fb9d160643c839cded83316ef07f384714050547f3f73403440'
      . 'c3607c4e215f01f42b2c69c6d8354ee82bb89e',
        'the header of the worked example, all 307 bytes of it');
    my ($offsets, $encoded) = Picture::Lock::_clicks_enrol(\@clicks, 16777216, 16777216, 13);
    is(unpairs($offsets), '21,2 1,14 21,24 2,23 15,10', 'its offsets are those of the clicks at a radius of 13');
    is(unpack('H*', $encoded),
        '010000000d000000000000010000000105000000'
      . '8f01000053000000110500000f0200004b000000'
      . '78030000b3030000400100009906000040000000',
        'its click bytes are worked on the largest picture there is, so that no key holds the size');
    my $unlock = Picture::Lock::_unlock_key(purpose => 'container', encoded => $encoded, image_hash => $hash, salt => $seed{salt}, %cost);
    is(unpack('H*', $unlock), '921095286bbfbd3b48db4e39b997aab2b348f0d33d4be4c48a1755ea0a7924ce', 'its unlock key');
    my $wrap = $prim->{blake2b}->(bytes => 32, key => $unlock, personal => 'piclock wrap');
    is(unpack('H*', $wrap), '00ede71f64e8710dc93d31100d673deb8054490fc5984dca54ce51e415210d10', 'the key that seals the master key');
    is(unpack('H*', substr $header, 219, 32), 'f98718864648637f2842a1a1c3e3497ca84014fa3a99a08a40ad9e2e27871104', 'its key check');
    is(substr($header, 219, 32), $prim->{blake2b}->(message => substr($header, 0, 219), bytes => 32, key => $unlock, personal => 'piclock check'),
        'which is BLAKE2b under the unlock key over the 219 bytes before it');
    is(substr($header, 251, 48), Crypt::Symmetric::Primitives::seal($wrap, $seed{nonce}, $seed{master}, substr $header, 0, 251),
        'the master key is sealed under the other key, with the 251 bytes before it bound in');
    is(substr($header, 299, 8), $prim->{blake2b}->(message => substr($header, 0, 299), bytes => 8, personal => 'piclock header'),
        'and the last eight bytes are a check that anyone can work out');
    is(unpack('H*', Picture::Lock::_stream_key($seed{master})), 'a5ad35c6df44a1f0f03875f26bf014ccfb6a45f472803efe92a998bd786dc339',
        'the key for the contents comes from the master key alone');
    my %with = (image_hash => $hash, longer => 1920);
    is_deeply([ Picture::Lock::_header_open($header, %with, clicks => \@clicks) ], [ @seed{qw(master prefix)} ],
        'the picture and the clicks open it, to the master key and the stream prefix');
    is((Picture::Lock::_header_open($header, %with, clicks => [ map { [ $_->[0] + 13, $_->[1] - 13 ] } @clicks ]))[0], $seed{master},
        'and so do clicks 13 pixels off on both axes');
    like(scalar(eval { Picture::Lock::_header_open($header, %with, clicks => [ [ 412, 110 ], @clicks[ 1 .. 4 ] ]); 1 } ? 'opened' : $@),
        qr/\Acannot unlock at /, 'one click 14 pixels off cannot unlock it');
}

# ---- a new header ---------------------------------------------------------- #

my @clicks = ([412, 96], [1310, 540], [88, 901], [960, 333], [1702, 77]);
my $hash   = $prim->{blake2b}->(message => 'the picture', bytes => 64, personal => 'piclock image');
my %made   = (image_hash => $hash, clicks => \@clicks, radius => 13, width => 1920, height => 1080,
    memory => 16, passes => 1, lanes => 1, limits => \@small);
my %opened = (image_hash => $hash, clicks => \@clicks, longer => 1920, limits => \@small);

{
    my $script = join '', map { chr(($_ * 7 + 3) % 256) } 0 .. 199;
    Picture::Lock::_random_script($script);
    my ($header, $master) = Picture::Lock::_header_make(%made);
    my $left = Picture::Lock::_random_script_left();
    Picture::Lock::_random_fails(0);
    is($left, 200 - 91, 'a new header draws 91 random bytes');
    is($header, Picture::Lock::_header_build(%made, salt => substr($script, 0, 16), nonce => substr($script, 16, 24),
            prefix => substr($script, 40, 19), master => substr($script, 59, 32)),
        'the salt, then the nonce, then the stream prefix, then the master key');
    is($master, substr($script, 59, 32), 'and hands back the master key it drew');

    my ($first, $first_key)   = Picture::Lock::_header_make(%made);
    my ($other, $other_key)   = Picture::Lock::_header_make(%made);
    is(length $first, 307, 'a header is 307 bytes');
    is(substr($first, 0, 32), substr($other, 0, 32), 'two headers from one picture and clicks share the cost, the radius and the number of clicks');
    is(substr($first, 48, 128), substr($other, 48, 128), 'and the offsets');
    my @apart = grep { substr($first, $_->[0], $_->[1]) eq substr($other, $_->[0], $_->[1]) }
        [ 32, 16 ], [ 176, 19 ], [ 195, 24 ], [ 219, 32 ], [ 251, 32 ], [ 283, 16 ], [ 299, 8 ];
    is_deeply(\@apart, [], 'and nothing else: not the salt, the prefix, the nonce, the key check, the sealed key, its tag or the check at the end');
    isnt($first_key, $other_key, 'each has a master key of its own');
    is((Picture::Lock::_header_open($first, %opened))[0], $first_key, 'which the picture and clicks open it to');
    is((Picture::Lock::_header_open($other, %opened))[0], $other_key, 'each to its own');

    Picture::Lock::_random_fails(1);
    my $lived = eval { Picture::Lock::_header_make(%made); 1 };
    my $said = $@;
    my $refused = eval { Picture::Lock::_header_make(%made, radius => 19); 1 } ? 'made' : $@;
    Picture::Lock::_random_fails(0);
    ok(!$lived && $said =~ /\Athe system gave no random bytes at /, 'with no random bytes there is no header');
    like($refused, qr/\Ainvalid argument at /, 'and what can be refused without them is refused first');
}

# ---- what a refusal costs -------------------------------------------------- #

{
    my $header = Picture::Lock::_header_build(%made, salt => 's' x 16, nonce => 'n' x 24, prefix => 'p' x 19, master => 'M' x 32);
    my %tight = (%opened, limits => [ 8, 15, 1, 3, 1, 2, 16 ]);
    Crypt::Symmetric::Primitives::_allocator_hook(-1);
    my @said = map { eval { Picture::Lock::_header_open(@$_); 1 } ? 'opened' : $@ }
        [ $header, %tight ],
        [ $header, %opened, clicks => [ @clicks[ 0 .. 3 ] ] ],
        [ $header, %opened, passphrase => 'one' ],
        [ substr($header, 0, 306), %opened ],
        [ 'PICKLOCK' . substr($header, 8), %opened ];
    my $before = Crypt::Symmetric::Primitives::_allocator_calls();
    my @key = Picture::Lock::_header_open($header, %opened);
    my $for_real = Crypt::Symmetric::Primitives::_allocator_calls();
    my $short = eval { Picture::Lock::_header_open($header, %opened, longer => 431); 1 } ? 'opened' : $@;
    my $after = Crypt::Symmetric::Primitives::_allocator_calls();
    Crypt::Symmetric::Primitives::_allocator_restore();
    like($said[0], qr/\Aasks for more memory, passes or lanes than is allowed here at /, 'a cost outside the limits is refused as that');
    like($said[1], qr/\Anot the number of clicks this takes at /, 'and four clicks where the header says five');
    like($said[2], qr/\Aa passphrase is expected and none was given, or one was given and none is expected at /, 'and a passphrase it does not expect');
    like($said[3], qr/\Adamaged data at /, 'and a header cut short');
    like($said[4], qr/\Anot made by Picture::Lock at /, 'and what is not a header');
    is($before, 0, 'all of them with nothing allocated');
    is($for_real, 1, 'where opening it for real allocates once');
    is($key[0], 'M' x 32, 'and gives the master key');
    like($short, qr/\Acannot unlock at /, 'cells too wide for the picture offered cannot be unlocked');
    is($after, 2, 'and are refused only after the whole derivation, as a wrong click is');

    Crypt::Symmetric::Primitives::_allocator_hook(0);
    my $none = eval { Picture::Lock::_header_open($header, %opened); 1 } ? 'opened' : $@;
    my $live = Crypt::Symmetric::Primitives::_allocator_live();
    Crypt::Symmetric::Primitives::_allocator_restore();
    like($none, qr/\A16 KiB of memory is needed and could not be had at /, 'memory that cannot be had is named by its amount');
    is($live, 0, 'and nothing is left allocated');

    my @wrong = (
        [ [ $header, %opened, clicks => [ map { [ $_->[0], $_->[1] + 14 ] } @clicks ] ], 'every click 14 pixels off' ],
        [ [ $header, %opened, clicks => [ reverse @clicks ] ], 'the clicks backwards' ],
        [ [ $header, %opened, image_hash => $prim->{blake2b}->(message => 'the picture', bytes => 64) ], 'the plain hash of the picture, as any tool prints it' ],
        [ [ $header, %opened, clicks => [ [ -1, 96 ], @clicks[ 1 .. 4 ] ] ], 'a click off the picture' ],
    );
    for my $case (@wrong) {
        my $got = eval { Picture::Lock::_header_open(@{ $case->[0] }); 1 } ? 'opened' : $@;
        like($got, qr/\Acannot unlock at /, "$case->[1]: cannot unlock");
    }
    is((Picture::Lock::_header_open($header, %opened, clicks => [ map { [ $_->[0] - 13, $_->[1] + 13 ] } @clicks ]))[0], 'M' x 32,
        'every click 13 pixels off on both axes opens it');
}

# ---- what the doors take --------------------------------------------------- #

{
    my $header = Picture::Lock::_header_build(%made, salt => 's' x 16, nonce => 'n' x 24, prefix => 'p' x 19, master => 'M' x 32);
    my @refused = (
        [ sub { Picture::Lock::_header_open($header, %opened, image_hash => 'x' x 63) }, qr/\A_header_open: image_hash is 64 bytes at / ],
        [ sub { Picture::Lock::_header_open($header, %opened, passphrase => '') }, qr/\A_header_open: a passphrase is 1 to 1024 bytes at / ],
        [ sub { Picture::Lock::_header_open($header, %opened, passphrase => 'x' x 1025) }, qr/\A_header_open: a passphrase is 1 to 1024 bytes at / ],
        [ sub { Picture::Lock::_header_open($header, %opened, clicks => '412,96') }, qr/\A_header_open: clicks are an array of \[x, y\] pairs at / ],
        [ sub { Picture::Lock::_header_open($header, %opened, clicks => [ [ 1.5, 2 ], @clicks[ 1 .. 4 ] ]) }, qr/\A_header_open: a click is two whole numbers at / ],
        [ sub { Picture::Lock::_header_open($header, %opened, longer => 'long') }, qr/\A_header_open: longer is a whole number at / ],
        [ sub { Picture::Lock::_header_open($header, image_hash => $hash, clicks => \@clicks, limits => \@small) }, qr/\A_header_open needs longer at / ],
        [ sub { Picture::Lock::_header_open($header, %opened, limits => [ 8, 64, 1, 3, 1, 2 ]) }, qr/\A_header_open: limits are seven numbers/ ],
        [ sub { Picture::Lock::_header_open($header, %opened, picture => 1) }, qr/\A_header_open does not know 'picture' at / ],
        [ sub { Picture::Lock::_header_build(%made, salt => 's' x 15, nonce => 'n' x 24, prefix => 'p' x 19, master => 'M' x 32) },
            qr/\A_header_build: _header_build takes a salt of 16 bytes, a nonce of 24, a prefix of 19 and a master of 32 at / ],
        [ sub { Picture::Lock::_header_build(%made, radius => 13.5, salt => 's' x 16, nonce => 'n' x 24, prefix => 'p' x 19, master => 'M' x 32) },
            qr/\A_header_build: radius is a whole number at / ],
        [ sub { Picture::Lock::_stream_key('M' x 31) }, qr/\A_stream_key: the master key is 32 bytes at / ],
    );
    for my $case (@refused) {
        my $got = eval { $case->[0]->(); 1 } ? 'answered' : $@;
        like($got, $case->[1], 'a door says what it takes: ' . ($got =~ /\A(.*?) at /s ? $1 : $got));
    }
    my %said = Picture::Lock::_header_read($header, limits => \@small);
    is_deeply(\%said, { passphrase => 0, affordable => 1, memory => 16, passes => 1, lanes => 1, radius => 13, count => 5, prefix => 'p' x 19 },
        'what a header says in the clear is read without the picture or the clicks');
    is({ Picture::Lock::_header_read($header) }->{affordable}, 0, 'and a cost outside the limits is said to be that, where opening would refuse');
    isnt(Picture::Lock::_unlock_key(purpose => 'container', encoded => "\1" . "\0" x 59, image_hash => $hash, salt => 's' x 16, memory => 16, passes => 1, lanes => 1),
         Picture::Lock::_unlock_key(purpose => 'password', encoded => "\1" . "\0" x 59, image_hash => $hash, salt => 's' x 16, memory => 16, passes => 1, lanes => 1),
        'the key that opens a file is not the key of a login, for the same picture, clicks, salt and cost');
}

done_testing;
