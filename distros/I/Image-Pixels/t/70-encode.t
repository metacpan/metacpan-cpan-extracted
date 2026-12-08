#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use overload ();
use Image::Pixels qw(decode decode_file encode);

# encode: a picture handed in as a hash, and what kind of file to make of it.
# What a PNG holds is t/71-png-write.t's. This is what the function takes,
# what it gives, and the words it refuses each mistake with.

eval { alarm 300 };

my %words     = Image::Pixels::_errors();
my $no_memory = $words{IMGPIX_E_MEMORY};

# What a call gives, or the words it died with, less where it died.
sub said {
    my ($code, @given) = @_;
    my @got;
    unless (eval { @got = $code->(@given); 1 }) {
        (my $why = "died: $@") =~ s{ at \S+ line \d+\.\n\z}{};
        return $why;
    }
    return join ' ', 'gave', map { defined $_ ? unpack 'H*', $_ : 'undef' } @got;
}

my $small = decode_file('t/data/smoke/smoke.png') or die 'the small picture is not drawn';
my %dot   = (width => 2, height => 1, rgba => "\x10\x20\x30\xFF\x40\x50\x60\x80");

# ---- what it gives -------------------------------------------------------------

{
    my $png = encode($small, format => 'png');
    is(substr($png, 0, 8), "\x89PNG\r\n\x1a\n", 'a picture is written as bytes that begin as a PNG does');
    ok(!utf8::is_utf8($png), 'and they are plain bytes');
    my $back = decode($png);
    is_deeply($back, $small, 'which decode draws as the picture that was written: its kind, its sides and every pixel');
    is(encode($small, format => 'png'), $png, 'written again, it is the same bytes');
    my @all = encode($small, format => 'png');
    is(scalar @all, 1, 'the bytes are all that is answered');
    is(encode(\%dot, format => 'png'), encode({ %dot }, format => 'png'), 'a hash made here is a picture as much as one that decode gave');
}

{
    # Nothing in the hash is read but the three, and what it has under
    # meta, which is what the picture says beside its pixels: not its
    # format, and not anything else that is there.
    my $plain = encode(\%dot, format => 'png');
    is(encode({ %dot, format => 'jpeg' }, format => 'png'), $plain, 'a format in the picture is not read: the kind is the one that is named');
    is(said(\&encode, { %dot, format => 'png' }), 'died: encode needs format', 'and it does not stand in for one that is not named');
    is(encode({ %dot, turned => 6, note => [ 'anything' ], quality => 3 }, format => 'png'), $plain, 'nor is anything else in it');
    is(encode(bless({ %dot }, 'Image::Pixels::APicture'), format => 'png'), $plain, 'and a hash that is an object is a hash');
    is(encode({ %dot, meta => {} }, format => 'png'), $plain, 'a picture that says nothing beside its pixels, as decode gives one, is written as the pixels alone');
    is(encode({ %dot, meta => undef }, format => 'png'), $plain, 'and so is one whose meta is undef');
    isnt(encode({ %dot, meta => { text => [ { text => 'said' } ] } }, format => 'png'), $plain, 'what a picture does say beside its pixels is written with them');
    is(encode({ %dot, meta => { text => [ { text => 'said' } ] } }, format => 'png', meta => {}), $plain, 'unless nothing is named in its place');
    is(encode(\%dot, format => 'png', meta => undef), $plain, 'and a meta of undef, named, is one not named');
}

# ---- what is no picture --------------------------------------------------------

{
    local $SIG{__WARN__} = sub { };
    for my $not ([ 'undef' => undef ], [ 'text' => 'a picture' ], [ 'a number' => 12 ], [ 'a list' => [ 2, 1, $dot{rgba} ] ],
                 [ 'a reference to text' => \$dot{rgba} ], [ 'a function' => sub { \%dot } ]) {
        is(said(\&encode, $not->[1], format => 'png'), 'died: encode: a picture is a hash of width, height and rgba', "$not->[0] is not a picture");
    }
}
for my $part (qw(width height rgba)) {
    my %less = %dot;
    delete $less{$part};
    is(said(\&encode, \%less, format => 'png'), "died: encode needs $part", "a picture with no $part is said to need it");
    is(said(\&encode, { %dot, $part => undef }, format => 'png'), "died: encode needs $part", 'and so is one whose is undef');
}

for my $side (qw(width height)) {
    my $not = "died: encode: $side is a whole number from 1 to 4294967295";
    my @wrong;
    for my $value (0, -1, 1.5, '2.5', 'two', '', ' ', '0x2', '2e0', 4294967296, 9007199254740993, 9**9**9, -9**9**9, [2], \2, '-0') {
        my $got = said(\&encode, { %dot, $side => $value }, format => 'png');
        push @wrong, (ref $value ? ref $value : $value) . ": $got" unless $got eq $not;
    }
    is_deeply(\@wrong, [], "$side is a whole number from 1 and nothing else: no nought, no fraction, no word, no reference and nothing past what a side can be");
}
{
    # A whole number is one however it is spelt, as it is for most.
    my $wide = { width => 4, height => 1, rgba => 'abcdefghijklmnop' };
    my $plain = encode($wide, format => 'png');
    my @other = grep { said(\&encode, { %$wide, width => $_ }, format => 'png') ne 'gave ' . unpack 'H*', $plain } '4', ' 4', "4\n", '+4', '4.0', '04', 4.0;
    is_deeply(\@other, [], 'a side given as text is the number the text says');
}

# ---- pixels that are not the picture's ------------------------------------------

for my $case ([ 7, 'seven bytes' ], [ 4, 'one pixel too few' ], [ 12, 'one pixel too many' ], [ 0, 'no bytes' ], [ 9, 'a byte too many' ]) {
    my ($length, $what) = @$case;
    is(said(\&encode, { %dot, rgba => 'x' x $length }, format => 'png'),
        "died: encode: rgba is $length bytes, which is not four for each of 2 by 1 pixels", "$what are not the pixels of two by one");
}
is(said(\&encode, { width => 3, height => 5, rgba => 'x' x 64 }, format => 'png'),
    'died: encode: rgba is 64 bytes, which is not four for each of 3 by 5 pixels', 'and the words give the bytes and both sides');
like(said(\&encode, { %dot, rgba => "\x{263a}" x 8 }, format => 'png'), qr/\Adied: Wide character /, 'pixels are bytes: a character above 255 is none');
is(said(\&encode, { %dot, rgba => [ 1 .. 8 ] }, format => 'png'), 'died: a reference is not bytes', 'and neither is a reference');
{
    my $long = $dot{rgba};
    utf8::upgrade($long);
    is(encode({ %dot, rgba => $long }, format => 'png'), encode(\%dot, format => 'png'), 'pixels held in the longer form are the same pixels');
    ok(utf8::is_utf8($long), 'and the caller\'s own string is left in the form it was in');
}

# ---- the kind ------------------------------------------------------------------

is(said(\&encode, \%dot), 'died: encode needs format', 'encode must be told the kind of file');
is(said(\&encode, \%dot, format => undef), 'died: encode needs format', 'and undef is no kind');
for my $name ('jpg', 'PNG', 'Png', ' png', 'png ', 'tiff', '', 'unknown', 'image/png', '.png', 1) {
    is(said(\&encode, \%dot, format => $name), "died: encode does not know the format '$name'", "'$name' is not the name of a kind");
}
like(said(\&encode, \%dot, format => "png\0"), qr/\Adied: encode does not know the format 'png/, 'nor is a name with a zero byte after it');
like(said(\&encode, \%dot, format => "p\x{263a}g"), qr/\Adied: Wide character /, 'nor one with a character above 255');
is(said(\&encode, \%dot, format => ['png']), 'died: a reference is not bytes', 'nor a reference');
{
    # Every kind that is read is written: there is none left to refuse.
    my @other = grep { ((decode(encode(\%dot, format => $_)) || {})->{format} // 'nothing') ne $_ } qw(png jpeg gif bmp webp);
    is_deeply(\@other, [], 'each of the five kinds is a kind that is written, and what is written is read again as that kind');
}
{
    my $long = 'png';
    utf8::upgrade($long);
    is(encode(\%dot, format => $long), encode(\%dot, format => 'png'), 'a name held in the longer form is the same name');
    # The class is given its text before anything is blessed into it. A
    # perl before 5.18 marks an object as having one when it is blessed, and
    # one that was blessed first is a plain reference to it ever after.
    overload::OVERLOAD('Image::Pixels::AName', '""' => sub { $_[0]{asked}++; $_[0]{text} }, fallback => 1);
    my $object = bless { text => 'png', asked => 0 }, 'Image::Pixels::AName';
    is(encode(\%dot, format => $object), encode(\%dot, format => 'png'), 'and so is one that an object turns itself into');
    is($object->{asked}, 1, 'which it is asked to do once');
}

# ---- settings a PNG has no use for ---------------------------------------------

for my $setting ([ quality => 85 ], [ colour => 'full' ], [ over => [ 255, 255, 255 ] ], [ quality => 0 ], [ colour => '' ]) {
    is(said(\&encode, \%dot, format => 'png', @$setting), "died: encode: a png has no use for $setting->[0]", "a PNG has no use for $setting->[0], and says so");
}
is(encode(\%dot, format => 'png', quality => undef, colour => undef, over => undef), encode(\%dot, format => 'png'), 'a setting that is undef is one that was not given');

# ---- names and values ----------------------------------------------------------

like(said(\&encode), qr/\Adied: Usage: Image::Pixels::encode\(picture, \.\.\.\)/, 'a picture must be given');
is(said(\&encode, \%dot, 'format'), 'died: encode takes name and value pairs', 'a name with no value is refused');
is(said(\&encode, \%dot, format => 'png', 'quality'), 'died: encode takes name and value pairs', 'and so are three things');
is(said(\&encode, \%dot, formt => 'png'), "died: encode does not know 'formt'", 'a name it does not know is refused by name');
is(said(\&encode, \%dot, Format => 'png'), "died: encode does not know 'Format'", 'and a name is its letters as they are written');
is(said(\&encode, \%dot, format => 'jpeg', format => 'png'), said(\&encode, \%dot, format => 'png'), 'a name given twice is taken as a hash takes it: the last one stands');
is(said(\&encode, \%dot, most => 5, format => 'png'), "died: encode does not know 'most'", 'most is for reading and is not known here');

# ---- a hash and its values, fetched once ---------------------------------------

{
    # A hash that is tied: each of the three is fetched once, and what is
    # under meta once, and nothing else is asked for.
    package Image::Pixels::Counted;
    sub TIEHASH { my ($class, %of) = @_; return bless { of => \%of, fetched => {} }, $class }
    sub FETCH   { my ($self, $key) = @_; $self->{fetched}{$key}++; return $self->{of}{$key} }
    sub EXISTS  { my ($self, $key) = @_; return exists $self->{of}{$key} }
    sub FIRSTKEY { my ($self) = @_; my @keys = sort keys %{ $self->{of} }; return $keys[0] }
    sub NEXTKEY  { return }
}
{
    tie my %tied, 'Image::Pixels::Counted', %dot, format => 'jpeg', other => 1;
    is(encode(\%tied, format => 'png'), encode(\%dot, format => 'png'), 'a picture that is a tied hash is written as the picture it gives');
    is_deeply(tied(%tied)->{fetched}, { width => 1, height => 1, rgba => 1, meta => 1 }, 'each of its three is fetched once, and its meta once, and nothing else of it is asked for');
}
{
    # A plain hash whose values are tied: each is fetched once.
    package Image::Pixels::Fetched;
    sub TIESCALAR { return bless { value => $_[1], fetched => 0 }, $_[0] }
    sub FETCH     { $_[0]{fetched}++; return $_[0]{value} }
}
{
    # A value that runs what it is told when it is fetched.
    package Image::Pixels::Runs;
    sub TIESCALAR { return bless { code => $_[1] }, $_[0] }
    sub FETCH     { return $_[0]{code}->() }
}
{
    my %of;
    tie $of{$_}, 'Image::Pixels::Fetched', $dot{$_} for qw(width height rgba);
    is(encode(\%of, format => 'png'), encode(\%dot, format => 'png'), 'a picture whose values are tied is written as what they give');
    is_deeply([ map { tied($of{$_})->{fetched} } qw(width height rgba) ], [ 1, 1, 1 ], 'and each is fetched once');

    # A value whose fetching changes another is read as it was left, and
    # nothing is read from bytes that are no longer anyone's.
    my %moving = %dot;
    tie $moving{width}, 'Image::Pixels::Runs', sub { $moving{rgba} = ('z' x 200_000); substr($moving{rgba}, 8) = ''; return 2 };
    is(encode(\%moving, format => 'png'), encode({ %dot, rgba => 'zzzzzzzz' }, format => 'png'),
        'pixels that the fetching of the width replaced are written as they were left');
    untie $moving{width};
}
{
    overload::OVERLOAD('Image::Pixels::SomePixels', '""' => sub { $_[0]{asked}++; $_[0]{text} }, fallback => 1);
    my $object = bless { text => $dot{rgba}, asked => 0 }, 'Image::Pixels::SomePixels';
    is(encode({ %dot, rgba => $object }, format => 'png'), encode(\%dot, format => 'png'), 'pixels may be an object that turns itself into a string');
    is($object->{asked}, 1, 'which it is asked to do once');
}

# ---- memory that runs out ------------------------------------------------------

for my $case ([ 'a small picture in a palette' => $small ], [ 'a picture in colour' => { width => 40, height => 30, rgba => join '', map { pack 'N', $_ * 2654435761 % 4294967296 | 255 } 1 .. 1200 } ]) {
    my ($what, $picture) = @$case;
    my $plain = encode($picture, format => 'png');

    # The allocator a test puts in hands out memory full of a pattern, where
    # the system's own is mostly noughts.
    Image::Pixels::_allocator_hook(-1);
    my $whole = encode($picture, format => 'png');
    my ($calls, $live) = (Image::Pixels::_allocator_calls(), Image::Pixels::_allocator_live());
    Image::Pixels::_allocator_restore();
    is($whole, $plain, "$what is the same bytes from memory that came full of a pattern");
    is($live, 0, "and all that was asked for is given back, in $calls askings");

    my (@wrong, @kept);
    for my $room (0 .. $calls - 1) {
        Image::Pixels::_allocator_hook($room);
        my $got  = said(\&encode, $picture, format => 'png');
        my $left = Image::Pixels::_allocator_live();
        Image::Pixels::_allocator_restore();
        push @wrong, "after $room: $got" unless $got eq "died: $no_memory";
        push @kept, "after $room: $left" if $left;
    }
    is_deeply(\@wrong, [], "with memory for fewer than its $calls askings it dies with the words for no memory");
    is_deeply(\@kept, [], 'and each time nothing is left held');
}
is(Image::Pixels::_allocator_live(), 0, 'and afterwards no allocator is left in the place of the system\'s');

done_testing;
