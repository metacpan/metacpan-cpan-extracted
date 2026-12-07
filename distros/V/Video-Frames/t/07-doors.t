#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use File::Basename ();
use File::Spec ();
use File::Temp ();
use Video::Frames;

my $here = File::Basename::dirname(File::Spec->rel2abs(__FILE__));
require(File::Spec->catfile($here, 'frames.pl'));
my $dir = File::Temp::tempdir(CLEANUP => 1);

# The doors of the tests are functions like any other: each says in words
# what it will not take, and none goes on with what it was not given.

sub refused {
    my ($what, $code, $want) = @_;
    my $lived = eval { $code->(); 1 };
    my $words = $lived ? 'nothing was refused' : $@;
    $words =~ s/ at \S+ line \d+\.\n\z//;
    like($words, $want, $what);
}

my $frame = TestFrames::frame('discs', 16, 16);
my %size = (width => 16, height => 16);

refused('a quantiser of 52', sub { Video::Frames::_transform('forward4', 52, (1) x 16) }, qr/\A_transform: a quantiser is 0 to 51\z/);
refused('a transform there is none of', sub { Video::Frames::_transform('sideways', 20, (1) x 16) }, qr/\A_transform: no such thing as sideways\z/);
refused('a block of 5 to predict', sub { Video::Frames::_predict(5, 0, 'a' x 16, 'l' x 16, 0, 7) }, qr/\A_predict: a block of 4, 8 or 16 with its neighbours\z/);
refused('a block with too few neighbours', sub { Video::Frames::_predict(16, 0, 'a' x 8, 'l' x 16, 0, 7) }, qr/\A_predict: a block of 4, 8 or 16/);
refused('a block outside its picture', sub { Video::Frames::_dpredict(4, 0, 'p' x 100, 10, 0, 7) }, qr/\A_dpredict: the block does not lie inside the picture\z/);
refused('a block of 5 in a picture', sub { Video::Frames::_dpredict(5, 0, 'p' x 400, 20, 21, 7) }, qr/\A_dpredict: the block does not lie inside the picture\z/);
refused('five levels', sub { Video::Frames::_block(5, 0, 1, 2, 3, 4, 5) }, qr/\A_block: sixteen, fifteen or four levels\z/);
refused('four levels where sixteen were said', sub { Video::Frames::_block(16, 0, 1, 2, 3, 4) }, qr/\A_block: sixteen, fifteen or four levels\z/);
refused('planes of no whole macroblock', sub { Video::Frames::_filtered(0, 'p' x 384, 17, 16, 20) }, qr/\A_filtered: planes of whole macroblocks, and a quantiser\z/);
refused('a quantiser of 52 to filter by', sub { Video::Frames::_filtered(0, 'p' x 384, 16, 16, 52) }, qr/\A_filtered: planes of whole macroblocks/);
refused('a kind there is none of', sub { Video::Frames::_show('holograms', $frame, 16, 16, 40, 13) }, qr/\A_show: a kind, and a frame of its size\z/);
refused('a frame of another size to show', sub { Video::Frames::_show('blocks', $frame, 16, 15, 40, 13) }, qr/\A_show: a kind, and a frame of its size\z/);
refused('a frame brought to no size', sub { Video::Frames::_scaled($frame, 16, 16, 0, 8) }, qr/\A_scaled: a frame of its size, and a size to bring it to\z/);
refused('a frame brought to 5,000', sub { Video::Frames::_scaled($frame, 16, 16, 8, 5000) }, qr/\A_scaled: a frame of its size/);
refused('pixels of four bytes for a PNG', sub { Video::Frames::_png_stored($frame, 16, 16) }, qr/\A_png_stored: pixels of three bytes\z/);
refused('no pixels for a PNG', sub { Video::Frames::_png_stored('', 0, 0) }, qr/\A_png_stored: pixels of three bytes\z/);
refused('a number of 33 bits', sub { Video::Frames::_golomb('ue', 8589934592) }, qr/\A_golomb: a number is 32 bits\z/);
refused('a number that is a word', sub { no warnings; Video::Frames::_golomb('se', 'seven') }, qr/\A_golomb: a number is 32 bits\z/);
refused('bits that are a word', sub { no warnings; Video::Frames::_level(1, 1, 30, 1, 'many') }, qr/\A_level: bits are a whole number\z/);
refused('bits under nought', sub { Video::Frames::_level(1, 1, 30, 1, -5) }, qr/\A_level: bits are a whole number\z/);
refused('bytes that are no frame', sub { Video::Frames::_planes('abc', 16, 16) }, qr/\A_planes: 3 bytes are not a frame of 16 by 16\z/);
refused('planes that are no frame', sub { Video::Frames::_rgba('y' x 256, 'b' x 64, 'r' x 63, 16, 16) }, qr/\A_rgba: the planes are not those of a frame of 16 by 16\z/);
refused('planes of an odd size', sub { Video::Frames::_rgba('y' x 255, 'b' x 63, 'r' x 63, 15, 17) }, qr/\A_rgba: the planes are not those of a frame of 15 by 17\z/);
refused('planes that do not fill a frame', sub { Video::Frames::_filled('y' x 256, 'b' x 64, 'r' x 63, 16, 16) }, qr/\A_filled: the planes are not those of a frame of 16 by 16\z/);
is_deeply([ Video::Frames::_filled('y' x 255, 'b' x 64, 'r' x 64, 15, 17) ], [], 'planes of a size no video has are filled to nothing');
is_deeply([ Video::Frames::_planes('abc', 15, 17) ], [], 'and a frame of such a size has no planes');
refused('two charges', sub { Video::Frames::_charges(1, 2) }, qr/\A_charges: 52 numbers, or none to put the table's back\z/);
refused('frames that are no list', sub { Video::Frames::_stream('a frame', %size) }, qr/\A_stream: frames are a list\z/);
{
    my @sparse;
    $sparse[1] = $frame;
    refused('a list with a frame missing', sub { Video::Frames::_stream(\@sparse, %size) }, qr/\A_stream: frame 0 is not there\z/);
}
refused('a frame that is a reference', sub { Video::Frames::_planes([], 16, 16) }, qr/\Aa reference is not bytes\z/);
refused('bytes that are a hash', sub { Video::Frames::_guarded({}) }, qr/\Aa reference is not bytes\z/);

# What a door is given is read as bytes, whatever perl holds it as.
{
    package Video::Frames::Said;
    use overload '""' => sub { $_[0]{said}++; $_[0]{text} }, fallback => 1;
    package main;
    my $object = bless { text => "\0\0\1abc", said => 0 }, 'Video::Frames::Said';
    is_deeply([ Video::Frames::_guarded($object) ], [ Video::Frames::_guarded("\0\0\1abc") ], 'an object that turns itself into a string is its string');
    is($object->{said}, 1, 'and is asked for it once');
    is_deeply([ Video::Frames::_guarded(12345) ], [ Video::Frames::_guarded('12345') ], 'a number is the digits it prints as');
    my $upgraded = "caf\xe9";
    utf8::upgrade($upgraded);
    is_deeply([ Video::Frames::_guarded($upgraded) ], [ Video::Frames::_guarded("caf\xe9") ], 'and a string perl holds as characters is its bytes');
}

# Memory that runs out at each asking of a door in turn is said in words.
for my $door ([ '_chosen', sub { Video::Frames::_chosen($frame, %size) } ], [ '_coded', sub { Video::Frames::_coded($frame, %size) } ],
              [ '_stream', sub { Video::Frames::_stream([$frame], %size) } ], [ '_filled', sub { Video::Frames::_filled('y' x 256, 'b' x 64, 'r' x 64, 16, 16) } ],
              [ '_planes', sub { Video::Frames::_planes($frame, 16, 16) } ]) {
    my ($name, $call) = @$door;
    Video::Frames::_allocator_hook(-1);
    $call->();
    my $askings = Video::Frames::_allocator_calls();
    my ($unsaid, $held) = (0, 0);
    for my $n (0 .. $askings - 1) {
        Video::Frames::_allocator_hook($n);
        my $lived = eval { $call->(); 1 };
        $held++ if Video::Frames::_allocator_live();
        $unsaid++ unless !$lived && $@ =~ /\A\Q$name\E: no memory/;
    }
    Video::Frames::_allocator_restore();
    cmp_ok($askings, '>', 0, "$name asks for memory $askings times");
    is($unsaid, 0, 'with each failing in turn it says there is no memory');
    is($held, 0, 'and holds nothing after');
}

# A picture with its data stored and not packed: what a terminal is sent.
{
    my $rgb = join '', map { pack 'C3', $_ * 7 % 256, $_ * 13 % 256, $_ * 29 % 256 } 0 .. 20 * 9 - 1;
    my ($png, $size) = Video::Frames::_png_stored($rgb, 20, 9);
    is(length $png, $size, 'a stored PNG is as long as it was said it would be');
    is(substr($png, 0, 8), "\x89PNG\r\n\x1a\n", 'it begins as a PNG does');
    is_deeply([ unpack 'N a4 N N C5', substr $png, 8, 21 ], [ 13, 'IHDR', 20, 9, 8, 2, 0, 0, 0 ], 'with its size, eight bits a sample and three samples a pixel');
    SKIP: {
        skip 'Compress::Zlib is not here to unpack it with', 2 unless eval { require Compress::Zlib; 1 };
        my ($packed, $at) = ('', 8);
        while ($at < length $png) {
            my ($length, $name) = unpack 'N a4', substr $png, $at, 8;
            my $body = substr $png, $at + 8, $length;
            is(unpack('N', substr $png, $at + 8 + $length, 4), Compress::Zlib::crc32($name . $body), "the sum of its $name is right") if $name eq 'IHDR';
            $packed .= $body if $name eq 'IDAT';
            $at += 12 + $length;
        }
        my $rows = Compress::Zlib::uncompress($packed);
        is($rows, join('', map { "\0" . substr $rgb, $_ * 60, 60 } 0 .. 8), 'and unpacked it is the pixels, a row at a time behind a nought');
    }
}

# The charges of the choice, replaced and put back.
{
    my @before = Video::Frames::_chosen($frame, %size);
    Video::Frames::_charges((60000) x 52);
    my @dear = Video::Frames::_chosen($frame, %size);
    Video::Frames::_charges();
    is_deeply([ Video::Frames::_chosen($frame, %size) ], \@before, 'with the table of charges put back a macroblock is chosen as it was');
    ok(scalar @dear, 'and with every charge at its dearest one is chosen all the same');
}

# The system calls a test puts in the system's place say what the system
# says of a directory.
{
    Video::Frames::_filing_hook(-1);
    my @index = Video::Frames::_index($dir);
    Video::Frames::_filing_restore();
    is($index[0], 4, 'a directory could not be read through the calls of a test either');
}

done_testing;
