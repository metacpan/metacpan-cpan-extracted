use 5.010;
use strict;
use warnings;
use Crypt::Symmetric::Primitives ();

# What every system of the matrix locks, and what each of them must find in
# every other's locked file: one picture, five clicks, and one small tree
# made from bytes, with every mode and every time set by hand. So the tree is
# the same on a 32 bit big-endian machine as on the one this was written on,
# whatever its disk gives a new file.
#
# cross_made makes the tree. cross_seen walks a directory and says what is
# in it, a line for each thing in the order of its names. cross_expected is
# those lines as the tree was meant, from the list below and from no disk.

sub cross_picture { return "\x89PNG\r\n\x1a\n" . pack('N a4 N N', 13, 'IHDR', 1920, 1080) . 'a picture every system has' }
sub cross_clicks  { return [ [ 412, 96 ], [ 1310, 540 ], [ 88, 901 ], [ 960, 333 ], [ 1702, 77 ] ] }
sub cross_wrong   { return [ [ 900, 900 ], [ 1310, 540 ], [ 88, 901 ], [ 960, 333 ], [ 1702, 77 ] ] }

# The tree in the order a locked file has it: a directory, then what is in
# it, by the bytes of the names. d is a directory, f a file and l a link. A
# system that makes no links leaves the link out.
sub cross_tree {
    my ($links) = @_;
    my $big = join '', map { chr(($_ * 7 + ($_ >> 8)) & 255) } 0 .. 199_999;
    return (
        [ d => '',                   0755, 1_700_000_000 ],
        [ f => 'a name with spaces', 0644, 1_700_000_006, "spaces\n" ],
        [ f => "caf\xc3\xa9",        0644, 1_700_000_007, "an accent\n" ],
        [ f => 'empty',              0600, 1_700_000_002, '' ],
        [ f => 'note.txt',           0644, 1_700_000_001, "kept\n" ],
        [ d => 'sub',                0750, 1_700_000_003 ],
        [ d => 'sub/deep',           0700, 1_700_000_004 ],
        [ f => 'sub/deep/big',       0640, 1_700_000_005, $big ],
        ($links ? [ l => 'sub/link', '../note.txt' ] : ()),
    );
}

sub cross_print { return unpack 'H*', Crypt::Symmetric::Primitives::blake2b($_[0], 16) }

# The tree made in a directory that is not there yet. What comes back is 1
# where the link was made and 0 where this system makes none.
sub cross_made {
    my ($root) = @_;
    my $links = eval { symlink('', ''); 1 } ? 1 : 0;
    my @tree  = cross_tree($links);
    for my $entry (@tree) {
        my ($kind, $name, @rest) = @$entry;
        my $path = length $name ? "$root/$name" : $root;
        if ($kind eq 'd') {
            mkdir $path or die "cannot make $path: $!\n";
        }
        elsif ($kind eq 'f') {
            open my $out, '>:raw', $path or die "cannot write $path: $!\n";
            print {$out} $rest[2];
            close $out or die "cannot write $path: $!\n";
            chmod $rest[0], $path or die "cannot set the mode of $path: $!\n";
            utime $rest[1], $rest[1], $path or die "cannot set the time of $path: $!\n";
        }
        else {
            symlink $rest[0], $path or die "cannot make the link $path: $!\n";
        }
    }
    # A directory is given its time when nothing more is to be made in it,
    # the deepest first.
    for my $entry (reverse grep { $_->[0] eq 'd' } @tree) {
        my ($kind, $name, $mode, $time) = @$entry;
        my $path = length $name ? "$root/$name" : $root;
        chmod $mode, $path or die "cannot set the mode of $path: $!\n";
        utime $time, $time, $path or die "cannot set the time of $path: $!\n";
    }
    return $links;
}

sub cross_line {
    my ($kind, $name, $mode, $time, $size, $print, $target) = @_;
    $name = '.' unless length $name;
    return "l $name -> $target" if $kind eq 'l';
    return join ' ', $kind, (defined $mode ? sprintf('%04o', $mode) : '----'), $time, ($kind eq 'f' ? ($size, $print) : ()), $name;
}

sub cross_expected {
    my ($links, $modes) = @_;
    return map {
        my ($kind, $name, @rest) = @$_;
        $kind eq 'l' ? cross_line('l', $name, undef, undef, undef, undef, $rest[0])
                     : cross_line($kind, $name, ($modes ? $rest[0] : undef), $rest[1], length($rest[2] // ''), cross_print($rest[2] // ''));
    } cross_tree($links);
}

# What is in a directory. Anything that is not a directory, a file or a
# link is named and not opened.
sub cross_seen {
    my ($root, $modes) = @_;
    my (@lines, @todo);
    @todo = ('');
    while (@todo) {
        my $name = shift @todo;
        my $path = length $name ? "$root/$name" : $root;
        if (-l $path) {
            push @lines, cross_line('l', $name, undef, undef, undef, undef, readlink $path);
            next;
        }
        my @st = stat $path;
        die "cannot look at $path: $!\n" unless @st;
        my $mode = $modes ? $st[2] & 07777 : undef;
        if (-d _) {
            push @lines, cross_line('d', $name, $mode, $st[9]);
            opendir my $handle, $path or die "cannot read $path: $!\n";
            my @names = sort grep { $_ ne '.' && $_ ne '..' } readdir $handle;
            closedir $handle;
            unshift @todo, map { length $name ? "$name/$_" : $_ } @names;
        }
        elsif (-f _) {
            open my $in, '<:raw', $path or die "cannot read $path: $!\n";
            my $bytes = do { local $/; <$in> };
            close $in;
            $bytes = '' unless defined $bytes;
            push @lines, cross_line('f', $name, $mode, $st[9], length $bytes, cross_print($bytes));
        }
        else {
            push @lines, "? $name";
        }
    }
    return @lines;
}

1;
