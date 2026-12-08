#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use B ();
use overload ();
use Math::BigInt;
use File::Temp ();
use Image::Pixels;

# An argument may be a scalar whose value is fetched when it is read: a tied
# one, a capture variable, an element of a tied array. Every function here is
# called with each of its arguments as such a scalar in turn, and must answer
# as it does for the plain value, after one fetch and no more.
# The scalar is undef before it is tied, so that nothing the function could
# learn from it without fetching is true.

my $tied  = 'Image::Pixels::Fetched';
my $stood = 'Image::Pixels::Stood';
{
    no strict 'refs';
    *{"${tied}::TIESCALAR"} = sub { return bless { value => $_[1], fetched => 0, stored => 0 }, $_[0] };
    *{"${tied}::FETCH"}     = sub { $_[0]{fetched}++; return $_[0]{value} };
    *{"${tied}::STORE"}     = sub { $_[0]{stored}++; $_[0]{value} = $_[1]; return };
}
overload::OVERLOAD($stood, '""' => sub { $_[0]{said}++; return $_[0]{text} }, fallback => 1);

sub flat {
    my ($thing) = @_;
    return 'undef' unless defined $thing;
    return '[' . join(',', map { flat($_) } @$thing) . ']' if ref $thing eq 'ARRAY';
    return '{' . join(',', map { "$_=" . flat($thing->{$_}) } sort keys %$thing) . '}' if ref $thing eq 'HASH';
    return unpack 'H*', $thing;
}

# What a call gave: its list, flattened, or the message it died with. Every
# call is made from this one line, so a message that names the line it was
# raised for is the same message whoever asked.
sub outcome {
    my $code = shift;
    my @got;
    return 'died: ' . $@ unless eval { @got = $code->(@_); 1 };
    return join ' ', 'gave', map { flat($_) } @got;
}

sub slurp {
    my ($path) = @_;
    open my $in, '<:raw', $path or die "cannot read $path: $!";
    local $/;
    my $bytes = <$in>;
    close $in;
    return $bytes // '';
}

# Two small pictures of 5 by 3, which is fifteen pixels, and where they are.
my ($png_at, $gif_at) = ('t/data/smoke/smoke.png', 't/data/smoke/smoke.gif');
my $png = slurp($png_at);
my $gif = slurp($gif_at);

# And a picture that says something beside its pixels: two comments.
my $commented_at = 't/data/meta/gif-comments.gif';
my $commented    = slurp($commented_at);

# And the least Exif block that says how a picture is turned: its header,
# and a directory of one entry that says 6.
my $block = "II\x2A\x00" . pack('V v', 8, 1) . pack('v v V v v', 0x0112, 3, 1, 6, 0) . pack('V', 0);

# Eleven letters packed with nothing taken out: a stream that gives its
# length and no other.
my $letters = 'hello world';
my $stream  = "\x78\x01\x01" . pack('v v', length $letters, 0xFFFF ^ length $letters) . $letters . pack('N', 0x1A0B045D);

# A picture of two pixels, and a file for it to be written to.
my $dots       = { width => 2, height => 1, rgba => "\x10\x20\x30\xFF\x40\x50\x60\x80" };
my $written_at = File::Temp::tempdir(CLEANUP => 1) . '/dots.png';
my $written_jpeg = File::Temp::tempdir(CLEANUP => 1) . '/dots.jpg';

# A picture of 20 by 20 with a colour to each pixel, which is more colours
# than a table holds: the two ways there are of writing it as a WebP with no
# table give other bytes, so which was asked for shows in the answer. The
# two pixels have a table, and are written with it where that is asked for.
# The two pixels again, saying something beside themselves.
my $speaks = { %$dots, meta => { text => [ { text => 'a comment' } ] } };

my $slope = { width => 20, height => 20, rgba => join '', map { my $y = $_; map { pack 'C4', $_ * 9, $y * 9, $_ + $y, 255 } 0 .. 19 } 0 .. 19 };

my $too_many = qr/\Adied: more pixels than were allowed, or no memory for them at /;
my $not_most = qr/\Adied: decode: most is a whole number from 0 to 9007199254740992 at /;

# A row whose answer has to turn on the value it is given, or the row says
# nothing: whether memory then fails.
my $memory_then = sub {
    Image::Pixels::_allocator_hook(@_);
    my $said = eval { Image::Pixels::decode($png) } ? 'drawn' : $@;
    Image::Pixels::_allocator_restore();
    return $said;
};

my @calls = (
    [ 'Image::Pixels::decode',          \&Image::Pixels::decode, $png ],
    [ 'Image::Pixels::decode',          \&Image::Pixels::decode, $png, 'most', 15 ],
    [ 'Image::Pixels::decode',          \&Image::Pixels::decode, $png, 'most', 14 ],
    [ 'Image::Pixels::decode',          \&Image::Pixels::decode, $gif, 'most', 1000 ],
    [ 'Image::Pixels::decode',          \&Image::Pixels::decode, 'not a picture', 'most', 1000 ],
    [ 'Image::Pixels::decode_file',     \&Image::Pixels::decode_file, $png_at ],
    [ 'Image::Pixels::decode_file',     \&Image::Pixels::decode_file, $png_at, 'most', 15 ],
    [ 'Image::Pixels::decode_file',     \&Image::Pixels::decode_file, $png_at, 'most', 14 ],
    [ 'Image::Pixels::decode_file',     \&Image::Pixels::decode_file, $gif_at, 'most', 1000 ],
    [ 'Image::Pixels::info',            \&Image::Pixels::info, $png ],
    [ 'Image::Pixels::info',            \&Image::Pixels::info, 'not a picture' ],
    [ 'Image::Pixels::metadata',        \&Image::Pixels::metadata, $png ],
    [ 'Image::Pixels::metadata',        \&Image::Pixels::metadata, $commented ],
    [ 'Image::Pixels::metadata',        \&Image::Pixels::metadata, 'not a picture' ],
    [ 'Image::Pixels::metadata_file',   \&Image::Pixels::metadata_file, $png_at ],
    [ 'Image::Pixels::metadata_file',   \&Image::Pixels::metadata_file, $commented_at ],
    [ 'Image::Pixels::exif',            \&Image::Pixels::exif, $block ],
    [ 'Image::Pixels::exif',            \&Image::Pixels::exif, 'not a block' ],
    [ 'Image::Pixels::exif_turned',     \&Image::Pixels::exif_turned, $block, 1 ],
    [ 'Image::Pixels::exif_turned',     \&Image::Pixels::exif_turned, $block, 8 ],
    [ 'Image::Pixels::exif_turned',     \&Image::Pixels::exif_turned, 'not a block', 3 ],
    [ 'Image::Pixels::_inflate',        \&Image::Pixels::_inflate, $stream, 11 ],
    [ 'Image::Pixels::_inflate',        \&Image::Pixels::_inflate, $stream, 10 ],
    [ 'Image::Pixels::_inflate_length', \&Image::Pixels::_inflate_length, $stream, 11 ],
    [ 'Image::Pixels::_inflate_length', \&Image::Pixels::_inflate_length, $stream, 10 ],
    [ 'Image::Pixels::_deflate',        \&Image::Pixels::_deflate, $letters ],
    [ 'Image::Pixels::_deflate',        \&Image::Pixels::_deflate, $letters x 40 ],
    [ 'Image::Pixels::_crc32',          \&Image::Pixels::_crc32, $letters ],
    [ 'Image::Pixels::_crc32',          \&Image::Pixels::_crc32, $letters, 12 ],
    [ 'Image::Pixels::_adler32',        \&Image::Pixels::_adler32, $letters ],
    [ 'Image::Pixels::_adler32',        \&Image::Pixels::_adler32, $letters, 12 ],
    [ 'Image::Pixels::encode',          \&Image::Pixels::encode, $dots, 'format', 'png' ],
    [ 'Image::Pixels::encode_file',     \&Image::Pixels::encode_file, $written_at, $dots ],
    [ 'Image::Pixels::encode_file',     \&Image::Pixels::encode_file, $written_at, $dots, 'format', 'png' ],
    [ 'Image::Pixels::encode',          \&Image::Pixels::encode, $dots, 'format', 'jpeg', 'quality', 60, 'colour', 'full', 'over', [ 9, 99, 199 ] ],
    [ 'Image::Pixels::encode',          \&Image::Pixels::encode, $dots, 'format', 'png', 'meta', { exif => $block, text => [ { text => 'said' } ] } ],
    [ 'Image::Pixels::encode',          \&Image::Pixels::encode, $speaks, 'format', 'gif' ],
    [ 'Image::Pixels::encode_file',     \&Image::Pixels::encode_file, $written_at, $speaks, 'meta', {} ],
    [ 'Image::Pixels::encode_file',     \&Image::Pixels::encode_file, $written_jpeg, $dots, 'quality', 60, 'over', [ 9, 99, 199 ] ],
    [ q{Image::Pixels::_bmp_size},        \&Image::Pixels::_bmp_size, 23, 17 ],
    [ q{Image::Pixels::_bmp_size},        \&Image::Pixels::_bmp_size, 1073741794, 1 ],
    [ 'Image::Pixels::_webp_one',       \&Image::Pixels::_webp_one, $dots, 0 ],
    [ 'Image::Pixels::_webp_one',       \&Image::Pixels::_webp_one, $slope, 1 ],
    [ 'Image::Pixels::_webp_one',       \&Image::Pixels::_webp_one, $slope, 2 ],
    [ 'Image::Pixels::_allocator_hook', $memory_then, -1 ],
    [ 'Image::Pixels::_allocator_hook', $memory_then, 0 ],
    [ 'Image::Pixels::_abi_ptr',        \&Image::Pixels::_abi_ptr, 1, 8 ],
    [ 'Image::Pixels::_abi_ptr',        \&Image::Pixels::_abi_ptr, 1, 27 ],
);

# The ones with nothing to pass, and what perl calls for itself.
my %apart = map { $_ => 1 } qw(
    Image::Pixels::_allocator_restore Image::Pixels::_allocator_calls Image::Pixels::_allocator_live
    Image::Pixels::_errors Image::Pixels::_error_count Image::Pixels::_tells_files
    Image::Pixels::_abi_version Image::Pixels::bootstrap Image::Pixels::import
);

{
    my %listed = map { $_->[0] => 1 } @calls;
    my (@missed, @doors);
    for my $space ('Image::Pixels') {
        no strict 'refs';
        for my $name (sort keys %{"${space}::"}) {
            next unless ref \${"${space}::"}{$name} eq 'GLOB';
            my $code = *{"${space}::$name"}{CODE} or next;
            next unless B::svref_2object($code)->XSUB;
            push @doors, "${space}::$name";
            push @missed, "${space}::$name" unless $listed{"${space}::$name"} || $apart{"${space}::$name"};
        }
    }
    is_deeply(\@missed, [], 'every function of the engine is in the list below, or is set apart with a reason');
    is(scalar @doors, 27, q{there are twenty-seven of them, with the two that perl calls for itself})
        or diag "they are: @doors";
    is(scalar(keys %listed) + scalar(keys %apart), 27, q{eighteen that take something and nine that take nothing});
    cmp_ok(scalar @calls, q{>=}, 30, q{and the list is the size it was});
}

# A code reference among the arguments makes a fresh value for each call.
sub fresh { map { ref $_ eq 'CODE' ? $_->() : $_ } @_ }

{
    # Two rows are there to be refused, one for each way of asking with one
    # pixel too few. Any other row that died would be a row that tests
    # nothing.
    my (@plain_died, @differ, @fetches, $tried, $refused);
    for my $call (@calls) {
        my ($name, $code, @spec) = @$call;
        my $plain = outcome($code, fresh(@spec));
        if ($plain =~ $too_many) { $refused++ }
        elsif ($plain =~ /\Adied/) { push @plain_died, "$name: $plain" }
        for my $at (0 .. $#spec) {
            my @args = fresh(@spec);
            my $value = $args[$at];
            undef $args[$at];
            tie $args[$at], $tied, $value;
            my $got = outcome($code, @args);
            my $fetched = tied($args[$at])->{fetched};
            untie $args[$at];
            $tried++;
            push @differ,  "$name, argument $at: $got" if $got ne $plain;
            push @fetches, "$name, argument $at: $fetched" if $fetched != 1;
        }
    }
    is_deeply(\@plain_died, [], 'every call in the list is one that works, or is refused for a pixel too many');
    is($refused, 2, 'and two are refused for that');
    is_deeply(\@differ, [], "each of $tried arguments given as a tied scalar is answered as the plain value is");
    is_deeply(\@fetches, [], 'and each was fetched once');
}

# ---- reading one argument changes another -------------------------------- #

my $runs = 'Image::Pixels::Runs';
{
    no strict 'refs';
    *{"${runs}::TIESCALAR"} = sub { return bless { code => $_[1] }, $_[0] };
    *{"${runs}::FETCH"}     = sub { return $_[0]{code}->() };
}

{
    # Reading an argument can run Perl code, and that code can put another
    # value in another argument, in a new place in memory. Whatever a door
    # then answers must be what it answers for the argument as it was, or as
    # it was left: never for bytes that are no longer anyone's.
    my (@neither, $tried);
    local $SIG{__WARN__} = sub { };
    for my $call (@calls) {
        my ($name, $code, @spec) = @$call;
        for my $i (0 .. $#spec) {
            next if ref $spec[$i];
            my $other = reverse $spec[$i];
            next if $other eq $spec[$i];
            my @changed = @spec;
            $changed[$i] = $other;
            my %fine = map { $_ => 1 } outcome($code, fresh(@spec)), outcome($code, fresh(@changed));
            for my $j (0 .. $#spec) {
                next if $j == $i;
                my @args  = fresh(@spec);
                my $value = $args[$j];
                undef $args[$j];
                tie $args[$j], $runs, sub {
                    $args[$i] = $other . ('.' x 70_000);
                    substr($args[$i], length $other) = '';
                    return $value;
                };
                my $got = outcome($code, @args);
                untie $args[$j];
                $tried++;
                push @neither, "$name, argument $j changes argument $i: $got" unless $fine{$got};
            }
        }
    }
    cmp_ok($tried // 0, '>=', 40, 'there are calls with more than one argument to try this on');
    is_deeply(\@neither, [], "in $tried calls where reading one argument replaced another, the answer is for the old value or the new");
}

{
    # The reading of one argument can also TIE another, one that was read
    # already and was plain when it was. Nothing may then be fetched from it
    # a second time, late, with a pointer already taken into a third.
    my (@neither, $tried);
    local $SIG{__WARN__} = sub { };
    for my $call (@calls) {
        my ($name, $code, @spec) = @$call;
        for my $i (0 .. $#spec) {
            next if ref $spec[$i];
            my $other = reverse $spec[$i];
            next if $other eq $spec[$i];
            my @changed = @spec;
            $changed[$i] = $other;
            my %fine = map { $_ => 1 } outcome($code, fresh(@spec)), outcome($code, fresh(@changed));
            for my $j (0 .. $#spec) {
                next if $j == $i;
                my @args  = fresh(@spec);
                my $value = $args[$j];
                undef $args[$j];
                tie $args[$j], $runs, sub {
                    tie $args[$i], $runs, sub { return $other . ('.' x 70_000) x 0 };
                    return $value;
                };
                my $got = outcome($code, @args);
                untie $args[$j];
                untie $args[$i];
                $tried++;
                push @neither, "$name, argument $j ties argument $i: $got"
                    unless $fine{$got} || $got =~ /\Adied: an argument was changed while the others were being read/;
            }
        }
    }
    is_deeply(\@neither, [], "in $tried calls where reading one argument tied another, the answer is for the old value or the new, or the call is refused");
}

{
    # A FETCH that dies is the caller's death, passed on, from every argument.
    my (@other, $tried);
    for my $call (@calls) {
        my ($name, $code, @spec) = @$call;
        for my $j (0 .. $#spec) {
            my @args = fresh(@spec);
            undef $args[$j];
            tie $args[$j], $runs, sub { die "the fetch died\n" };
            my $got = outcome($code, @args);
            untie $args[$j];
            $tried++;
            push @other, "$name, argument $j: $got" if $got ne "died: the fetch died\n";
        }
    }
    is_deeply(\@other, [], "each of $tried arguments whose reading dies takes the call with it, and nothing else happens");
    is(Image::Pixels::_allocator_live(), 0, 'and no allocator was left in the place of the system\'s');
    is(ref Image::Pixels::decode($png), 'HASH', 'for the next reading works');
}

# ---- most ------------------------------------------------------------------ #

my $plain = outcome(\&Image::Pixels::decode, $png);
like($plain, qr/\Agave \{format=706e67,height=33,meta=\{\},rgba=[0-9a-f]{120},width=35\}\z/,
    'a small picture gives a hash of its kind, its two sides, sixty bytes, and the nothing it says beside them');

{
    # A number given as text is read as the text says, and never as the
    # floating point number nearest to it.
    is(outcome(\&Image::Pixels::decode, $png, most => 15), $plain, 'fifteen pixels are allowed a picture of fifteen');
    like(outcome(\&Image::Pixels::decode, $png, most => 14), $too_many, 'and fourteen are not');
    my (@not_fifteen, @taken);
    for my $spelt ('15', ' 15', '15 ', "15\n", "\t15", '+15', '15.', '15.0', '15.000', '015', '0015') {
        my $got = outcome(\&Image::Pixels::decode, $png, most => $spelt);
        push @not_fifteen, "'$spelt': $got" unless $got eq $plain;
    }
    is_deeply(\@not_fifteen, [], 'fifteen is fifteen however it is spelt: with spaces round it, a sign, noughts before it or a point and noughts after it');
    for my $spelt ('15.00000000000000000001', '14.99999999999999999999', '1.5e1', '15e0', '15E0', '0x0f', '0b1111', '15abc', '', ' ', '.',
            '-', '+', '1 5', '15.5', '15.01', '.15', 'fifteen', '1_5', "15\0", '15,0', "\x{661}\x{665}", '9007199254740993', '1' x 30,
            'inf', 'nan', '-1', '-15', ' -1 ', '-9007199254740992') {
        my $got = outcome(\&Image::Pixels::decode, $png, most => $spelt);
        push @taken, "'$spelt': $got" unless $got =~ $not_most;
    }
    is_deeply(\@taken, [], 'and text that says anything else is not: a fraction that only rounds to a whole number, an exponent, a word, a number under zero');

    like(outcome(\&Image::Pixels::decode, $png, most => Math::BigInt->new(15)), $not_most,
        'a reference is not a number, whatever it would turn itself into');
    like(outcome(\&Image::Pixels::decode, $png, most => 15.5), $not_most, 'nor is a fraction, which is never rounded');
    like(outcome(\&Image::Pixels::decode, $png, most => -1), $not_most, 'nor is a number under zero, which is not leave for anything');
    like(outcome(\&Image::Pixels::decode, $png, most => -15), $not_most, 'however it compares with the picture');
    like(outcome(\&Image::Pixels::decode, $png, most => 9**9**9), $not_most, 'nor is a number with no end');
    like(outcome(\&Image::Pixels::decode, $png, most => -9**9**9), $not_most, 'either way');
    like(outcome(\&Image::Pixels::decode, $png, most => 9007199254740992 * 2), $not_most, 'nor is one past what every perl holds whole');
    like(outcome(\&Image::Pixels::decode_file, $png_at, most => -1), qr/\Adied: decode_file: most is a whole number from 0 to 9007199254740992 at /,
        'and a file is asked for in the same way, and refused under its own name');

    is(outcome(\&Image::Pixels::decode, $png, most => 9007199254740992), $plain, 'the largest whole number there is can be asked for');
    is(outcome(\&Image::Pixels::decode, $png, most => '9007199254740992'), $plain, 'as text as well');
    like(outcome(\&Image::Pixels::decode, $png, most => 0), $too_many, 'none at all is leave for no picture');
    like(outcome(\&Image::Pixels::decode, $png, most => '-0'), $too_many, 'and nought with a sign before it is nought');
    is(outcome(\&Image::Pixels::decode, 'not a picture', most => 0), 'gave undef', 'though what is no picture is still only that');

    my @warned;
    local $SIG{__WARN__} = sub { push @warned, $_[0] };
    is(outcome(\&Image::Pixels::decode, $png, most => undef), $plain, 'undef is most left out');
    is(outcome(\&Image::Pixels::decode_file, $png_at, most => undef), $plain, 'for a file too');
    is_deeply(\@warned, [], 'and is not warned of');
}

# ---- names and values ------------------------------------------------------- #

like(outcome(\&Image::Pixels::decode), qr/\Adied: Usage: Image::Pixels::decode\(bytes, \.\.\.\) at /, 'bytes must be given');
like(outcome(\&Image::Pixels::decode_file), qr/\Adied: Usage: Image::Pixels::decode_file\(path, \.\.\.\) at /, 'and a path');
like(outcome(\&Image::Pixels::info), qr/\Adied: Usage: Image::Pixels::info\(bytes\) at /, 'and bytes to be told of');
like(outcome(\&Image::Pixels::info, $png, 1), qr/\Adied: Usage: Image::Pixels::info\(bytes\) at /, 'and nothing after them');
like(outcome(\&Image::Pixels::info, $png, most => 1), qr/\Adied: Usage: Image::Pixels::info\(bytes\) at /, 'not even most, which it has no use for');
like(outcome(\&Image::Pixels::_inflate, $stream), qr/\Adied: Usage: Image::Pixels::_inflate\(bytes, length\) at /, 'a stream needs its length');
like(outcome(\&Image::Pixels::_inflate_length, $stream), qr/\Adied: Usage: Image::Pixels::_inflate_length\(bytes, most\) at /, 'and to be measured, the most it may hold');
like(outcome(\&Image::Pixels::metadata), qr/\Adied: Usage: Image::Pixels::metadata\(bytes\) at /, 'what a file says beside its pixels is asked of its bytes');
like(outcome(\&Image::Pixels::metadata, $png, most => 1), qr/\Adied: Usage: Image::Pixels::metadata\(bytes\) at /, 'and of nothing after them');
like(outcome(\&Image::Pixels::metadata_file), qr/\Adied: Usage: Image::Pixels::metadata_file\(path\) at /, 'or of a path');
like(outcome(\&Image::Pixels::metadata_file, $png_at, most => 1), qr/\Adied: Usage: Image::Pixels::metadata_file\(path\) at /, 'and nothing after it');
like(outcome(\&Image::Pixels::exif), qr/\Adied: Usage: Image::Pixels::exif\(bytes\) at /, 'an Exif block is asked about by its bytes');
like(outcome(\&Image::Pixels::exif, $block, 1), qr/\Adied: Usage: Image::Pixels::exif\(bytes\) at /, 'and by nothing after them');
like(outcome(\&Image::Pixels::exif_turned, $block), qr/\Adied: Usage: Image::Pixels::exif_turned\(bytes, turned\) at /, 'and is turned by being told which way');

for my $door ([ decode => \&Image::Pixels::decode, $png ], [ decode_file => \&Image::Pixels::decode_file, $png_at ]) {
    my ($name, $code, $first) = @$door;
    like(outcome($code, $first, 'most'), qr/\Adied: \Q$name\E takes name and value pairs at /, "$name: a name with no value is refused");
    like(outcome($code, $first, 15), qr/\Adied: \Q$name\E takes name and value pairs at /, 'and so is a number with no name');
    like(outcome($code, $first, most => 15, 'most'), qr/\Adied: \Q$name\E takes name and value pairs at /, 'and three things');
    like(outcome($code, $first, mots => 15), qr/\Adied: \Q$name\E does not know 'mots' at /, 'a name it does not know is refused by name');
    like(outcome($code, $first, Most => 15), qr/\Adied: \Q$name\E does not know 'Most' at /, 'and a name is its letters as they are written');
    like(outcome($code, $first, '' => 15), qr/\Adied: \Q$name\E does not know '' at /, 'and no name is not one');
    like(outcome($code, $first, "most\0" => 15), qr/\Adied: \Q$name\E does not know 'most' at /, 'nor is one with a zero byte after it');
    like(outcome($code, $first, "mo\x{263a}" => 15), qr/\Adied: Wide character /, 'nor one with a character above 255');
    like(outcome($code, $first, [] => 15), qr/\Adied: a reference is not bytes at /, 'nor a reference');
    like(outcome($code, $first, most => 14, most => 15), qr/\Agave \{format=/, 'a name given twice is taken as a hash takes it: the last one stands');
    like(outcome($code, $first, most => 15, most => 14), $too_many, 'whichever that is');
    like(outcome($code, $first, most => 14, most => undef), qr/\Agave \{format=/, 'and undef the second time is most left out');
    like(outcome($code, $first, mots => 15, most => 'x'), qr/\Adied: \Q$name\E does not know 'mots' at /, 'what is wrong first is what is said');

    my $long = 'most';
    utf8::upgrade($long);
    like(outcome($code, $first, $long => 15), qr/\Agave \{format=/, 'a name held in the longer form is the same name');
    my $said = bless { text => 'most', said => 0 }, $stood;
    like(outcome($code, $first, $said => 15), qr/\Agave \{format=/, 'and so is one that an object turns itself into');
    is($said->{said}, 1, 'which it is asked to do once');
}

# ---- what is not bytes ----------------------------------------------------- #

for my $door ([ decode => \&Image::Pixels::decode ], [ info => \&Image::Pixels::info ]) {
    my ($name, $code) = @$door;
    my $usual = outcome($code, $png);
    like($usual, qr/\Agave \{format=706e67,/, "$name answers for a small picture");

    like(outcome($code, [$png]), qr/\Adied: a reference is not bytes at /, "$name: a reference is not bytes");
    like(outcome($code, \$png), qr/\Adied: a reference is not bytes at /, 'not even one to bytes');
    like(outcome($code, "$png\x{263a}"), qr/\Adied: Wide character /, 'nor is a string with a character above 255');

    my $long = $png;
    utf8::upgrade($long);
    is(outcome($code, $long), $usual, 'bytes held in the longer form are the same bytes');
    ok(utf8::is_utf8($long), 'and the caller\'s own string is left in the form it was in');

    my @warned;
    local $SIG{__WARN__} = sub { push @warned, $_[0] };
    is(outcome($code, undef), outcome($code, ''), 'undef is no bytes');
    is(outcome($code, undef), 'gave undef', 'which are no picture');
    is(scalar @warned, 2, 'and is warned of each time');
}

like(outcome(\&Image::Pixels::_deflate), qr/\Adied: Usage: Image::Pixels::_deflate\(bytes\) at /, 'what is to be packed must be given');
like(outcome(\&Image::Pixels::_deflate, $letters, 1), qr/\Adied: Usage: Image::Pixels::_deflate\(bytes\) at /, 'and nothing after it');
like(outcome(\&Image::Pixels::_deflate, [$letters]), qr/\Adied: a reference is not bytes at /, 'what is packed is bytes');
like(outcome(\&Image::Pixels::_deflate, "$letters\x{263a}"), qr/\Adied: Wide character /, 'and no more than bytes');
for my $door ([ _crc32 => \&Image::Pixels::_crc32, 0 ], [ _adler32 => \&Image::Pixels::_adler32, 1 ]) {
    my ($name, $code, $begins) = @$door;
    like(outcome($code), qr/\Adied: Usage: Image::Pixels::\Q$name\E\(bytes, so_far\s*=\s*NULL\) at /, "$name: the bytes to sum must be given");
    like(outcome($code, $letters, 1, 2), qr/\Adied: Usage: Image::Pixels::\Q$name\E\(bytes, so_far\s*=\s*NULL\) at /, 'and no more than a sum to go on from');
    like(outcome($code, [$letters]), qr/\Adied: a reference is not bytes at /, 'a reference is not bytes');
    like(outcome($code, "$letters\x{263a}"), qr/\Adied: Wide character /, 'nor is a string with a character above 255');
    is(outcome($code, $letters, $begins), outcome($code, $letters), "a sum that goes on from $begins is the sum from the beginning");
    is(outcome($code, '', 4294967295), 'gave ' . unpack('H*', '4294967295'), 'the largest sum there is can be gone on from, and no bytes leave it as it was');
    for my $from (-1, 4294967296, 1.5, 'twelve', undef, [12]) {
        like(outcome($code, $letters, $from), qr/\Adied: \Q$name\E: the sum so far is a whole number from 0 to 4294967295 at /,
            'the sum so far is not ' . (defined $from ? $from : 'undef'));
    }
}

like(outcome(\&Image::Pixels::_inflate, [$stream], 11), qr/\Adied: a reference is not bytes at /, 'a stream is bytes too');
like(outcome(\&Image::Pixels::_inflate, "$stream\x{263a}", 11), qr/\Adied: Wide character /, 'and no more than bytes');
for my $length (-1, 16777217, 1.5, 'eleven', undef, [11]) {
    like(outcome(\&Image::Pixels::_inflate, $stream, $length), qr/\Adied: _inflate: the length is a whole number from 0 to 16777216 at /,
        'the length of what a stream holds is not ' . (defined $length ? $length : 'undef'));
}

# ---- a path ----------------------------------------------------------------- #

{
    like(outcome(\&Image::Pixels::decode_file, [$png_at]), qr/\Adied: a reference is not bytes at /, 'a reference is not a path');
    like(outcome(\&Image::Pixels::decode_file, "$png_at\x{263a}"), qr/\Adied: Wide character /, 'nor is a string with a character above 255');
    like(outcome(\&Image::Pixels::decode_file, "$png_at\0"), qr/\Adied: cannot read a path with a zero byte in it at /, 'nor one with a zero byte at its end');
    like(outcome(\&Image::Pixels::decode_file, "t/data\0/smoke/smoke.png"), qr/\Adied: cannot read a path with a zero byte in it at /, 'or in the middle of it');
    like(outcome(\&Image::Pixels::decode_file, "\0"), qr/\Adied: cannot read a path with a zero byte in it at /, 'or that is nothing else');

    my $long = $png_at;
    utf8::upgrade($long);
    is(outcome(\&Image::Pixels::decode_file, $long), $plain, 'a path held in the longer form names the same file');
    ok(utf8::is_utf8($long), 'and the caller\'s own string is left in the form it was in');

    my $said = bless { text => $png_at, said => 0 }, $stood;
    is(outcome(\&Image::Pixels::decode_file, $said), $plain, 'a path may be an object that turns itself into a string');
    is($said->{said}, 1, 'which it is asked to do once');

    my @warned;
    local $SIG{__WARN__} = sub { push @warned, $_[0] };
    like(outcome(\&Image::Pixels::decode_file, undef), qr/\Adied: cannot read : /, 'undef is no path, and no path names no file');
    is(scalar @warned, 1, 'and is warned of once');
    like(outcome(\&Image::Pixels::decode_file, ''), qr/\Adied: cannot read : /, 'as the empty one names none');
}

# ---- a scalar that is fetched when it is read ------------------------------ #

{
    my $fewer = outcome(\&Image::Pixels::decode, $png, most => 14);
    isnt($plain, $fewer, 'the most pixels changes the answer');

    # A capture variable keeps the flags of its last reading, so it is read
    # as undef first.
    my $stale = sub { 'x' =~ /x|(y)/ or die 'the pattern did not match'; my $read = $1; return };
    $stale->();
    $png =~ /\A(.*)\z/s or die 'the pattern did not match';
    is(outcome(\&Image::Pixels::decode, $1), $plain, 'a picture given in $1 is a picture');
    $stale->();
    $png =~ /\A(.*)\z/s or die 'the pattern did not match';
    is(outcome(\&Image::Pixels::info, $1), outcome(\&Image::Pixels::info, $png), 'and is told of as one');
    $stale->();
    '14 pixels' =~ /(\d+)/ or die 'the pattern did not match';
    is(outcome(\&Image::Pixels::decode, $png, most => $1), $fewer, 'and a number given in $1 is that number');
    $stale->();
    'the most of them' =~ /(most)/ or die 'the pattern did not match';
    is(outcome(\&Image::Pixels::decode, $png, $1 => 14), $fewer, 'as a name given in $1 is that name');
    $stale->();
    "at $png_at" =~ /at (.*)/ or die 'the pattern did not match';
    is(outcome(\&Image::Pixels::decode_file, $1), $plain, 'and a path given in $1 is that path');

    # A piece of a string given as an argument is fetched when it is read too.
    my $line = "four$png";
    is(outcome(\&Image::Pixels::decode, substr($line, 4)), $plain, 'a picture cut from a string with substr is a picture');
    is(outcome(\&Image::Pixels::decode, $png, most => substr('14 pixels', 0, 2)), $fewer, 'as a number cut from one is a number');
    is(outcome(\&Image::Pixels::decode_file, substr("at $png_at", 3)), $plain, 'and a path cut from one is a path');
}

# ---- the same scalar in two places ---------------------------------------- #

{
    # A tied scalar that gives a longer string each time it is read moves its
    # bytes at each read. Given as two arguments at once, the first read must
    # not be left pointing at what the second let go of.
    my $grows = 'Image::Pixels::Grows';
    {
        no strict 'refs';
        *{"${grows}::TIESCALAR"} = sub { return bless { reads => 0 }, $_[0] };
        *{"${grows}::FETCH"}     = sub { my $n = $_[0]{reads}++; return ('1' x 4) . ('0' x (40000 * $n)) };
    }
    my $both;
    tie $both, $grows;
    like(outcome(\&Image::Pixels::decode, $both, most => $both), $not_most,
        'one tied scalar read twice is two values, each of them whole: the second is too long to be a number');
    is(tied($both)->{reads}, 2, 'and it was read twice, once for each place');
    untie $both;

    # Reading one argument may run code that changes another. Every argument
    # is read before any is used, so the other is used as that code left it.
    my $moved = $png;
    my $late;
    tie $late, $runs, sub {
        $moved = $gif . ('.' x 200_000);
        substr($moved, length $gif) = '';
        return 1000;
    };
    is(outcome(\&Image::Pixels::decode, $moved, most => $late), outcome(\&Image::Pixels::decode, $gif, most => 1000),
        'a picture that the reading of the number replaced is read as it was left');
    untie $late;

    my $where = $png_at;
    tie $late, $runs, sub {
        $where = $gif_at . ('.' x 200_000);
        substr($where, length $gif_at) = '';
        return 1000;
    };
    is(outcome(\&Image::Pixels::decode_file, $where, most => $late), outcome(\&Image::Pixels::decode_file, $gif_at, most => 1000),
        'and a path that it replaced names the file it was left naming');
    untie $late;
}

# ---- an object that turns itself into a string ---------------------------- #

{
    my $picture = bless { text => $png, said => 0 }, $stood;
    is(outcome(\&Image::Pixels::decode, $picture), $plain, 'a picture may be an object that turns itself into a string');
    is($picture->{said}, 1, 'which it is asked to do once');

    $picture = bless { text => $png, said => 0 }, $stood;
    is(outcome(\&Image::Pixels::info, $picture), outcome(\&Image::Pixels::info, $png), 'and may be told of as one');
    is($picture->{said}, 1, 'after being asked once');

    my $number = bless { text => '15', said => 0 }, $stood;
    like(outcome(\&Image::Pixels::decode, $png, most => $number), $not_most, 'a number may not: a reference is not one');
    is($number->{said}, 0, 'and it is not asked');
}

done_testing;
