use 5.010;
use strict;
use warnings;
use Picture::Lock;

# The locked files that ship as t/data/locked-*.piclock beside the one of
# Phase 12, and how each is made: one of every kind there is besides a
# directory locked with one picture. The two that hold one file and were
# made before a file kept its name are made with no name, as they were, and
# the last holds a file that keeps its name. They are made with nothing
# drawn, so
# that the same bytes come out at every run, on every machine. A test holds
# what this version writes against the files that ship, and every later
# version must still open them.
#
# What comes back is a list of cases. Each has a name, the file it ships as,
# what it holds, the words that open it, and made, which is given an empty
# directory to work in and gives back the locked file's bytes.

sub kept_png { my ($width, $height, $rest) = @_; return "\x89PNG\r\n\x1a\n" . pack('N a4 N N', 13, 'IHDR', $width, $height) . $rest }

sub kept_put {
    my ($path, $bytes, $mode, $time) = @_;
    open my $out, '>:raw', $path or die "cannot write $path: $!\n";
    print {$out} $bytes;
    close $out or die "cannot write $path: $!\n";
    chmod $mode, $path or die "cannot set the mode of $path: $!\n";
    utime $time, $time, $path or die "cannot set the time of $path: $!\n";
    return;
}

sub kept_slurp {
    my ($path) = @_;
    open my $in, '<:raw', $path or die "cannot read $path: $!\n";
    local $/;
    my $bytes = <$in>;
    return $bytes // '';
}

# One lock with every byte it would have drawn given to it.
sub kept_locked {
    my ($seed, @words) = @_;
    Picture::Lock::_random_script(join '', map { chr(($_ * 37 + $seed) % 256) } 0 .. 399);
    my $made = eval { Picture::Lock->lock(@words, memory => 8192, passes => 1, lanes => 1) };
    my $why  = $@;
    Picture::Lock::_random_fails(0);
    die $why unless defined $made;
    return $made;
}

sub kept_kinds {
    my $harbour = kept_png(1920, 1080, 'a harbour');
    my $cat     = kept_png(800, 600, 'a cat');
    my $map     = kept_png(1600, 900, 'a map');
    my $five    = [ [ 412, 96 ], [ 1310, 540 ], [ 88, 901 ], [ 960, 333 ], [ 1702, 77 ] ];
    my @on      = ([ [ 412, 96 ], [ 1310, 540 ], [ 88, 901 ] ], [ [ 40, 60 ], [ 300, 220 ] ], [ [ 700, 410 ], [ 150, 135 ], [ 1030, 567 ], [ 886, 195 ] ]);
    my @three   = ({ image_bytes => $harbour, clicks => $on[0] }, { image_bytes => $cat, clicks => $on[1] }, { image_bytes => $map, clicks => $on[2] });
    my @run     = map { @$_ } @on;
    my $notes   = join '', map { "line $_ of the notes that were kept\n" } 1 .. 40;
    my $bytes   = "kept as bytes: \0 and \xff and the rest of them";

    my $file_made = sub {
        my ($seed, @with) = @_;
        return sub {
            my ($dir) = @_;
            kept_put("$dir/notes.txt", $notes, 0640, 1_700_000_005);
            kept_locked($seed, file => "$dir/notes.txt", to => "$dir/made", @with);
            return kept_slurp("$dir/made");
        };
    };
    return (
        {
            name => 'one file, one picture', file => 't/data/locked-file.piclock', holds => 'file', inside => 0,
            opens => [ image_bytes => $harbour, clicks => $five ], bytes => $notes, mode => 0640, mtime => 1_700_000_005,
            pictures => [ [ 5, 13 ] ],
            made => $file_made->(1, image_bytes => $harbour, clicks => $five, name => ''),
        },
        {
            name => 'bytes, one picture and a passphrase', file => 't/data/locked-bytes.piclock', holds => 'bytes', inside => 0,
            opens => [ image_bytes => $harbour, clicks => $five, passphrase => 'a passphrase' ], bytes => $bytes,
            pictures => [ [ 5, 13 ] ],
            made => sub { kept_locked(2, data => $bytes, image_bytes => $harbour, clicks => $five, passphrase => 'a passphrase') },
        },
        {
            name => 'a directory, three pictures', file => 't/data/locked-set.piclock', holds => 'directory', inside => 0,
            opens => [ pictures => \@three ], tree => { 'hello.txt' => "hello\n", 'sub/deep.txt' => 'deep' },
            pictures => [ [ 3, 13 ], [ 2, 13 ], [ 4, 13 ] ],
            made => sub {
                my ($dir) = @_;
                mkdir "$dir/tree" or die "cannot make $dir/tree: $!\n";
                mkdir "$dir/tree/sub" or die "cannot make $dir/tree/sub: $!\n";
                kept_put("$dir/tree/hello.txt", "hello\n", 0644, 1_700_000_001);
                kept_put("$dir/tree/sub/deep.txt", 'deep', 0600, 1_700_000_003);
                chmod 0700, "$dir/tree/sub" or die "cannot set a mode: $!\n";
                utime 1_700_000_002, 1_700_000_002, "$dir/tree/sub" or die "cannot set a time: $!\n";
                chmod 0755, "$dir/tree" or die "cannot set a mode: $!\n";
                utime 1_700_000_000, 1_700_000_000, "$dir/tree" or die "cannot set a time: $!\n";
                kept_locked(3, directory => "$dir/tree", to => "$dir/made", pictures => \@three);
                return kept_slurp("$dir/made");
            },
        },
        {
            name => 'one file, three pictures inside', file => 't/data/locked-inside.piclock', holds => 'file', inside => 1,
            opens => [ clicks => \@run ], bytes => $notes, mode => 0640, mtime => 1_700_000_005,
            pictures => [ [ 3, 13, length $harbour ], [ 2, 13, length $cat ], [ 4, 13, length $map ] ], inside_bytes => [ $harbour, $cat, $map ],
            made => $file_made->(4, pictures => \@three, bake => 1, name => ''),
        },
        {
            name => 'bytes, one picture inside and a passphrase', file => 't/data/locked-inside-phrase.piclock', holds => 'bytes', inside => 1,
            opens => [ clicks => [ @$five[ 0 .. 3 ] ], passphrase => 'a passphrase' ], bytes => $bytes,
            pictures => [ [ 4, 13, length $harbour ] ], inside_bytes => [ $harbour ],
            made => sub { kept_locked(5, data => $bytes, image_bytes => $harbour, clicks => [ @$five[ 0 .. 3 ] ], passphrase => 'a passphrase', bake => 1) },
        },
        {
            name => 'one file that keeps its name, one picture', file => 't/data/locked-named.piclock', holds => 'file', inside => 0,
            opens => [ image_bytes => $harbour, clicks => $five ], bytes => $notes, mode => 0640, mtime => 1_700_000_005,
            kept_name => 'notes.txt',
            pictures => [ [ 5, 13 ] ],
            made => $file_made->(6, image_bytes => $harbour, clicks => $five),
        },
    );
}

1;
