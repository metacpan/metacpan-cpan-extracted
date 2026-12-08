#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use Cwd ();
use File::Spec;
use File::Temp ();
use FindBin ();
use Picture::Lock;

# A locked file keeps a name as the bytes it was, and what unlocks it makes
# those names on its own disk, by that disk's rules. A Mac takes Readme and
# README for one name. Windows has no name that ends in a dot. So a tree that
# was locked on one system may be refused by another, and nothing on the
# first system shows it. verify can be asked to look: with portable it says
# of each thing in the file what another system would not take as it is.
#
# What it says comes from the names and the numbers in the file and from
# nothing of the system it runs on, so it is the same here as everywhere.

sub hexed  { return unpack 'H*', $_[0] }
sub utf8ed { my ($text) = @_; utf8::encode($text); return $text }
sub folded { return (Picture::Lock::_name_folded(utf8ed($_[0])))[0] }

like(Picture::Lock::_portable_unicode(), qr/\A\d+\.\d+\.\d+\z/, 'the tables are of a version of Unicode, and say which');

# ---- two names that are one ------------------------------------------------------ #

my @one = (
    [ 'a capital and a small letter',          'README', 'readme' ],
    [ 'a sharp s and two of s',                "stra\x{df}e", 'strasse' ],
    [ 'and in capitals',                       "stra\x{df}e", 'STRASSE' ],
    [ 'a sharp s and the capital one',         "\x{df}", "\x{1e9e}" ],
    [ 'a dotted capital I and i with a dot',   "\x{130}", "i\x{307}" ],
    [ 'e acute as one code point and as two',  "caf\x{e9}", "cafe\x{301}" ],
    [ 'and with the capital',                  "\x{c9}", "e\x{301}" ],
    [ 'the two smaller forms of dz',           "\x{1c5}", "\x{1c6}" ],
    [ 'iota with two marks and its parts',     "\x{390}", "\x{3b9}\x{308}\x{301}" ],
    [ 'a Greek capital that folds to two',     "\x{1f88}", "\x{1f00}\x{3b9}" ],
    [ 'and to its small form',                 "\x{1f88}", "\x{1f80}" ],
    [ 'the two small sigmas',                  "\x{3c2}", "\x{3c3}" ],
    [ 'a long s and s',                        "\x{17f}", 's' ],
    [ 'the Kelvin sign and k',                 "\x{212a}", 'k' ],
    [ 'the Angstrom sign and a with a ring',   "\x{212b}", "\x{e5}" ],
    [ 'the ohm sign and omega',                "\x{2126}", "\x{3c9}" ],
    [ 'the fi ligature and f, i',              "\x{fb01}", 'fi' ],
    [ 'a Hangul syllable and its parts',       "\x{ac00}", "\x{1100}\x{1161}" ],
    [ 'one with a final and its parts',        "\x{ac01}", "\x{1100}\x{1161}\x{11a8}" ],
    [ 'two marks in either order',             "a\x{301}\x{323}", "a\x{323}\x{301}" ],
    [ 'the iota below and the iota beside',    "\x{3b1}\x{345}", "\x{3b1}\x{3b9}" ],
    [ 'and with a mark that changes places',   "\x{3b1}\x{345}\x{301}", "\x{3b1}\x{301}\x{3b9}" ],
    [ 'the two cases of Cherokee',             "\x{13a0}", "\x{ab70}" ],
    [ 'two cases past the first 65536',        "\x{10400}", "\x{10428}" ],
    [ 'the two wide forms of A',               "\x{ff21}", "\x{ff41}" ],
    [ 'an ideograph and its other number',     "\x{f900}", "\x{8c48}" ],
);
my @two = (
    [ 'a dotless i and I',                     "\x{131}", 'I' ],
    [ 'a dotless i and i',                     "\x{131}", 'i' ],
    [ 'a dotted capital I and i',              "\x{130}", 'i' ],
    [ 'a wide A and a',                        "\x{ff21}", 'a' ],
    [ 'two letters',                           'a', 'b' ],
    [ 'a name and the same with more',         'note', 'notes' ],
);
is(join(', ', map { $_->[0] } grep { folded($_->[1]) ne folded($_->[2]) } @one), '', scalar(@one) . ' pairs of names that a Mac takes for one name fold to the same thing');
is(join(', ', map { $_->[0] } grep { folded($_->[1]) eq folded($_->[2]) } @two), '', 'and ' . scalar(@two) . ' pairs that it tells apart do not');
is(hexed(folded("STRA\x{df}E.TXT")), hexed('strasse.txt'), 'what a name folds to is itself a name, in UTF-8');
is(join(' ', (Picture::Lock::_name_folded(''))[1], length((Picture::Lock::_name_folded(''))[0])), '1 0', 'and of no name at all it is none');

# What is not UTF-8 is one name with nothing but itself.
my %not_text = (
    'a byte of Latin-1'            => "caf\xe9",
    'a byte that begins nothing'   => "a\x80b",
    'a sequence cut short'         => "a\xe2\x82",
    'one longer than it need be'   => "\xc0\xaf",
    'half of a pair'               => "\xed\xa0\x80",
    'past the last code point'     => "\xf4\x90\x80\x80",
    'a byte of no sequence at all' => "\xff",
);
for my $what (sort keys %not_text) {
    my ($form, $is_text) = Picture::Lock::_name_folded($not_text{$what});
    is(join(' ', $is_text, hexed($form)), '0 ff' . hexed($not_text{$what}), "$what is not UTF-8, and folds to itself behind a byte no UTF-8 has");
}

# ---- every code point, held to perl's own ----------------------------------------- #

SKIP: {
    my $theirs = eval { require Unicode::UCD; require Unicode::Normalize; Unicode::UCD::UnicodeVersion() } // 'none';
    skip "this perl's Unicode is $theirs and the tables are " . Picture::Lock::_portable_unicode(), 2
        unless $] >= 5.016 && $theirs eq Picture::Lock::_portable_unicode();
    my $fold = eval 'use feature qw(fc unicode_strings); sub { Unicode::Normalize::NFD(fc(Unicode::Normalize::NFD($_[0]))) }'
        or skip "this perl folds no case: $@", 2;
    my (@wrong, $tried);
    no warnings 'utf8';
    for my $point (0 .. 0x2FFFF, 0xE0000 .. 0xE01FF, 0x10FFFD .. 0x10FFFF) {
        next if $point >= 0xD800 && $point <= 0xDFFF;
        my $one = chr $point;
        $tried++;
        push @wrong, sprintf 'U+%04X', $point if folded($one) ne utf8ed($fold->($one));
    }
    is(join(' ', @wrong[ 0 .. ($#wrong > 9 ? 9 : $#wrong) ]), '', "each of $tried code points folds as perl folds it");

    # Marks in every order, letters that come apart, and the two together.
    my @busy = grep { my $one = chr; $fold->($one) ne $one || Unicode::Normalize::getCombinClass($_) } 0x00C0 .. 0x036F, 0x0386 .. 0x03CE, 0x1E00 .. 0x1FFF;
    my $state = 20261130;
    my $roll = sub {
        my ($below) = @_;
        my ($high, $low) = ($state >> 16, $state & 0xFFFF);
        $state = (($high * 1103515245 % 32768) * 65536 + $low * 1103515245 + 12345) % 2147483648;
        return ($state >> 8) % $below;
    };
    @wrong = ();
    for (1 .. 20_000) {
        my $name = join '', map { $roll->(4) ? chr $busy[ $roll->(scalar @busy) ] : chr(0x41 + $roll->(26)) } 1 .. 1 + $roll->(7);
        push @wrong, join '.', map { sprintf '%04X', ord } split //, $name if folded($name) ne utf8ed($fold->($name));
    }
    is(join(' ', @wrong[ 0 .. ($#wrong > 9 ? 9 : $#wrong) ]), '', 'and so do 20000 names of up to seven such letters and marks in any order');
}

# ---- a name Windows cannot hold ----------------------------------------------------- #

my %windows = (
    ''          => [ 'a', 'a name', 'CONSOLE', 'COM10', 'COM', 'LPT', 'AUXILIARY', '.con', 'a.con', 'nul0', "\x7f", "caf\xc3\xa9", '.hidden', 'a.b.c', 'COM1x' ],
    'character' => [ 'a:b', 'a\\b', 'a/b', 'a*', 'a?', 'a<b', 'a>b', 'a|b', 'a"b', "a\x01", "tab\there", "\x1f" ],
    'ending'    => [ 'a.', 'a ', 'dots...', 'CON.', ' ' ],
    'device'    => [ 'CON', 'con', 'Con.txt', 'PRN', 'aux', 'NUL', 'nul.tar.gz', 'NUL .txt', 'COM1', 'com9.log', 'COM0', 'LPT1', 'lpt9', "COM\xc2\xb9", "lpt\xc2\xb3.x", 'CONIN$', 'conout$' ],
);
for my $word (sort keys %windows) {
    is(join(' | ', grep { Picture::Lock::_name_windows($_) ne $word } @{ $windows{$word} }), '',
        scalar(@{ $windows{$word} }) . ' names are ' . ($word eq '' ? 'ones Windows holds' : "refused for their $word"));
}

# ---- a tree, looked at ---------------------------------------------------------------- #

my $long = 'sub/' . ('p' x 253);
my @tree = (
    [ 'D', '',                0755, 1000, 0, 0, '' ],
    [ 'F', 'CON.txt',         0644, 1000, 0, 0, '' ],
    [ 'F', 'README',          0644, 1000, 0, 0, '' ],
    [ 'F', 'Readme',          0644, 1000, 0, 0, '' ],
    [ 'F', 'a:b',             0644, 1000, 0, 0, '' ],
    [ 'F', "cafe\xcc\x81",    0644, 1000, 0, 0, '' ],
    [ 'F', "caf\xc3\xa9",     0644, 1000, 0, 0, '' ],
    [ 'F', 'dot.',            0644, 1000, 0, 0, '' ],
    [ 'D', 'sub',             0755, 1000, 0, 0, '' ],
    [ 'F', 'sub/NUL',         0644, 1000, 0, 0, '' ],
    [ 'L', 'sub/link',        0, 1000, 0, 0, 'NUL' ],
    [ 'F', 'sub/old',         0644, 4_000_000_000, 0, 0, '' ],
    [ 'F', $long,             0644, 1000, 0, 0, '' ],
    [ 'F', "sub/raw\xff",     0644, 1000, 0, 0, '' ],
    [ 'D', 'sub/x',           0755, 1000, 0, 0, '' ],
    [ 'F', 'sub/x/Same',      0644, 1000, 0, 0, '' ],
    [ 'D', 'sub/y',           0755, -3_000_000_000, 0, 0, '' ],
    [ 'F', 'sub/y/same',      0644, 1000, 0, 0, '' ],
);
my ($wrote, $stream) = Picture::Lock::_tree_encode(@tree);
is($wrote, 'ok', 'a tree with every kind of thing another system would not take is a stream all the same');
my ($said, $told) = Picture::Lock::_portable($stream);
is($said, 'ok', 'and is looked at');
is_deeply($told, [
    [ 'device', 'CON.txt' ], [ 'character', 'a:b' ], [ 'ending', 'dot.' ],
    [ 'device', 'sub/NUL' ], [ 'link', 'sub/link' ], [ 'time', 'sub/old' ], [ 'long', $long ], [ 'bytes', "sub/raw\xff" ],
    [ 'time', 'sub/y' ],
    [ 'same', "caf\xc3\xa9", "cafe\xcc\x81" ], [ 'same', 'Readme', 'README' ],
], 'each is told by its path, and two names that are one when their directory has had its last: the same name in two directories is two names');

{
    my ($ok, $four) = Picture::Lock::_tree_encode([ 'D', '', 0755, 5_000_000_000, 0, 0, '' ], map { [ 'F', $_, 0644, 1000, 0, 0, '' ] } qw(AB Ab aB ab));
    is_deeply((Picture::Lock::_portable($four))[1], [ [ 'time', '' ], [ 'same', 'Ab', 'AB' ], [ 'same', 'aB', 'AB' ], [ 'same', 'ab', 'AB' ] ],
        'four names that are one are each told with the first of them, and a directory\'s own time by no path');
    my ($fine, $plain) = Picture::Lock::_tree_encode([ 'D', '', 0755, 1000, 0, 0, '' ], [ 'F', 'a', 0644, 2147483647, 0, 0, '' ], [ 'D', 'b', 0755, -2147483648, 0, 0, '' ],
        [ 'F', 'b/' . ('p' x 254), 0644, 1000, 0, 0, '' ]);
    is_deeply([ Picture::Lock::_portable($plain) ], [ 'ok', [] ], 'of a tree every system takes, with times at both ends of a small clock and a path of 256, nothing is told');
    is((Picture::Lock::_portable('not a stream'))[0], { Picture::Lock::_errors() }->{PICLOCK_E_ARCHIVE}, 'and what is not a tree is refused as it is everywhere');
}

# ---- verify, asked ---------------------------------------------------------------------- #

SKIP: {
    skip 'this build cannot lock a directory', 10 unless Picture::Lock::_container_supported();
    skip 'written for the disk of a POSIX system: t/57-windows.t is what Windows runs', 10 if $^O eq 'MSWin32';
    skip 'this system makes no links', 10 unless eval { symlink('', ''); 1 };

    my $dir    = File::Temp::tempdir(CLEANUP => 1);
    my $png    = "\x89PNG\r\n\x1a\n" . pack('N a4 N N', 13, 'IHDR', 1920, 1080) . 'and the rest';
    my @clicks = ([ 412, 96 ], [ 1310, 540 ], [ 88, 901 ], [ 960, 333 ], [ 1702, 77 ]);
    my @secret = (image_bytes => $png, clicks => \@clicks);
    my @cost   = (memory => 8192, passes => 1);
    my $put    = sub {
        my ($path, $bytes) = @_;
        open my $out, '>:raw', $path or die "cannot write $path: $!";
        print {$out} $bytes;
        close $out or die "cannot write $path: $!";
    };
    $put->("$dir/harbour.png", $png);
    mkdir "$dir/tree" or die "cannot make $dir/tree: $!";
    $put->("$dir/tree/aux.txt", 'kept');
    $put->("$dir/tree/note", 'kept');
    symlink 'note', "$dir/tree/way" or die "cannot make a link: $!";
    mkdir "$dir/plain" or die "cannot make $dir/plain: $!";
    $put->("$dir/plain/note", 'kept');
    Picture::Lock->lock(directory => "$dir/tree", to => "$dir/tree.plock", @secret, @cost);
    Picture::Lock->lock(directory => "$dir/plain", to => "$dir/plain.plock", @secret, @cost);

    my $asked = Picture::Lock->verify(from => "$dir/tree.plock", @secret, portable => 1);
    is(join(' ', map { $asked->{$_} } qw(holds records bytes)), 'directory 4 8', 'a file verified with portable is read whole as it is without');
    is_deeply($asked->{told}, [ [ 'device', 'aux.txt' ], [ 'link', 'way' ] ], 'and what another system would not take is told, each by its path');
    is_deeply(Picture::Lock->verify(from => "$dir/plain.plock", @secret, portable => 1)->{told}, [], 'of a file every system takes, nothing');
    ok(!exists Picture::Lock->verify(from => "$dir/tree.plock", @secret)->{told}, 'and nothing is looked for unless it is asked');

    # One file is in no tree, and the name it kept is looked at as a name in
    # one is.
    Picture::Lock->lock(file => "$dir/tree/note", to => "$dir/note.plock", @secret, @cost);
    is_deeply(Picture::Lock->verify(from => "$dir/note.plock", @secret, portable => 1)->{told}, [], 'of one file whose name every system takes, nothing is told');
    Picture::Lock->lock(file => "$dir/tree/aux.txt", to => "$dir/aux.plock", @secret, @cost);
    is_deeply(Picture::Lock->verify(from => "$dir/aux.plock", @secret, portable => 1)->{told}, [ [ 'device', 'aux.txt' ] ], 'one file whose name Windows keeps for a device is told of by that name');
    Picture::Lock->lock(file => "$dir/tree/note", to => "$dir/odd.plock", name => "what?\xff ", @secret, @cost);
    is_deeply(Picture::Lock->verify(from => "$dir/odd.plock", @secret, portable => 1)->{told},
        [ [ 'bytes', "what?\xff " ], [ 'character', "what?\xff " ] ], 'and so is a name that is not UTF-8, or has a character Windows allows in none');
    Picture::Lock->lock(file => "$dir/tree/note", to => "$dir/bare.plock", name => '', @secret, @cost);
    is_deeply(Picture::Lock->verify(from => "$dir/bare.plock", @secret, portable => 1)->{told}, [], 'a file locked with no name has none to tell of');
    ok(!exists Picture::Lock->verify(from => "$dir/tree.plock", @secret, portable => 0)->{told}, 'nor when it is asked not to');
    like(eval { Picture::Lock->unlock(from => "$dir/tree.plock", to => "$dir/out", @secret, portable => 1); 1 } ? 'no croak' : $@, qr/\Aunlock takes no portable/,
        'it is verify that takes it, and no other');

    # The command: a line for each after the line that says the file is sound.
    my $piclock = File::Spec->catfile(Cwd::abs_path($FindBin::Bin), File::Spec->updir, 'bin', 'piclock');
    my @perl    = ($^X, map { '-I' . File::Spec->rel2abs($_) } grep { !ref && -d } @INC);
    my $ran = sub {
        my (@words) = @_;
        my @command = (@perl, $piclock, @words, '--image', "$dir/harbour.png", '--clicks', join(':', map { "$_->[0],$_->[1]" } @clicks));
        open my $in_was, '<&', \*STDIN or die "cannot keep standard input: $!";
        open my $out_was, '>&', \*STDOUT or die "cannot keep standard output: $!";
        open my $err_was, '>&', \*STDERR or die "cannot keep standard error: $!";
        open STDIN, '<', File::Spec->devnull or die "cannot read nothing: $!";
        open STDOUT, '>', "$dir/said" or die "cannot write $dir/said: $!";
        open STDERR, '>', "$dir/complained" or die "cannot write $dir/complained: $!";
        system { $command[0] } @command;
        my $wait = $?;
        open STDIN, '<&', $in_was or die "cannot give standard input back: $!";
        open STDOUT, '>&', $out_was or die "cannot give standard output back: $!";
        open STDERR, '>&', $err_was or die "cannot give standard error back: $!";
        close $_ for $in_was, $out_was, $err_was;
        my @read = map { open my $file, '<', "$dir/$_" or die "cannot read $dir/$_: $!"; local $/; my $all = <$file>; $all // '' } qw(said complained);
        return join '|', ($wait & 127 ? "signal $wait" : $wait >> 8), @read;
    };
    is($ran->('verify', "$dir/tree.plock", '--portable'),
        "3|$dir/tree.plock: sound. 4 entries, 8 bytes\n  device: aux.txt\n  link: way\n"
        . "|piclock: $dir/tree.plock holds 2 things that another system would not take as they are\n",
        'the command says the file is sound, then each thing by its word and its path, and ends with status 3');
    is($ran->('verify', "$dir/plain.plock", '--portable'), "0|$dir/plain.plock: sound. 2 entries, 4 bytes\n|", 'of a file every system takes it says that it is sound, and ends as done');
    is($ran->('verify', "$dir/tree.plock"), "0|$dir/tree.plock: sound. 4 entries, 8 bytes\n|", 'and without the option it looks for nothing');
    like($ran->('list', "$dir/tree.plock", '--portable'), qr/\A4\|\|piclock: unknown option: --portable\. /, 'which is verify\'s alone');
}

done_testing;
