#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use Errno ();
use File::Temp ();
use Image::Pixels qw(decode decode_file);

# decode_file reads a file whole and draws it. What it is given may not be a
# file, may not be there, may not be for this user to read, and may be longer
# than any one piece it is read in. Each refusal names the path and gives the
# system's own reason.

eval { alarm 300 };

my $scratch = File::Temp::tempdir(CLEANUP => 1);
my $dir     = 't/data/pictures';

sub slurp {
    my ($path) = @_;
    open my $in, '<:raw', $path or die "cannot read $path: $!";
    local $/;
    my $bytes = <$in>;
    close $in;
    return $bytes // '';
}

sub spew {
    my ($path, $bytes) = @_;
    open my $out, '>:raw', $path or die "cannot write $path: $!";
    print {$out} $bytes;
    close $out or die "cannot write $path: $!";
    return $path;
}

# The system's words for one of its reasons, as this perl prints them.
sub reason {
    my ($number) = @_;
    local $! = $number;
    return "$!";
}

# A picture as one string, whatever is in it: a hash by its names in their
# order, a list by its things in theirs, and bytes as they are spelt in hex.
sub flat {
    my ($thing) = @_;
    return 'undef' unless defined $thing;
    return '[' . join(',', map { flat($_) } @$thing) . ']' if ref $thing eq 'ARRAY';
    return '{' . join(',', map { "$_=" . flat($thing->{$_}) } sort keys %$thing) . '}' if ref $thing eq 'HASH';
    return unpack 'H*', $thing;
}

# What decode_file says: 'drawn' and the picture, 'undef', or its last words.
sub answered {
    my @given = @_;
    my $got;
    return $@ unless eval { $got = decode_file(@given); 1 };
    return defined $got ? $got : 'undef';
}

my $jpeg  = slurp("$dir/jpeg-plain.jpg");
my $drawn = decode($jpeg);
is(ref $drawn, 'HASH', 'there is a small JPEG to try with');

# ---- what cannot be read --------------------------------------------------- #

{
    my $absent = "$scratch/no-such-file.jpg";
    my $said   = answered($absent);
    like($said, qr/\Acannot read \Q$absent\E: \Q${\ reason(Errno::ENOENT) }\E at /, 'a file that is not there: the path, and the system\'s reason');
    like($said, qr/ at \S*40-file\.t line \d+\.$/, 'said of the line that asked');

    $said = answered("$scratch/no-such-directory/picture.jpg");
    like($said, qr/\Acannot read \Q$scratch\E\/no-such-directory\/picture\.jpg: \Q${\ reason(Errno::ENOENT) }\E at /, 'a file in a directory that is not there');

    spew("$scratch/plain.jpg", $jpeg);
    $said = answered("$scratch/plain.jpg/picture.jpg");
    like($said, qr/\Acannot read \Q$scratch\E\/plain\.jpg\/picture\.jpg: \S/, 'a file inside what is a file: the path, and a reason');
}

SKIP: {
    skip 'this system cannot tell a file from what is not one', 3 unless Image::Pixels::_tells_files();
    my $said = answered($scratch);
    like($said, qr/\Acannot read \Q$scratch\E: \Q${\ reason(Errno::EISDIR) }\E at /, 'a directory: the path, and that it is one');
    like(answered('.'), qr/\Acannot read \.: \Q${\ reason(Errno::EISDIR) }\E at /, 'the directory this is run in');
    like(answered("$scratch/"), qr/\Acannot read \Q$scratch\E\/: \Q${\ reason(Errno::EISDIR) }\E at /, 'and one named with a stroke after it');
}

SKIP: {
    my $shut = spew("$scratch/shut.jpg", $jpeg);
    chmod 0000, $shut or skip 'a file cannot be shut here', 2;
    my $opens = open my $try, '<', $shut;
    close $try if $opens;
    if ($opens) {
        chmod 0600, $shut;
        skip 'a file that is shut is read all the same here, as it is by root', 2;
    }
    my $said = answered($shut);
    chmod 0600, $shut;
    like($said, qr/\Acannot read \Q$shut\E: \Q${\ reason(Errno::EACCES) }\E at /, 'a file there is no leave to read: the path, and that there is none');
    is_deeply(answered($shut), $drawn, 'and with leave it is the picture');
}

# A picture is a file with an end. A device may have none, and a pipe that
# nobody writes to would hold the call for ever. An alarm stands by in case
# one of them is opened after all, and nothing is set to catch it: perl
# would not run what caught it until the reading returned, which is the very
# thing that would not happen. Uncaught, it ends the test there and then,
# which fails, where it would have hung.
SKIP: {
    skip 'no /dev/zero here, or no way to tell a device from a file', 1
        unless -c '/dev/zero' && Image::Pixels::_tells_files();
    alarm 20;
    my $endless = answered('/dev/zero');
    alarm 300;
    like($endless, qr/\Acannot read \/dev\/zero: \Q${\ reason(Errno::EINVAL) }\E at /, 'a device with no end is not read');
}
SKIP: {
    skip 'no /dev/null here, or no way to tell a device from a file', 1
        unless -c '/dev/null' && Image::Pixels::_tells_files();
    like(answered('/dev/null'), qr/\Acannot read \/dev\/null: \Q${\ reason(Errno::EINVAL) }\E at /, 'nor is one with nothing in it taken for an empty file');
}
SKIP: {
    my $pipe = "$scratch/pipe";
    skip 'no named pipes here, or no way to tell one from a file', 1
        unless Image::Pixels::_tells_files() && eval { require POSIX; POSIX::mkfifo($pipe, 0600) } && -p $pipe;
    alarm 20;
    my $waited = answered($pipe);
    alarm 300;
    like($waited, qr/\Acannot read \Q$pipe\E: \Q${\ reason(Errno::EINVAL) }\E at /, 'a pipe that nobody writes to is not waited for');
}

# ---- what is read ------------------------------------------------------------ #

is_deeply(answered("$scratch/plain.jpg"), $drawn, 'a file that holds a picture is the picture');
is_deeply(answered(spew("$scratch/with a space and 'quotes'.jpg", $jpeg)), $drawn, 'whatever is in its name');
is_deeply(answered(spew("$scratch/no-ending", $jpeg)), $drawn, 'and whatever its name ends with, or does not: a file is told by its bytes');
is_deeply(answered(spew("$scratch/misnamed.png", $jpeg)), $drawn, 'even when its name says another kind');
is(answered(spew("$scratch/empty.jpg", '')), 'undef', 'an empty file is no picture, and is not a mistake');
is(answered(spew("$scratch/words.jpg", "not a picture\n")), 'undef', 'nor is a file of words');

SKIP: {
    my $link = "$scratch/link.jpg";
    skip 'no links by name here', 3 unless eval { symlink "$scratch/plain.jpg", $link } && -l $link;
    is_deeply(answered($link), $drawn, 'a link to a picture is read as the picture');
    my $nowhere = "$scratch/nowhere.jpg";
    skip 'the second link was not made', 2 unless eval { symlink "$scratch/gone.jpg", $nowhere } && -l $nowhere;
    like(answered($nowhere), qr/\Acannot read \Q$nowhere\E: \Q${\ reason(Errno::ENOENT) }\E at /, 'a link to nothing is a file that is not there');
    my $to_dir = "$scratch/to-directory";
    skip 'the third link was not made, or a directory cannot be told', 1
        unless Image::Pixels::_tells_files() && eval { symlink $scratch, $to_dir } && -l $to_dir;
    like(answered($to_dir), qr/\Acannot read \Q$to_dir\E: \Q${\ reason(Errno::EISDIR) }\E at /, 'and a link to a directory is a directory');
}

# A path is bytes. One with bytes above 127 in it names the file those bytes
# name, however perl happens to hold the string.
SKIP: {
    my $named = "$scratch/caf\xC3\xA9.jpg";
    skip 'a name with bytes above 127 cannot be made here', 3 unless eval { spew($named, $jpeg); 1 } && -f $named;
    is_deeply(answered($named), $drawn, 'a path with bytes above 127 in it names the file those bytes name');
    my $long = $named;
    utf8::upgrade($long);
    is_deeply(answered($long), $drawn, 'and so it does when perl holds it in its longer form');
    my $decoded = "$scratch/caf\x{E9}.jpg";
    like(answered($decoded), qr/\Acannot read \Q$decoded\E: \S/, 'the same name as characters is other bytes, and another file, which is not there');
}

# ---- longer than a piece ----------------------------------------------------- #

# A file is read 64 KiB at a time into room that grows. Comments put in
# before a JPEG's picture change no pixel of it, so the same picture can be
# made any length: one byte short of a piece, exactly one, one over, and the
# same round the two sizes the room next grows to. The comments are read
# too, as what the file says beside its pixels, and each of them is found.
{
    # $bytes with comments added to make it exactly $length long.
    my $padded = sub {
        my ($bytes, $length) = @_;
        my $more = $length - length $bytes;
        die "cannot pad by $more" if $more < 4;
        my $comments = '';
        while ($more > 0) {
            my $take = $more > 65537 ? 65537 : $more;
            $take -= 4 if $more - $take > 0 && $more - $take < 4;
            $comments .= "\xFF\xFE" . pack('n', $take - 2) . ('c' x ($take - 4));
            $more -= $take;
        }
        return substr($bytes, 0, 2) . $comments . substr($bytes, 2);
    };

    my (@wrong, @sizes);
    for my $piece (65536, 196608, 458752) {
        for my $length ($piece - 1, $piece, $piece + 1) {
            my $bytes = $padded->($jpeg, $length);
            my $path  = spew("$scratch/long-$length.jpg", $bytes);
            push @sizes, -s $path;
            my $from_file  = answered($path);
            my $from_bytes = decode($bytes);
            push @wrong, "$length bytes: " . (ref $from_file ? 'another picture' : $from_file)
                unless ref $from_file eq 'HASH' && ref $from_bytes eq 'HASH'
                    && flat($from_file) eq flat($from_bytes)
                    && flat({ %$from_bytes, meta => $drawn->{meta} }) eq flat($drawn)
                    && @{ $from_bytes->{meta}{text} || [] } == (() = $bytes =~ /\xFF\xFE..c/sg);
            unlink $path;
        }
    }
    is_deeply(\@sizes, [ 65535, 65536, 65537, 196607, 196608, 196609, 458751, 458752, 458753 ], 'the same JPEG is written at nine lengths, round each size the room it is read into has');
    is_deeply(\@wrong, [], 'and is the same picture at every one of them, from its file and from its bytes');

    # And what is no picture at those lengths is no picture, with nothing
    # left held whichever way the reading went.
    my (@not_undef, @held);
    for my $length (1, 65535, 65536, 65537, 196608, 196609, 500000) {
        my $path = spew("$scratch/junk-$length", 'j' x $length);
        Image::Pixels::_allocator_hook(-1);
        my $got  = answered($path);
        my $left = Image::Pixels::_allocator_live();
        Image::Pixels::_allocator_restore();
        push @not_undef, "$length: $got" unless $got eq 'undef';
        push @held, "$length: $left" if $left != 0;
        unlink $path;
    }
    is_deeply(\@not_undef, [], 'a file of one letter over and over is no picture at any length');
    is_deeply(\@held, [], 'and the room it was read into is given back');
}

# ---- nothing is left held when a file is refused ---------------------------- #

{
    Image::Pixels::_allocator_hook(-1);
    my @said = (answered("$scratch/no-such-file.jpg"), answered($scratch), answered("$scratch/plain.jpg", most => 1));
    my $left = Image::Pixels::_allocator_live();
    Image::Pixels::_allocator_restore();
    like($said[2], qr/\Amore pixels than were allowed, or no memory for them at /, 'a file with more pixels than are allowed is refused in words');
    is($left, 0, 'and after a file that is not there, a directory and a picture too large, nothing is left held');
    is_deeply(answered("$scratch/plain.jpg", most => $drawn->{width} * $drawn->{height}), $drawn, 'the same file is the picture when its pixels are allowed');
}

done_testing;
