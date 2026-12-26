#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use Fcntl qw(O_WRONLY O_CREAT O_EXCL);
use File::Temp ();
use POSIX ();
use Image::Pixels qw(decode decode_file encode encode_file);

# encode_file: a picture written to a file. The picture is packed whole, then
# written to a new file beside the path, which is renamed to the path when
# all of it is there. So what is held here is that a file is the picture, and
# that when a file cannot be written the directory is left as it was.

eval { alarm 300 };

my %words     = Image::Pixels::_errors();
my $no_memory = $words{IMGPIX_E_MEMORY};
my $dir       = File::Temp::tempdir(CLEANUP => 1);

sub said {
    my ($code, @given) = @_;
    my @got;
    unless (eval { @got = $code->(@given); 1 }) {
        (my $why = "died: $@") =~ s{ at \S+ line \d+\.\n\z}{};
        return $why;
    }
    return join ' ', 'gave', map { defined $_ ? unpack 'H*', $_ : 'undef' } @got;
}

sub slurp {
    my ($path) = @_;
    open my $in, '<:raw', $path or die "cannot read $path: $!";
    local $/;
    my $bytes = <$in>;
    close $in;
    return $bytes // '';
}

sub spit {
    my ($path, $bytes) = @_;
    open my $out, '>:raw', $path or die "cannot write $path: $!";
    print {$out} $bytes;
    close $out or die "cannot write $path: $!";
    return;
}

# Everything in a directory, by name.
sub held {
    my ($where) = @_;
    opendir my $handle, $where or die "cannot read $where: $!";
    my @names = sort grep { !/\A\.\.?\z/ } readdir $handle;
    closedir $handle;
    return join ' ', @names;
}

# The system's own words for a reason.
sub reason { my ($number) = @_; local $! = $number; return "$!" }

my $small = decode_file('t/data/smoke/smoke.png') or die 'the small picture is not drawn';
my $other = { width => 3, height => 2, rgba => join '', map { pack 'C4', $_ * 40, 255 - $_ * 40, $_, 255 } 0 .. 5 };

# ---- a file --------------------------------------------------------------------

{
    my $path = "$dir/a.png";
    my @got  = encode_file($path, $small);
    is(scalar @got, 0, 'encode_file answers nothing');
    is(slurp($path), encode($small, format => 'png'), 'the file holds the bytes that encode gives for the same picture');
    is_deeply(decode_file($path), $small, 'and is read back as the picture');
    is(held($dir), 'a.png', 'nothing is left beside it');

    encode_file($path, $other);
    is_deeply(decode_file($path), { %$other, format => 'png', meta => {} }, 'written again, the file that was there is replaced by the new picture');
    is(held($dir), 'a.png', 'and still nothing is left beside it');

    spit("$dir/notes.png", 'not a picture at all');
    encode_file("$dir/notes.png", $small);
    is_deeply(decode_file("$dir/notes.png"), $small, 'a file that was no picture is replaced as well');
}

# ---- the kind, by the path's ending and by name --------------------------------

{
    encode_file("$dir/B.PNG", $small);
    is_deeply(decode_file("$dir/B.PNG"), $small, 'an ending in large letters names the same kind');
    encode_file("$dir/c.PnG", $small);
    is(slurp("$dir/c.PnG"), slurp("$dir/B.PNG"), 'and so does one in both sizes');
    encode_file("$dir/d.tar.png", $small);
    ok(-s "$dir/d.tar.png", 'the ending is what follows the last dot');
    my $before = held($dir);

    for my $name ('e', 'e.', 'e.dat', 'e.png.bak', 'e.pngx', 'png') {
        is(said(\&encode_file, "$dir/$name", $small), "died: encode_file: $dir/$name does not end as a picture's file does, and no format was given",
            "$name does not end as a picture's file does, and needs a format");
    }
    is(held($dir), $before, 'and none of those made anything');

    # Every ending that names a kind names one that is written.
    my @other;
    for my $ending ([ png => 'png' ], [ jpg => 'jpeg' ], [ jpeg => 'jpeg' ], [ gif => 'gif' ], [ bmp => 'bmp' ], [ webp => 'webp' ], [ WEBP => 'webp' ]) {
        encode_file("$dir/k.$ending->[0]", $small);
        my $read = decode_file("$dir/k.$ending->[0]") || {};
        push @other, ".$ending->[0] made a " . ($read->{format} // 'nothing') if ($read->{format} // '') ne $ending->[1];
        unlink "$dir/k.$ending->[0]" or die "cannot remove $dir/k.$ending->[0]: $!";
    }
    is_deeply(\@other, [], 'each of the six endings names a kind that is written: .png, .jpg and .jpeg, .gif, .bmp and .webp');
    is(held($dir), $before, 'and with those taken away again the directory holds what it held');

    encode_file("$dir/e.dat", $small, format => 'png');
    is_deeply(decode_file("$dir/e.dat"), $small, 'a path with some other ending is written when the kind is named');
    encode_file("$dir/f", $small, format => 'png');
    is_deeply(decode_file("$dir/f"), $small, 'and so is one with no ending');
    encode_file("$dir/g.jpg", $small, format => 'png');
    is(substr(slurp("$dir/g.jpg"), 0, 8), "\x89PNG\r\n\x1a\n", 'where both are there it is the name that counts and not the ending');
    encode_file("$dir/g.png", $small, format => 'webp');
    is(substr(slurp("$dir/g.png"), 0, 4) . substr(slurp("$dir/g.png"), 8, 4), 'RIFFWEBP', 'either way round: a path that ends as a PNG does is a WebP where that is the name');
    is(said(\&encode_file, "$dir/h.png", $small, format => 'jpg'), "died: encode_file does not know the format 'jpg'", 'and jpg, which is an ending, is no name');
    is(said(\&encode_file, "$dir/h.png", $small, quality => 9), 'died: encode_file: a png has no use for quality', 'a PNG has no use for a quality here either');
    ok(!-e "$dir/h.png", 'and nothing was made by those');
}

# ---- what stops a file being written -------------------------------------------

{
    my $before = held($dir);
    is(said(\&encode_file, "$dir/none/a.png", $small), "died: cannot write $dir/none/a.png: " . reason(POSIX::ENOENT()),
        'a directory that is not there cannot be written in, and the reason is the system\'s own');
    is(held($dir), $before, 'and nothing is made');

    mkdir "$dir/sub.png" or die "cannot make $dir/sub.png: $!";
    like(said(\&encode_file, "$dir/sub.png", $small), qr/\Adied: cannot write \Q$dir\E\/sub\.png: \S/, 'a path that is a directory is not written over');
    ok(-d "$dir/sub.png", 'and the directory is still one');
    is(held($dir), "$before sub.png", 'with the new file that was made beside it taken away');
    is(held("$dir/sub.png"), '', 'and nothing put in it');

    like(said(\&encode_file, "$dir/sub.png/", $small, format => 'png'), qr/\Adied: cannot write \Q$dir\E\/sub\.png\/: \S/, 'nor is a path that ends in a stroke a file');
    is(held("$dir/sub.png"), '', 'and nothing is left in the directory it names');

    like(said(\&encode_file, '', $small, format => 'png'), qr/\Adied: cannot write : \Q@{[ reason(POSIX::ENOENT()) ]}\E\z/, 'no path names no file');
    {
        my @warned;
        local $SIG{__WARN__} = sub { push @warned, $_[0] };
        like(said(\&encode_file, undef, $small, format => 'png'), qr/\Adied: cannot write : /, 'and undef is no path');
        is(scalar @warned, 1, 'which is warned of once');
    }

    is(said(\&encode_file, "$dir/z\0.png", $small), 'died: cannot write a path with a zero byte in it', 'a path with a zero byte in it is refused');
    is(said(\&encode_file, "$dir/z.png\0", $small), 'died: cannot write a path with a zero byte in it', 'wherever the byte is');
    like(said(\&encode_file, "$dir/z\x{263a}.png", $small), qr/\Adied: Wide character /, 'a path is bytes: a character above 255 is none');
    is(said(\&encode_file, ["$dir/z.png"], $small), 'died: a reference is not bytes', 'and neither is a reference');
    is(held($dir), "$before sub.png", 'and none of those made anything');

  SKIP: {
        skip 'no leave is taken away here', 3 if $^O eq 'MSWin32';
        mkdir "$dir/closed" or die "cannot make $dir/closed: $!";
        chmod 0555, "$dir/closed" or die "cannot close $dir/closed: $!";
        # The system is asked first, by perl, to make a new file there in
        # the way the writer makes its own. Where it makes one, as it does
        # for root and for anyone a system lets past the leaves of a
        # directory, nothing was closed and there is nothing to hold the
        # writer to. Where it does not, the reason it gives is the one the
        # writer has to give, and that is not the same on every system:
        # there is one that says the file is there already, of a file that
        # is not, so that reason is taken as well.
        my $refusal;
        if (sysopen my $made, "$dir/closed/a.png.asked", O_WRONLY | O_CREAT | O_EXCL) {
            close $made;
            unlink "$dir/closed/a.png.asked";
        } else {
            $refusal = $! + 0;
        }
        unless (defined $refusal) {
            chmod 0755, "$dir/closed";
            unlink "$dir/closed/a.png.asked";
            rmdir "$dir/closed";
            skip 'the one who runs this may write where the leave to was taken away', 3;
        }
        my %reasons = map { reason($_) => 1 } $refusal, POSIX::EACCES(), POSIX::EEXIST();
        my $either  = join '|', map { quotemeta } sort keys %reasons;
        like(said(\&encode_file, "$dir/closed/a.png", $small), qr/\Adied: cannot write \Q$dir\E\/closed\/a\.png: (?:$either)\z/,
            'a directory that may not be written in is not, and the reason is the system\'s own');
        is(held("$dir/closed"), '', 'and nothing is made in it');
        chmod 0755, "$dir/closed";
        ok(rmdir("$dir/closed"), 'so that it can be taken away empty');
    }
    rmdir "$dir/sub.png" or die "cannot remove $dir/sub.png: $!";
}

# ---- the new file's name is taken ----------------------------------------------

{
    spit("$dir/k.png.writing", 'left by a writer that never finished');
    encode_file("$dir/k.png", $small);
    is_deeply(decode_file("$dir/k.png"), $small, 'where the name of the new file is taken another is tried, and the picture is written');
    is(slurp("$dir/k.png.writing"), 'left by a writer that never finished', 'and what had the name is left as it was');
    ok(!-e "$dir/k.png.writing.1", 'with nothing of the second name left behind');
    unlink "$dir/k.png.writing";
}

# ---- a link --------------------------------------------------------------------

SKIP: {
    spit("$dir/elsewhere.txt", 'what the link points at');
    skip 'no links are made here', 3 unless eval { symlink "$dir/elsewhere.txt", "$dir/link.png" };
    encode_file("$dir/link.png", $small);
    ok(!-l "$dir/link.png", 'a path that is a link is replaced by the file');
    is_deeply(decode_file("$dir/link.png"), $small, 'which is the picture');
    is(slurp("$dir/elsewhere.txt"), 'what the link points at', 'and the file the link pointed at is as it was');
}

# ---- who may read it ------------------------------------------------------------

SKIP: {
    skip 'a file has no such leaves here', 2 if $^O eq 'MSWin32';
    # What the mask allows is asked of the system, by a file perl makes
    # beside the picture with every leave to read and write. That is 0640
    # under 027 and 0666 under none where the mask is all there is. Where
    # a directory gives its own leaves to what is made in it, the mask is
    # passed over, and the two files have those leaves.
    my $leaves = sub {
        my ($mask, $name) = @_;
        my $was = umask $mask;
        sysopen my $asked, "$dir/$name.asked", O_WRONLY | O_CREAT | O_EXCL, 0666 or die "cannot make $dir/$name.asked: $!";
        close $asked;
        encode_file("$dir/$name", $small);
        umask $was;
        return map { sprintf '%04o', (stat "$dir/$_")[2] & 07777 } $name, "$name.asked";
    };
    my ($written, $allowed) = $leaves->(027, 'm.png');
    is($written, $allowed, "a file is made with every leave to read and write that the mask of the process allows: $allowed under 027");
    ($written, $allowed) = $leaves->(0, 'n.png');
    is($written, $allowed, "and $allowed under none");
}

# ---- a path, however it is held --------------------------------------------------

{
    my $long = "$dir/p.png";
    utf8::upgrade($long);
    encode_file($long, $small);
    is_deeply(decode_file("$dir/p.png"), $small, 'a path held in the longer form names the same file');
    ok(utf8::is_utf8($long), 'and the caller\'s own string is left in the form it was in');

    require overload;
    # The class is given its text before anything is blessed into it. A
    # perl before 5.18 marks an object as having one when it is blessed, and
    # one that was blessed first is a plain reference to it ever after.
    overload::OVERLOAD('Image::Pixels::APath', '""' => sub { $_[0]{asked}++; $_[0]{text} }, fallback => 1);
    my $object = bless { text => "$dir/q.png", asked => 0 }, 'Image::Pixels::APath';
    encode_file($object, $small);
    is_deeply(decode_file("$dir/q.png"), $small, 'a path may be an object that turns itself into a string');
    is($object->{asked}, 1, 'which it is asked to do once');
}

# ---- names and values, and the picture -------------------------------------------

like(said(\&encode_file), qr/\Adied: Usage: Image::Pixels::encode_file\(path, picture, \.\.\.\)/, 'a path and a picture must be given');
like(said(\&encode_file, "$dir/r.png"), qr/\Adied: Usage: Image::Pixels::encode_file\(path, picture, \.\.\.\)/, 'a path alone is not enough');
is(said(\&encode_file, "$dir/r.png", $small, 'format'), 'died: encode_file takes name and value pairs', 'a name with no value is refused');
is(said(\&encode_file, "$dir/r.png", $small, formt => 'png'), "died: encode_file does not know 'formt'", 'and a name it does not know, by name');
is(said(\&encode_file, "$dir/r.png", 'a picture'), 'died: encode_file: a picture is a hash of width, height and rgba', 'what is no picture is said to be none, under this function\'s name');
is(said(\&encode_file, "$dir/r.png", { %$small, rgba => 'xyz' }), 'died: encode_file: rgba is 3 bytes, which is not four for each of 5 by 3 pixels',
    'and pixels that are not the picture\'s are counted');
is(said(\&encode_file, "$dir/r.png", { %$small, width => 0 }), 'died: encode_file: width is a whole number from 1 to 4294967295', 'as a side that is none is');
ok(!-e "$dir/r.png", 'and nothing was made by any of those');

# ---- memory that runs out --------------------------------------------------------

{
    my $path = "$dir/s.png";
    Image::Pixels::_allocator_hook(-1);
    encode_file($path, $other);
    my ($calls, $live) = (Image::Pixels::_allocator_calls(), Image::Pixels::_allocator_live());
    Image::Pixels::_allocator_restore();
    is_deeply(decode_file($path), { %$other, format => 'png', meta => {} }, 'from memory that came full of a pattern, the file is the picture');
    is($live, 0, "and all that was asked for is given back, in $calls askings");
    unlink $path or die "cannot remove $path: $!";

    my $before = held($dir);
    my (@wrong, @kept, @left);
    for my $room (0 .. $calls - 1) {
        Image::Pixels::_allocator_hook($room);
        my $got  = said(\&encode_file, $path, $other);
        my $held = Image::Pixels::_allocator_live();
        Image::Pixels::_allocator_restore();
        push @wrong, "after $room: $got" unless $got eq "died: $no_memory";
        push @kept, "after $room: $held" if $held;
        push @left, "after $room: " . held($dir) if held($dir) ne $before;
    }
    is_deeply(\@wrong, [], "with memory for fewer than its $calls askings it dies with the words for no memory");
    is_deeply(\@kept, [], 'and each time nothing is left held');
    is_deeply(\@left, [], 'and no file is left, whole or in part');
}
is(Image::Pixels::_allocator_live(), 0, 'and afterwards no allocator is left in the place of the system\'s');

done_testing;
