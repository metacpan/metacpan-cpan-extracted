#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use File::Temp ();
use Picture::Lock;
use Crypt::Symmetric::Primitives;

# The engine, asked in the words of a vector file.
my $engine = do './t/vector-engine.pl'
    or die 'cannot load t/vector-engine.pl: ' . ($@ || $!);
# A second reading of the stored string, in Perl, written from the contract
# and not from the code under test. It is handed the engine's key derivation
# and nothing else of it.
my $reference = do './t/password-reference.pl'
    or die 'cannot load t/password-reference.pl: ' . ($@ || $!);
my ($answer, $differences, $prim) = @{$engine}{qw(answer differences primitives)};
my $second = $reference->{answer};

my $small = '8,64,1,3,1,2,16';
my @small = (8, 64, 1, 3, 1, 2, 16);
my @rungs = (0, 1, 4, 13, 40, 121, 364, 1093, 3280, 9841, 29524);

sub hexed   { length $_[0] ? unpack('H*', $_[0]) : '-' }
sub unpairs { @{ $_[0] } ? join(' ', map { "$_->[0],$_->[1]" } @{ $_[0] }) : '-' }
sub inputs  { my ($fields) = @_; return { map { $_ => $fields->{$_} } grep { !/\Awant/ } keys %$fields } }
sub said    { my ($code) = @_; return eval { $code->(); 1 } ? 'answered' : $@ }

# The same numbers on a 32 bit perl as on a 64 bit one.
my $state = 23;
sub roll {
    my ($below) = @_;
    use integer;
    $state = ($state * 1103515245 + 12345) & 0x7fffffff;
    return ($state >> 8) % $below;
}
sub rolled { join '', map { chr roll(256) } 1 .. $_[0] }

# What the reference and the engine each say of one call, and where they part.
sub held {
    my ($kind, $fields, $parts, $met) = @_;
    my $theirs = $second->({ argon2id => $prim->{argon2id} }, $kind, { %$fields });
    my $ours   = $answer->($kind, $fields);
    $met->{"$kind $theirs->{want}"}++ if $met;
    push @$parts, map { "$kind: $_ (" . join(' ', map { "$_=$fields->{$_}" } sort keys %$fields) . ')' }
        $differences->($theirs, $ours);
    return $theirs;
}

# ---- what a password may ask ---------------------------------------------- #

is_deeply([ Picture::Lock::_password_limits() ], [ 1024, 1048576, 1, 16, 1, 4, 16 ],
    'a password may ask for 1 MiB to 1 GiB, 1 to 16 passes, 1 to 4 lanes, and sixteen cells along its picture');
is_deeply([ Picture::Lock::_password_cost() ], [ 65536, 3, 1 ], 'and asks for 64 MiB, 3 passes and 1 lane');
is_deeply([ $Picture::Lock::PASSWORD_MEMORY, $Picture::Lock::PASSWORD_PASSES, $Picture::Lock::PASSWORD_LANES ], [ 65536, 3, 1 ],
    'which is what the three package variables start as');

# ---- the vectors ----------------------------------------------------------- #

{
    my @vectors = $engine->{read_file}->('t/data/password.txt');
    my (%kinds, %rules, @unknown, @file, @wrong);
    for my $vector (@vectors) {
        my ($name, $kind, $fields) = @{$vector}{qw(name kind fields)};
        $kinds{$kind}++;
        $rules{ $fields->{want} }++;
        if (!$engine->{knows}->($kind) || $kind !~ /\A(?:password-|clicks-text\z|base64)/) {
            push @unknown, "$name is a $kind";
            next;
        }
        my $theirs = $second->({ argon2id => $prim->{argon2id} }, $kind, inputs($fields));
        my %keys = map { $_ => 1 } grep { /\Awant/ } keys %$fields, keys %$theirs;
        push @file, map { "$name: $_ is " . ($fields->{$_} // 'not there') . ' and the reference has ' . ($theirs->{$_} // 'none') }
            grep { ($fields->{$_} // "\0") ne ($theirs->{$_} // "\0") } sort keys %keys;
        push @wrong, map { "$name: $_" } $differences->($fields, $answer->($kind, $fields));
    }
    is_deeply(\@unknown, [], 'every line of t/data/password.txt is of a kind this test knows');
    cmp_ok($kinds{'password-build'} || 0, '>=', 15, 'the vectors for making a stored string are there');
    cmp_ok($kinds{'password-read'} || 0, '>=', 60, 'and for reading one');
    cmp_ok($kinds{'password-validate'} || 0, '>=', 25, 'and for validating');
    cmp_ok($kinds{'password-rehash'} || 0, '>=', 8, 'and for a rehash');
    cmp_ok($kinds{'clicks-text'} || 0, '>=', 15, 'and for clicks as text');
    is_deeply([ grep { !$rules{$_} } qw(ok S1 S2 S3 S4 G0 G1 V0 V3 R0 T0 D0) ], [],
        'every refusal that can be written down has a vector');
    is_deeply(\@file, [], 'the reference, on the engine\'s key derivation, gives every line of the file');
    is_deeply(\@wrong, [], 'and so does the engine: every string, every tag and every refusal');
}

# ---- strings nobody chose -------------------------------------------------- #

{
    my @swap = ('0' .. '9', 'A', 'a', 'z', '-', '_', '$', ',', '=', '+', '/', ' ', "\0", "\xff", 'v', 'm', 'n');
    my (@parts, %met);
    for my $round (1 .. 120) {
        my ($w, $h) = (16 + roll(4000), 16 + roll(3000));
        my $longer = $w > $h ? $w : $h;
        my @fit = grep { (2 * $_ + 1) * 16 <= $longer } @rungs;
        my $r = roll(12) ? $fit[ roll(scalar @fit) ] : $rungs[ roll(11) ] + roll(2);
        my $n = roll(10) ? 4 + roll(13) : (3, 17)[ roll(2) ];
        my @clicks = map { [ roll($w + (roll(60) ? 0 : 2)), roll($h) ] } 1 .. $n;
        my %secret = (image_hash => hexed(rolled(64)), clicks => unpairs(\@clicks));
        my %build = (%secret, r => $r, w => $w, h => $h, m => 8 + roll(60), t => 1 + roll(3), p => 1 + roll(2),
            limits => $small, salt => hexed(rolled(16)));
        my $built = held('password-build', \%build, \@parts, \%met);
        next unless $built->{want} eq 'ok';
        my $stored = $built->{want_stored};
        my %check = (stored => $stored, %secret, longer => $longer, limits => $small);
        my %other = (%secret, longer => $longer, limits => $small);
        my $side = 2 * $r + 1;

        held('password-validate', \%check, \@parts, \%met);
        held('password-validate', { %check, longer => $side * 16 }, \@parts, \%met);
        held('password-validate', { %check, longer => $side * 16 - 1 }, \@parts, \%met) if $side > 1;
        my @near = map { [ $_->[0] + (roll(2) ? $r : -$r), $_->[1] + (roll(2) ? $r : -$r) ] } @clicks;
        held('password-validate', { %check, clicks => unpairs(\@near) }, \@parts, \%met);
        my @far = map { [ @$_ ] } @clicks;
        $far[ roll($n) ][ roll(2) ] += (roll(2) ? 1 : -1) * ($r + 1);
        held('password-validate', { %check, clicks => unpairs(\@far) }, \@parts, \%met);
        held('password-validate', { %check, clicks => unpairs([ reverse @clicks ]) }, \@parts, \%met);
        held('password-validate', { %check, clicks => unpairs([ @clicks[ 0 .. roll($n) - 1 ] ]) }, \@parts, \%met);
        held('password-validate', { %check, clicks => unpairs([ @clicks, map { [ roll($w), roll($h) ] } 0 .. roll(3) ]) }, \@parts, \%met);
        held('password-validate', { %check, image_hash => hexed(rolled(64)) }, \@parts, \%met);
        held('password-validate', { %check, longer => (0, 16777217)[ roll(2) ] }, \@parts, \%met);
        held('password-validate', { %check, limits => '8,' . ($build{m} - 1 < 8 ? 8 : $build{m} - 1) . ',1,3,1,2,16' }, \@parts, \%met);
        held('password-read', { stored => $stored, limits => $small }, \@parts, \%met);
        held('password-read', { stored => $stored, limits => '1024,1048576,1,16,1,4,16' }, \@parts, \%met);
        held('password-stale', { stored => $stored, m => 8 + roll(60), t => 1 + roll(3), limits => $small }, \@parts, \%met);

        # One character of it made another, then two, then the string cut and
        # lengthened.
        for my $try (1 .. 12) {
            my $changed = $stored;
            substr($changed, roll(length $changed), 1) = $swap[ roll(scalar @swap) ] for 1 .. 1 + ($try > 8);
            held('password-read', { stored_hex => hexed($changed), limits => $small }, \@parts, \%met);
            held('password-validate', { %other, stored_hex => hexed($changed) }, \@parts, \%met) if $try < 4;
        }
        held('password-read', { stored_hex => hexed(substr $stored, 0, roll(length $stored)), limits => $small }, \@parts, \%met);
        held('password-read', { stored_hex => hexed($stored . $swap[ roll(scalar @swap) ]), limits => $small }, \@parts, \%met);

        # A rehash from clicks at the edge of what is accepted.
        my %again = (%check, clicks => unpairs(\@near), m => 8 + roll(57), t => 1 + roll(3), p => 1, salt => hexed(rolled(16)));
        my $made = held('password-rehash', \%again, \@parts, \%met);
        held('password-validate', { %check, stored => $made->{want_stored} }, \@parts, \%met) if $made->{want} eq 'ok';
        held('password-rehash', { %again, clicks => unpairs(\@far) }, \@parts, \%met);
        held('password-rehash', { %again, m => 70 }, \@parts, \%met);
    }

    # Clicks as text, from the pieces a form could send.
    my @piece = ('0', '1', '7', '12', '00', '99999999', '123456789', ',', ',', ' ', ' ', '  ', '-', '+', '.', "\n", "\t", 'x', '');
    for my $round (1 .. 3000) {
        my $spelt = join '', map { $piece[ roll(scalar @piece) ] } 0 .. roll(12);
        $spelt = join ' ', map { roll(2000) . ',' . roll(2000) } 0 .. roll(20) unless roll(4);
        held('clicks-text', { text_hex => hexed($spelt) }, \@parts, \%met);
    }
    # Every length from nothing to 130 bytes, there and back.
    for my $length (0 .. 130) {
        my $bytes = rolled($length);
        my $spelt = held('base64', { bytes => hexed($bytes) }, \@parts, \%met);
        my $text = defined $spelt->{want_text_hex} ? ($spelt->{want_text_hex} eq '-' ? '' : pack 'H*', $spelt->{want_text_hex}) : $spelt->{want_text};
        held('base64-decode', { text_hex => hexed($text), length => $length }, \@parts, \%met);
        next unless $length;
        my $changed = $text;
        substr($changed, roll(length $changed), 1) = ('A', '_', '=', '+', 'B')[ roll(5) ];
        held('base64-decode', { text_hex => hexed($changed), length => $length }, \@parts, \%met);
        held('base64-decode', { text_hex => hexed($text), length => $length + 1 }, \@parts, \%met);
    }
    is_deeply([ @parts[ 0 .. ($#parts > 9 ? 9 : $#parts) ] ], [],
        'the reference and the engine agree on ' . eval { my $all = 0; $all += $_ for values %met; $all } . ' calls nobody chose');
    for my $outcome ('password-build ok', 'password-build G0', 'password-build G1', 'password-validate ok', 'password-validate V3',
            'password-validate V0', 'password-validate S3', 'password-validate S4', 'password-read ok', 'password-read S1',
            'password-read S3', 'password-read S4', 'password-stale 1', 'password-stale 0', 'password-rehash ok',
            'password-rehash V3', 'password-rehash R0', 'clicks-text ok', 'clicks-text T0', 'base64-decode ok', 'base64-decode refused') {
        ok($met{$outcome}, "and $outcome was met among them" . ($met{$outcome} ? ", $met{$outcome} times" : ''));
    }
}

# ---- the functions an application calls ------------------------------------ #

# A test suite makes a password cheap. An application leaves these alone.
$Picture::Lock::PASSWORD_MEMORY = 1024;
$Picture::Lock::PASSWORD_PASSES = 1;

my $dir = File::Temp::tempdir(CLEANUP => 1);
my $png = "\x89PNG\r\n\x1a\n" . pack('N a4 N N', 13, 'IHDR', 1920, 1080) . 'and the rest';
{
    open my $out, '>:raw', "$dir/a.png" or die "cannot write $dir/a.png: $!";
    print {$out} $png;
    close $out;
}
my @clicks = ([412, 96], [1310, 540], [88, 901], [960, 333], [1702, 77]);
my $text   = '412,96 1310,540 88,901 960,333 1702,77';

my %picture = Picture::Lock::picture(image_bytes => $png);
is_deeply([ sort keys %picture ], [qw(format height image_hash orientation width)], 'a picture is its hash, its size, its format and which way up it is');
is_deeply([ @picture{qw(width height format orientation)} ], [ 1920, 1080, 'png', 0 ], 'the size is the one its own header gives');
is($picture{image_hash}, $prim->{blake2b}->(message => $png, bytes => 64, personal => 'piclock image'),
    'and the hash is BLAKE2b of its bytes, 64 bytes long, under a personalisation of its own');
is_deeply({ Picture::Lock::picture(image => "$dir/a.png") }, \%picture, 'a picture named by its path is the same picture');
my %plain = Picture::Lock::picture(image_bytes => 'not a picture at all');
is_deeply([ @plain{qw(width height format)} ], [ 0, 0, 'unknown' ], 'bytes that are no picture still have a hash, and no size');
like(said(sub { Picture::Lock::picture() }), qr/\Apicture takes one of image and image_bytes at /, 'picture needs a picture');
like(said(sub { Picture::Lock::picture(image => "$dir/a.png", image_bytes => $png) }), qr/\Apicture takes one of image and image_bytes at /, 'and one only');
like(said(sub { Picture::Lock::picture(image => "$dir/none.png") }), qr/\Acannot read \Q$dir\E\/none\.png: /, 'a file that is not there is said to be that');

my $stored = Picture::Lock::generate_password(image_bytes => $png, clicks => \@clicks);
like($stored, qr/\A\$piclock\$v=1\$m=1024,t=1,p=1,r=13,n=5\$[A-Za-z0-9_-]{22}\$[A-Za-z0-9_-]{54}\$[A-Za-z0-9_-]{43}\z/,
    'a stored string: the cost, the radius for a picture this size, five clicks, then the salt, the offsets and the tag');
ok(!utf8::is_utf8($stored), 'it is plain ASCII');
isnt(Picture::Lock::generate_password(image_bytes => $png, clicks => \@clicks), $stored, 'made again it is another string, under another salt');
is_deeply({ Picture::Lock::_password_read($stored) }, { memory => 1024, passes => 1, lanes => 1, radius => 13, count => 5 }, 'what it says can be read back');

my @same = (
    [ 'the picture as its bytes and the clicks as a list', image_bytes => $png, clicks => \@clicks ],
    [ 'the clicks as text', image_bytes => $png, clicks => $text ],
    [ 'the picture as a path', image => "$dir/a.png", clicks => $text ],
    [ 'the picture as its hash and size', image_hash => $picture{image_hash}, width => 1920, height => 1080, clicks => \@clicks ],
    [ 'the bytes with their size said as well', image_bytes => $png, width => 1920, height => 1080, clicks => \@clicks ],
    [ 'every click 13 pixels off', image_bytes => $png, clicks => [ map { [ $_->[0] + 13, $_->[1] - 13 ] } @clicks ] ],
);
for my $case (@same) {
    my ($what, @args) = @$case;
    my $got = Picture::Lock::validate_password($stored, @args);
    ok(defined $got && $got eq '1', "validates: $what");
}
for my $made ([ text => $text ], [ 'a path' => undef ], [ 'the hash' => undef ]) {
    my @picture = $made->[0] eq 'a path' ? (image => "$dir/a.png")
                : $made->[0] eq 'the hash' ? (image_hash => $picture{image_hash}, width => 1920, height => 1080)
                : (image_bytes => $png);
    my $from = Picture::Lock::generate_password(@picture, clicks => $made->[1] // \@clicks);
    is(Picture::Lock::validate_password($from, image_bytes => $png, clicks => \@clicks), 1, "a string made from $made->[0] validates as any other");
}

# False, and never a croak, for all that a user could be the cause of.
my $other_png = "\x89PNG\r\n\x1a\n" . pack('N a4 N N', 13, 'IHDR', 1920, 1080) . 'and another rest';
my @false = (
    [ 'one click 14 pixels off', $stored, image_bytes => $png, clicks => [ [ 412, 110 ], @clicks[ 1 .. 4 ] ] ],
    [ 'the clicks in another order', $stored, image_bytes => $png, clicks => [ reverse @clicks ] ],
    [ 'four of the five clicks', $stored, image_bytes => $png, clicks => [ @clicks[ 0 .. 3 ] ] ],
    [ 'a click more', $stored, image_bytes => $png, clicks => [ @clicks, [ 5, 5 ] ] ],
    [ 'three clicks', $stored, image_bytes => $png, clicks => [ @clicks[ 0 .. 2 ] ] ],
    [ 'forty clicks', $stored, image_bytes => $png, clicks => [ (@clicks) x 8 ] ],
    [ 'no clicks in the list', $stored, image_bytes => $png, clicks => [] ],
    [ 'another picture of the same size', $stored, image_bytes => $other_png, clicks => \@clicks ],
    [ 'clicks that are undef', $stored, image_bytes => $png, clicks => undef ],
    [ 'no clicks at all', $stored, image_bytes => $png ],
    [ 'text with a space at its end', $stored, image_bytes => $png, clicks => "$text " ],
    [ 'text with a leading zero', $stored, image_bytes => $png, clicks => '0412,96 1310,540 88,901 960,333 1702,77' ],
    [ 'text with a minus sign', $stored, image_bytes => $png, clicks => '412,-96 1310,540 88,901 960,333 1702,77' ],
    [ 'empty text', $stored, image_bytes => $png, clicks => '' ],
    [ 'text with a number missing', $stored, image_bytes => $png, clicks => '412, 1310,540 88,901 960,333 1702,77' ],
    [ 'text with a decimal point', $stored, image_bytes => $png, clicks => '412.0,96 1310,540 88,901 960,333 1702,77' ],
    [ 'text with a number of 20 digits', $stored, image_bytes => $png, clicks => '00000000000000000412,96 1310,540 88,901 960,333 1702,77' ],
    [ 'text with a number of 9 digits', $stored, image_bytes => $png, clicks => '412,96 1310,540 88,901 960,333 123456789,77' ],
    [ 'text with two spaces', $stored, image_bytes => $png, clicks => '412,96  1310,540 88,901 960,333 1702,77' ],
    [ 'text with a line end', $stored, image_bytes => $png, clicks => "$text\n" ],
    [ 'a list that is not of pairs', $stored, image_bytes => $png, clicks => [ 412, 96, 1310, 540 ] ],
    [ 'a pair that is not numbers', $stored, image_bytes => $png, clicks => [ [ 'x', 96 ], @clicks[ 1 .. 4 ] ] ],
    [ 'a pair of fractions', $stored, image_bytes => $png, clicks => [ [ 412.5, 96 ], @clicks[ 1 .. 4 ] ] ],
    [ 'a hash for the clicks', $stored, image_bytes => $png, clicks => {} ],
    [ 'a stored value that is undef', undef, image_bytes => $png, clicks => \@clicks ],
    [ 'a stored value that is empty', '', image_bytes => $png, clicks => \@clicks ],
    [ 'a stored value that is a reference', [ $stored ], image_bytes => $png, clicks => \@clicks ],
    [ 'a stored value with a character more', "$stored ", image_bytes => $png, clicks => \@clicks ],
    [ 'a stored value cut short', substr($stored, 0, -1), image_bytes => $png, clicks => \@clicks ],
    [ 'a stored value of a later version', '$piclock$v=2' . substr($stored, 12), image_bytes => $png, clicks => \@clicks ],
    [ 'a stored value that asks for too little', '$piclock$v=1$m=1023' . substr($stored, 19), image_bytes => $png, clicks => \@clicks ],
    [ 'the hash of a text password', '$argon2id$v=19$m=65536,t=3,p=1$c29tZXNhbHQ$RdescudvJCsgt3ub+b+dWRWJTmaaJObG', image_bytes => $png, clicks => \@clicks ],
    [ 'a picture too short for the cells of the string', $stored, image_hash => $picture{image_hash}, width => 431, height => 300, clicks => \@clicks ],
);
for my $case (@false) {
    my ($what, @args) = @$case;
    my $got = eval { Picture::Lock::validate_password(@args) };
    ok(defined $got && $got eq '', "false, and not a croak: $what") or diag $@ // $got;
}

# Every stored value that is not one is false with nothing allocated: it does
# not get as far as a derivation, or as the picture.
{
    my @part = split /\$/, $stored, -1;
    my $with = sub { my ($at, $value) = @_; my @new = @part; $new[$at] = $value; return join '$', @new };
    my %not = (
        'another name at its head'          => $with->(1, 'argon2id'),
        'no dollar at its head'             => substr($stored, 1),
        'a version it does not know'        => $with->(2, 'v=2'),
        'no version'                        => join('$', @part[ 0, 1, 3 .. 6 ]),
        'memory under what may be asked'    => $with->(3, 'm=1023,t=1,p=1,r=13,n=5'),
        'memory over what may be asked'     => $with->(3, 'm=1048577,t=1,p=1,r=13,n=5'),
        'no passes'                         => $with->(3, 'm=1024,t=0,p=1,r=13,n=5'),
        'seventeen passes'                  => $with->(3, 'm=1024,t=17,p=1,r=13,n=5'),
        'no lanes'                          => $with->(3, 'm=1024,t=1,p=0,r=13,n=5'),
        'five lanes'                        => $with->(3, 'm=1024,t=1,p=5,r=13,n=5'),
        'a radius off the ladder'           => $with->(3, 'm=1024,t=1,p=1,r=19,n=5'),
        'three clicks'                      => $with->(3, 'm=1024,t=1,p=1,r=13,n=3'),
        'four clicks and the offsets of five' => $with->(3, 'm=1024,t=1,p=1,r=13,n=4'),
        'a field missing'                   => $with->(3, 'm=1024,t=1,p=1,r=13'),
        'a field more'                      => $with->(3, 'm=1024,t=1,p=1,r=13,n=5,w=1920'),
        'the fields in another order'       => $with->(3, 't=1,m=1024,p=1,r=13,n=5'),
        'a number with a leading zero'      => $with->(3, 'm=01024,t=1,p=1,r=13,n=5'),
        'a salt one character short'        => $with->(4, substr($part[4], 1)),
        'a tag one character short'         => $with->(6, substr($part[6], 1)),
        'a tag one character long'          => $with->(6, $part[6] . 'A'),
        'a plus sign in the salt'           => $with->(4, '+' . substr($part[4], 1)),
        'padding on the tag'                => $with->(6, $part[6] . '='),
        'spare bits set at the end of the salt' => $with->(4, substr($part[4], 0, 21) . '_'),
        'an offset as wide as a cell'       => $with->(5, 'Gw' . substr($part[5], 2)),
        'a part more'                       => "$stored\$AAAA",
        'a line end after it'               => "$stored\n",
        'a zero byte in it'                 => substr($stored, 0, 40) . "\0" . substr($stored, 41),
        'a character above 255'             => $stored . chr(0x263A),
    );
    for my $what (sort keys %not) {
        Crypt::Symmetric::Primitives::_allocator_hook(-1);
        Picture::Lock::_allocator_hook(-1);
        my $got = eval { Picture::Lock::validate_password($not{$what}, image => "$dir/none.png", clicks => \@clicks) };
        my $calls = Crypt::Symmetric::Primitives::_allocator_calls() + Picture::Lock::_allocator_calls();
        Picture::Lock::_allocator_restore();
        Crypt::Symmetric::Primitives::_allocator_restore();
        ok(defined $got && $got eq '' && $calls == 0, "not a stored string, false with nothing allocated and no file opened: $what") or diag $@ // $got;
        is(Picture::Lock::needs_rehash($not{$what}), 1, "and it needs a rehash: $what");
    }
    is(Picture::Lock::validate_password($with->(5, 'Gg' . substr($part[5], 2)), image_bytes => $png, clicks => \@clicks), '',
        'where an offset one under the width of a cell is a stored string, for other clicks');
    is(Picture::Lock::needs_rehash($with->(5, 'Gg' . substr($part[5], 2))), '', 'and needs no rehash');
}

# A croak for what is the caller's fault or the machine's, and never the user's.
my @croaks = (
    [ qr/\Avalidate_password takes one of image, image_bytes and image_hash at /, $stored, clicks => \@clicks ],
    [ qr/\Avalidate_password takes one of image, image_bytes and image_hash at /, $stored, image => "$dir/a.png", image_bytes => $png, clicks => \@clicks ],
    [ qr/\Avalidate_password does not know 'radius' at /, $stored, image_bytes => $png, clicks => \@clicks, radius => 13 ],
    [ qr/\Avalidate_password takes name and value pairs at /, $stored, image_bytes => $png, 'clicks' ],
    [ qr/\Avalidate_password: width and height go together at /, $stored, image_bytes => $png, width => 1920, clicks => \@clicks ],
    [ qr/\Avalidate_password needs width and height with image_hash at /, $stored, image_hash => $picture{image_hash}, clicks => \@clicks ],
    [ qr/\Avalidate_password needs width and height with image_hash at /, 'not a stored string', image_hash => $picture{image_hash}, clicks => \@clicks ],
    [ qr/\Avalidate_password: width is a whole number at /, $stored, image_bytes => $png, width => 'wide', height => 1080, clicks => \@clicks ],
    [ qr/\Avalidate_password: image_hash is 64 bytes at /, $stored, image_hash => 'x' x 63, width => 1920, height => 1080, clicks => \@clicks ],
    [ qr/\Acannot read \Q$dir\E\/none\.png: /, $stored, image => "$dir/none.png", clicks => \@clicks ],
    [ qr/\Avalidate_password: a path may not hold a zero byte at /, $stored, image => "$dir/a.png\0.jpg", clicks => \@clicks ],
    [ qr/\Avalidate_password: width and height are not those of the image at /, $stored, image_bytes => $png, width => 1080, height => 1920, clicks => \@clicks ],
    [ qr/\Avalidate_password: the size of the image could not be read, so width and height are needed at /, $stored, image_bytes => 'no picture', clicks => \@clicks ],
    [ qr/\Avalidate_password: width and height are whole numbers from 1 to 16777216 at /, $stored, image_hash => $picture{image_hash}, width => 0, height => 1080, clicks => \@clicks ],
    [ qr/\Avalidate_password: width and height are whole numbers from 1 to 16777216 at /, $stored, image_hash => $picture{image_hash}, width => 1920, height => 16777217, clicks => \@clicks ],
);
for my $case (@croaks) {
    my ($want, @args) = @$case;
    my $got = said(sub { Picture::Lock::validate_password(@args) });
    like($got, $want, 'a croak: ' . ($got =~ /\A(.*?) at /s ? $1 : $got));
}
{
    Crypt::Symmetric::Primitives::_allocator_hook(0);
    my $got = said(sub { Picture::Lock::validate_password($stored, image_bytes => $png, clicks => \@clicks) });
    my $less = said(sub { Picture::Lock::validate_password($stored, image_bytes => $png, clicks => [ @clicks[ 0 .. 3 ] ]) });
    Crypt::Symmetric::Primitives::_allocator_restore();
    like($got, qr/\A1024 KiB of memory is needed and could not be had at /, 'and a croak when the memory cannot be had');
    like($less, qr/\A1024 KiB of memory is needed and could not be had at /, 'whatever the number of clicks');
}

# What an answer costs. Whoever tries a login does not hold the string, and
# must not learn the number of clicks from how soon the answer came. Nor may
# they learn that the account is there: for one that is not, the application
# runs dummy_validate, so nothing a form can send may be answered sooner.
{
    my @cost;
    for my $case ([ $stored, clicks => \@clicks ], [ $stored, clicks => [ [ 412, 110 ], @clicks[ 1 .. 4 ] ] ],
            [ $stored, clicks => [ @clicks[ 0 .. 3 ] ] ], [ $stored, clicks => [ @clicks, [ 5, 5 ] ] ], [ $stored, clicks => [] ],
            [ $stored, clicks => [ (@clicks) x 8 ] ], [ $stored, clicks => "$text 5,5" ],
            [ $stored, clicks => "$text " ], [ $stored, clicks => '' ], [ $stored, clicks => [ 412, 96, 1310, 540 ] ],
            [ $stored, clicks => [ [ 'x', 96 ], @clicks[ 1 .. 4 ] ] ], [ $stored, clicks => undef ], [ $stored ],
            [ 'not a stored string', clicks => \@clicks ], [ '$piclock$v=1$m=1023' . substr($stored, 19), clicks => \@clicks ]) {
        Crypt::Symmetric::Primitives::_allocator_hook(-1);
        Picture::Lock::validate_password($case->[0], image_bytes => $png, @{$case}[ 1 .. $#$case ]);
        push @cost, Crypt::Symmetric::Primitives::_allocator_calls();
        Crypt::Symmetric::Primitives::_allocator_restore();
    }
    is_deeply([ @cost[ 0 .. 6 ] ], [ (1) x 7 ], 'the right clicks, a wrong click, and every wrong number of clicks cost one derivation each');
    is_deeply([ @cost[ 7 .. 12 ] ], [ (1) x 6 ],
        'and so do clicks that are not clicks: text with a space after it, empty text, a list that is not pairs, a pair that is not numbers, undef, none given');
    is_deeply([ @cost[ 13 .. 14 ] ], [ 0, 0 ], 'where a string that is not one, or asks too little, costs none');

    Crypt::Symmetric::Primitives::_allocator_hook(-1);
    my $again = Picture::Lock::rehash_password($stored, image_bytes => $png, clicks => "$text ");
    my $calls = Crypt::Symmetric::Primitives::_allocator_calls();
    Crypt::Symmetric::Primitives::_allocator_restore();
    ok(!defined $again && $calls == 1, 'a rehash with clicks that are not clicks is refused where wrong clicks are, after one derivation');

    Crypt::Symmetric::Primitives::_allocator_hook(0);
    my $none = said(sub { Picture::Lock::validate_password($stored, image_bytes => $png, clicks => "$text ") });
    Crypt::Symmetric::Primitives::_allocator_restore();
    like($none, qr/\A1024 KiB of memory is needed and could not be had at /, 'and memory that cannot be had is the machine\'s, whatever was sent');
}

# When a string should be made again, and making it again.
is(Picture::Lock::needs_rehash($stored), '', 'a string at the cost now wanted needs no rehash');
is(Picture::Lock::needs_rehash($stored, memory => 2048), 1, 'it needs one when more memory is wanted');
is(Picture::Lock::needs_rehash($stored, passes => 2), 1, 'or more passes');
is(Picture::Lock::needs_rehash($stored, lanes => 2), '', 'lanes play no part');
is(Picture::Lock::needs_rehash($stored, memory => 1024, passes => 1), '', 'and it needs none at its own cost');
is(Picture::Lock::needs_rehash(undef), 1, 'no string needs one');
is(Picture::Lock::needs_rehash('$2y$12$abcdefghijklmnopqrstuuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ01'), 1, 'and so does a string that is not one of these');
like(said(sub { Picture::Lock::needs_rehash($stored, memory => 1023) }), qr/\Aneeds_rehash: a password may ask for 1024 to 1048576 KiB of memory, 1 to 16 passes and 1 to 4 lanes at /,
    'a cost no password may ask is the caller\'s mistake');

{
    my $edge = [ map { [ $_->[0] - 13, $_->[1] + 13 ] } @clicks ];
    my $again = Picture::Lock::rehash_password($stored, image_bytes => $png, clicks => $edge, memory => 2048, passes => 2);
    like($again, qr/\A\$piclock\$v=1\$m=2048,t=2,p=1,r=13,n=5\$/, 'a rehash is a string at the new cost');
    my @was = split /\$/, $stored;
    my @now = split /\$/, $again;
    is($now[5], $was[5], 'with the offsets it had, byte for byte, though the clicks given were 13 pixels off');
    isnt($now[4], $was[4], 'under a new salt');
    is(Picture::Lock::validate_password($again, image_bytes => $png, clicks => \@clicks), 1, 'the clicks first enrolled validate against it');
    is(Picture::Lock::validate_password($again, image_bytes => $png, clicks => [ map { [ $_->[0] + 13, $_->[1] - 13 ] } @clicks ]), 1,
        'and so do clicks 13 pixels the other way');
    is(Picture::Lock::validate_password($again, image_bytes => $png, clicks => [ map { [ $_->[0] - 14, $_->[1] ] } @clicks ]), '',
        'and 14 pixels off still do not: the points accepted have not moved');
    is(Picture::Lock::needs_rehash($again, memory => 2048, passes => 2), '', 'it no longer needs a rehash');

    my $walked = $stored;
    for my $round (1 .. 10) {
        my $way = $round % 2 ? 13 : -13;
        $walked = Picture::Lock::rehash_password($walked, image_bytes => $png, clicks => [ map { [ $_->[0] + $way, $_->[1] - $way ] } @clicks ]);
    }
    is((split /\$/, $walked)[5], $was[5], 'ten rehashes from clicks at the edge of what is accepted leave the offsets as they were');
    is(Picture::Lock::validate_password($walked, image_bytes => $png, clicks => [ map { [ $_->[0] + 14, $_->[1] ] } @clicks ]), '',
        'and what was refused at the start is refused at the end');

    is(Picture::Lock::rehash_password($stored, image_bytes => $png, clicks => [ reverse @clicks ]), undef, 'a rehash with the wrong clicks is undef');
    is(Picture::Lock::rehash_password($stored, image_bytes => $png, clicks => "$text "), undef, 'and with clicks that are not clicks');
    is(Picture::Lock::rehash_password('not a stored string', image_bytes => $png, clicks => \@clicks), undef, 'and for a string that is not one');
    is(Picture::Lock::rehash_password(undef, image_bytes => $png, clicks => \@clicks), undef, 'and for none');
    like(said(sub { Picture::Lock::rehash_password($stored, image_bytes => $png, clicks => \@clicks, memory => 1048577) }),
        qr/\Arehash_password: a password may ask for 1024 to 1048576 KiB of memory, 1 to 16 passes and 1 to 4 lanes at /, 'a new cost no password may ask is a croak');
    like(said(sub { Picture::Lock::rehash_password($stored, image_hash => $picture{image_hash}, clicks => \@clicks) }),
        qr/\Arehash_password needs width and height with image_hash at /, 'and so is a hash with no size');
    Picture::Lock::_random_fails(1);
    my $dry = said(sub { Picture::Lock::rehash_password($stored, image_bytes => $png, clicks => \@clicks) });
    my $none = said(sub { Picture::Lock::generate_password(image_bytes => $png, clicks => \@clicks) });
    Picture::Lock::_random_fails(0);
    like($dry, qr/\Athe system gave no random bytes at /, 'a rehash with no random bytes is a croak');
    like($none, qr/\Athe system gave no random bytes at /, 'and so is a new string');
}

# The login of a user who does not exist.
{
    Crypt::Symmetric::Primitives::_allocator_hook(-1);
    my $got = Picture::Lock::dummy_validate();
    my $calls = Crypt::Symmetric::Primitives::_allocator_calls();
    Crypt::Symmetric::Primitives::_allocator_restore();
    ok(defined $got && $got eq '', 'a dummy validation is false');
    is($calls, 1, 'after one derivation');
    like(said(sub { Picture::Lock::dummy_validate(passes => 17) }), qr/\Adummy_validate: a password may ask for /, 'at a cost a password may ask');
}

# What cannot be made into a stored string.
my @unmade = (
    [ qr/\Agenerate_password takes one of image, image_bytes and image_hash at /, clicks => \@clicks ],
    [ qr/\Agenerate_password needs clicks at /, image_bytes => $png ],
    [ qr/\Agenerate_password needs width and height with image_hash at /, image_hash => $picture{image_hash}, clicks => \@clicks ],
    [ qr/\Agenerate_password: the size of the image could not be read, so width and height are needed at /, image_bytes => 'no picture', clicks => \@clicks ],
    [ qr/\Agenerate_password: width and height are not those of the image at /, image_bytes => $png, width => 1921, height => 1080, clicks => \@clicks ],
    [ qr/\Aa picture takes 4 to 16 clicks at /, image_bytes => $png, clicks => [ @clicks[ 0 .. 2 ] ] ],
    [ qr/\Aa picture takes 4 to 16 clicks at /, image_bytes => $png, clicks => [ (@clicks) x 4 ] ],
    [ qr/\Aa click is outside the image at /, image_bytes => $png, clicks => [ [ 1920, 96 ], @clicks[ 1 .. 4 ] ] ],
    [ qr/\Aat least three clicks must be in different places at /, image_bytes => $png, clicks => [ [ 10, 10 ], [ 12, 12 ], [ 500, 500 ], [ 505, 505 ] ] ],
    [ qr/\Aclicks as text are x,y pairs with one space between them at /, image_bytes => $png, clicks => "$text " ],
    [ qr/\Aclicks as text are x,y pairs with one space between them at /, image_bytes => $png, clicks => '412, 1310,540 88,901 960,333 1702,77' ],
    [ qr/\Aclicks as text are x,y pairs with one space between them at /, image_bytes => $png, clicks => '412.0,96 1310,540 88,901 960,333 1702,77' ],
    [ qr/\Aclicks as text are x,y pairs with one space between them at /, image_bytes => $png, clicks => '412,-96 1310,540 88,901 960,333 1702,77' ],
    [ qr/\Aclicks as text are x,y pairs with one space between them at /, image_bytes => $png, clicks => '12345678901234567890,96 1310,540 88,901 960,333 1702,77' ],
    [ qr/\Aclicks as text are x,y pairs with one space between them at /, image_bytes => $png, clicks => '' ],
    [ qr/\Aa click is two whole numbers at /, image_bytes => $png, clicks => [ [ 412.5, 96 ], @clicks[ 1 .. 4 ] ] ],
    [ qr/\Agenerate_password: the radius is one of 0, 1, 4, 13, 40, 121, 364, 1093, 3280, 9841 and 29524, and sixteen cells of it must fit along the longer side of the image at /,
        image_bytes => $png, clicks => \@clicks, radius => 19 ],
    [ qr/\Agenerate_password: the radius is one of /, image_bytes => $png, clicks => \@clicks, radius => 121 ],
    [ qr/\Agenerate_password: a password may ask for 1024 to 1048576 KiB of memory, 1 to 16 passes and 1 to 4 lanes at /, image_bytes => $png, clicks => \@clicks, memory => 512 ],
    [ qr/\Agenerate_password: memory is a whole number at /, image_bytes => $png, clicks => \@clicks, memory => '64M' ],
);
for my $case (@unmade) {
    my ($want, @args) = @$case;
    my $got = said(sub { Picture::Lock::generate_password(@args) });
    like($got, $want, 'no stored string: ' . ($got =~ /\A(.*?) at /s ? $1 : $got));
}
like(Picture::Lock::generate_password(image_bytes => $png, clicks => \@clicks, radius => 40, memory => 2048, passes => 2, lanes => 2),
    qr/\A\$piclock\$v=1\$m=2048,t=2,p=2,r=40,n=5\$/, 'a radius and a cost that are named are the ones used');
like(Picture::Lock::generate_password(image_bytes => 'no picture', width => 800, height => 600, clicks => [ [ 10, 10 ], [ 300, 20 ], [ 40, 500 ], [ 700, 400 ] ]),
    qr/\A\$piclock\$v=1\$m=1024,t=1,p=1,r=13,n=4\$/, 'bytes that are no picture can be the key when their size is said');
{
    local $Picture::Lock::PASSWORD_MEMORY = 512;
    like(said(sub { Picture::Lock::generate_password(image_bytes => $png, clicks => \@clicks) }),
        qr/\Agenerate_password: a password may ask for /, 'a package variable set to what no password may ask is refused as a named cost is');
    local $Picture::Lock::PASSWORD_MEMORY = 'plenty';
    like(said(sub { Picture::Lock::generate_password(image_bytes => $png, clicks => \@clicks) }),
        qr/\Agenerate_password: \$Picture::Lock::PASSWORD_MEMORY is a whole number at /, 'and one that is no number is named');
}

# ---- the worked example ---------------------------------------------------- #

# The string in the documentation, at the cost a password has when none is
# named. Its tag was worked out a second time with another library's BLAKE2b
# and another program's Argon2id, and came out the same.
{
    my $pinned = '$piclock$v=1$m=65536,t=3,p=1,r=13,n=5$AAECAwQFBgcICQoLDA0ODw'
               . '$FQAAAAIAAAABAAAADgAAABUAAAAYAAAAAgAAABcAAAAPAAAACgAAAA'
               . '$mTCNveOHDBCRcgu75-fxscwv2kxrcTP5wY_PSWibZkg';
    my $hash = $prim->{blake2b}->(message => 'the picture', bytes => 64, personal => 'piclock image');
    is(Picture::Lock::_password_build(image_hash => $hash, clicks => $text, radius => 13, width => 1920, height => 1080,
            memory => 65536, passes => 3, lanes => 1, salt => pack('C*', 0 .. 15)),
        $pinned, 'the stored string of the worked example, to the character');
    is(length $pinned, 159, 'which is 159 characters');
    is(Picture::Lock::validate_password($pinned, image_bytes => 'the picture', width => 1920, height => 1080, clicks => \@clicks), 1,
        'it validates through the door an application uses');
    is(Picture::Lock::validate_password($pinned, image_bytes => 'the picture', width => 1920, height => 1080, clicks => [ [ 412, 110 ], @clicks[ 1 .. 4 ] ]), '',
        'and not with one click 14 pixels off');
    is(Picture::Lock::needs_rehash($pinned, memory => 65536, passes => 3), '', 'it is at the cost a password starts at');
}

# A stored string is not the header of a locked file, nor a header a string.
{
    my $header = Picture::Lock::_header_build(image_hash => $picture{image_hash}, clicks => \@clicks, radius => 13, width => 1920, height => 1080,
        memory => 16, passes => 1, lanes => 1, limits => \@small, salt => 's' x 16, nonce => 'n' x 24, prefix => 'p' x 19, master => 'M' x 32);
    is(Picture::Lock::validate_password($header, image_bytes => $png, clicks => \@clicks), '', 'the header of a locked file does not validate as a stored string');
    is(Picture::Lock::needs_rehash($header), 1, 'it is not one');
    like(said(sub { Picture::Lock::_header_open($stored, image_hash => $picture{image_hash}, clicks => \@clicks, longer => 1920, limits => \@small) }),
        qr/\Anot made by Picture::Lock at /, 'and a stored string does not open as a header');
}

done_testing;
