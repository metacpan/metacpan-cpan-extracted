#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use Errno ();
use File::Temp ();
use Image::Pixels qw(metadata metadata_file);

# metadata_file reads a file whole and finds what it says beside its pixels.
# The file is read as decode_file reads one, by the same lines of the
# engine, so what t/40-file.t holds decode_file to is held here in less
# detail: what is given may not be a file, may not be there, may not be for
# this user to read, and may be longer than any one piece it is read in.
# Each refusal names the path and gives the system's own reason.

eval { alarm 300 };

my $scratch = File::Temp::tempdir(CLEANUP => 1);
my $dir     = 't/data/meta';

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

# What metadata_file says: what it found, 'undef', or its last words.
sub answered {
    my @given = @_;
    my $got;
    return $@ unless eval { $got = metadata_file(@given); 1 };
    return defined $got ? $got : 'undef';
}

my $jpeg  = slurp("$dir/jpeg-all.jpg");
my $found = metadata($jpeg);
is(join(' ', sort keys %$found), 'exif icc text xmp', 'there is a small JPEG to try with, which says all four things');

# ---- what cannot be read --------------------------------------------------- #

{
    my $absent = "$scratch/no-such-file.jpg";
    my $said   = answered($absent);
    like($said, qr/\Acannot read \Q$absent\E: \Q${\ reason(Errno::ENOENT) }\E at /, 'a file that is not there: the path, and the system\'s reason');
    like($said, qr/ at \S*41-meta-file\.t line \d+\.$/, 'said of the line that asked');
    like(answered("$scratch/no-such-directory/picture.jpg"), qr/\Acannot read \Q$scratch\E\/no-such-directory\/picture\.jpg: \Q${\ reason(Errno::ENOENT) }\E at /,
        'a file in a directory that is not there');
    like(answered("$scratch/a\0b.jpg"), qr/\Acannot read a path with a zero byte in it at /, 'a path with a zero byte in it names no file');
    like(answered([]), qr/\Aa reference is not bytes at /, 'and a reference is not a path');
}

SKIP: {
    skip 'this system cannot tell a file from what is not one', 2 unless Image::Pixels::_tells_files();
    like(answered($scratch), qr/\Acannot read \Q$scratch\E: \Q${\ reason(Errno::EISDIR) }\E at /, 'a directory: the path, and that it is one');
    like(answered('.'), qr/\Acannot read \.: \Q${\ reason(Errno::EISDIR) }\E at /, 'the directory this is run in');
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
    is_deeply(answered($shut), $found, 'and with leave it says what it says');
}

# An alarm stands by in case a device or a pipe is opened after all, as it
# does in t/40-file.t and for the reason given there.
SKIP: {
    skip 'no /dev/zero here, or no way to tell a device from a file', 1
        unless -c '/dev/zero' && Image::Pixels::_tells_files();
    alarm 20;
    my $endless = answered('/dev/zero');
    alarm 300;
    like($endless, qr/\Acannot read \/dev\/zero: \Q${\ reason(Errno::EINVAL) }\E at /, 'a device with no end is not read');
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

is_deeply(answered(spew("$scratch/plain.jpg", $jpeg)), $found, 'a file is read as its bytes are');
is_deeply(answered(spew("$scratch/misnamed.png", $jpeg)), $found, 'whatever kind its name says: a file is told by its bytes');
is(answered(spew("$scratch/empty.jpg", '')), 'undef', 'an empty file is no picture\'s file, and is not a mistake');
is(answered(spew("$scratch/words.jpg", "not a picture\n")), 'undef', 'nor is a file of words');
is_deeply(answered(spew("$scratch/begun.jpg", "\xFF\xD8\xFF")), {}, 'a file that begins as a JPEG and stops is a JPEG that says nothing');

SKIP: {
    my $named = "$scratch/caf\xC3\xA9.jpg";
    skip 'a name with bytes above 127 cannot be made here', 2 unless eval { spew($named, $jpeg); 1 } && -f $named;
    is_deeply(answered($named), $found, 'a path with bytes above 127 in it names the file those bytes name');
    my $long = $named;
    utf8::upgrade($long);
    is_deeply(answered($long), $found, 'and so it does when perl holds it in its longer form');
}

# ---- longer than a piece ----------------------------------------------------- #

# A file is read 64 KiB at a time into room that grows. Comments put into a
# JPEG make it any length, and here each of them is a thing that must be
# found: so the same file is made at lengths round each size the room has,
# and what is found in it is held to what went in.
{
    my (@wrong, @sizes, @held);
    for my $length (65535, 65536, 65537, 196607, 196608, 196609, 458752) {
        my ($more, @comments) = ($length - length $jpeg);
        while ($more > 0) {
            my $take = $more > 65537 ? 65537 : $more;
            $take -= 4 if $more - $take > 0 && $more - $take < 4;
            push @comments, chr(97 + @comments) x ($take - 4);
            $more -= $take;
        }
        my $bytes = substr($jpeg, 0, -2) . join('', map { "\xFF\xFE" . pack('n', 2 + length $_) . $_ } @comments) . "\xFF\xD9";
        my $path  = spew("$scratch/long-$length.jpg", $bytes);
        push @sizes, -s $path;
        my $want = { %$found, text => [ @{ $found->{text} }, map { { keyword => 'Comment', text => $_ } } @comments ] };
        Image::Pixels::_allocator_hook(-1);
        my $got  = answered($path);
        my $left = Image::Pixels::_allocator_live();
        Image::Pixels::_allocator_restore();
        push @wrong, "$length bytes: " . (ref $got ? 'other things' : $got) unless ref $got eq 'HASH' && eq_deeply_quiet($got, $want) && eq_deeply_quiet(metadata($bytes), $want);
        push @held, "$length bytes: $left" if $left != 0;
        unlink $path;
    }
    is_deeply(\@sizes, [ 65535, 65536, 65537, 196607, 196608, 196609, 458752 ], 'the same JPEG is written at seven lengths, round each size the room it is read into has');
    is_deeply(\@wrong, [], 'and at every one of them says what it said and the comments it was padded with, from its file and from its bytes');
    is_deeply(\@held, [], 'with the room it was read into given back');
}

# Whether two answers are the same, without a word said when they are not.
sub eq_deeply_quiet {
    my ($got, $want) = @_;
    return Test::More::eq_hash($got, $want);
}

# ---- nothing is left held when a file is refused ---------------------------- #

{
    Image::Pixels::_allocator_hook(-1);
    my @said = (answered("$scratch/no-such-file.jpg"), answered($scratch), answered("$scratch/words.jpg"));
    my $left = Image::Pixels::_allocator_live();
    Image::Pixels::_allocator_restore();
    is($said[2], 'undef', 'a file of words is read and is no picture\'s file');
    is($left, 0, 'and after a file that is not there, a directory and a file of words, nothing is left held');
}

done_testing;
