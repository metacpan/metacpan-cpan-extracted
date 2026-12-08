#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use Errno ();
use File::Temp ();
use POSIX ();
use Picture::Lock;
use Crypt::Symmetric::Primitives;

# What a locked file may hold besides a directory, and what may open it
# besides one picture: one file, or bytes, locked with a list of pictures,
# which may be put inside the locked file so that clicks alone open it.

plan skip_all => 'this build cannot lock a directory' unless Picture::Lock::_container_supported();
plan skip_all => 'written for the disk of a POSIX system: t/57-windows.t is what Windows runs' if $^O eq 'MSWin32';

# What the system says of a thing that is not there. The words are the
# system's own and are not the same on every one, so they are asked for, in
# the plain locale.
POSIX::setlocale(POSIX::LC_ALL(), 'C');
my $NOT_THERE = do { local $! = Errno::ENOENT(); "$!" };

is($Picture::Lock::MEMORY_INSIDE, 1048576, 'a file with its pictures inside and no passphrase asks for 1 GiB unless it is told otherwise');

$Picture::Lock::MEMORY        = 8192;
$Picture::Lock::PASSES        = 1;
$Picture::Lock::MEMORY_INSIDE = 8192;

my $scratch = File::Temp::tempdir(CLEANUP => 1);
my $serial  = 0;

sub fresh {
    my $dir = "$scratch/d" . ++$serial;
    mkdir $dir or die "cannot make $dir: $!";
    return $dir;
}

sub put {
    my ($path, $bytes) = @_;
    open my $out, '>:raw', $path or die "cannot write $path: $!";
    print {$out} $bytes;
    close $out or die "cannot write $path: $!";
    return;
}

sub slurp {
    my ($path) = @_;
    open my $in, '<:raw', $path or die "cannot read $path: $!";
    local $/;
    my $bytes = <$in>;
    return $bytes // '';
}

sub names {
    my ($dir) = @_;
    opendir my $handle, $dir or return '(gone)';
    return join ' ', sort grep { $_ ne '.' && $_ ne '..' } readdir $handle;
}

# How a call ended: 'done', or what it died saying, with the place cut off.
sub ended {
    my ($code) = @_;
    return 'done' if eval { $code->(); 1 };
    (my $said = $@) =~ s/ at \S+ line \d+\.\n\z//;
    $said =~ s/\Q$scratch\E\/d\d+\///g;
    return $said;
}

# How many derivations a call ran: the primitives ask for memory once for
# each, and for nothing else here.
sub derived {
    my ($code) = @_;
    Crypt::Symmetric::Primitives::_allocator_hook(-1);
    my $said  = ended($code);
    my $calls = Crypt::Symmetric::Primitives::_allocator_calls();
    Crypt::Symmetric::Primitives::_allocator_restore();
    return "$said after $calls";
}

# Bytes that no codec makes shorter, the same at every run.
my $state = 2020;
sub noise {
    my ($count) = @_;
    my $out = '';
    while (length($out) < $count) {
        # The product is past what a perl whose integers are 32 bits holds whole,
        # so it is made in two halves. The numbers are the same on every perl.
        my ($high, $low) = ($state >> 16, $state & 0xFFFF);
        $state = (($high * 1103515245 % 32768) * 65536 + $low * 1103515245 + 12345) % 2147483648;
        $out .= pack 'n', $state >> 15;
    }
    return substr $out, 0, $count;
}

# A picture is its bytes. These are the start of a PNG, which is all that is
# read of one to learn its size, and then whatever tells them apart.
sub png { my ($width, $height, $rest) = @_; return "\x89PNG\r\n\x1a\n" . pack('N a4 N N', 13, 'IHDR', $width, $height) . $rest }

my $harbour = png(1920, 1080, 'a harbour');
my $cat     = png(800, 600, 'a cat');
my $map     = png(1600, 900, 'a map');
my $five    = [ [ 412, 96 ], [ 1310, 540 ], [ 88, 901 ], [ 960, 333 ], [ 1702, 77 ] ];
my @one     = (image_bytes => $harbour, clicks => $five);
my @on      = ([ [ 412, 96 ], [ 1310, 540 ], [ 88, 901 ] ], [ [ 40, 60 ], [ 300, 220 ] ], [ [ 700, 410 ], [ 150, 135 ], [ 1030, 567 ], [ 886, 195 ] ]);
my @set     = ({ image_bytes => $harbour, clicks => $on[0] }, { image_bytes => $cat, clicks => $on[1] }, { image_bytes => $map, clicks => $on[2] });
my @run     = map { @$_ } @on;
my $HOLDS    = 'it does not hold what was asked for: a directory, one file, or bytes';
my $PICTURES = 'not the pictures this takes: how many there are, or whether it has its own inside';
my $NUMBER   = 'not the number of clicks this takes';

sub told { my ($info) = @_; return join ' ', "holds $info->{holds}", "inside $info->{inside}", 'pictures', map { join '/', map { $_ // '-' } @$_{qw(clicks radius length)} } @{ $info->{pictures} } }

# ---- one file -------------------------------------------------------------------- #

{
    my $dir   = fresh();
    my $notes = noise(100_000) . join '', map { "line $_ of some notes\n" } 1 .. 2000;
    put("$dir/notes.txt", $notes);
    chmod 0640, "$dir/notes.txt";
    utime 1_234_567_890, 1_234_567_890, "$dir/notes.txt";

    my $made = Picture::Lock->lock(file => "$dir/notes.txt", to => "$dir/notes.plock", @one);
    is_deeply($made, { records => 1, bytes => length $notes, length => -s "$dir/notes.plock", name => 'notes.txt', told => [] },
        'one file is locked: one record, every byte of it, the name it keeps, and nothing to tell of');
    is(names($dir), 'notes.plock notes.txt', 'the file is left where it was, beside what was made of it');
    ok(slurp("$dir/notes.txt") eq $notes, 'and is as it was');
    is(sprintf('%04o', (stat "$dir/notes.plock")[2] & 07777), '0600', 'the locked file is its owner\'s alone');
    my $locked = slurp("$dir/notes.plock");
    ok(index($locked, 'notes') < 0, 'the name of the file is nowhere in it');

    is(told(Picture::Lock->info("$dir/notes.plock")), 'holds file inside 0 pictures 5/13/-', 'info says it holds one file, and what its one picture takes');
    is_deeply(Picture::Lock->verify(from => "$dir/notes.plock", @one),
        { records => 1, bytes => length $notes, length => length $locked, holds => 'file', name => 'notes.txt' }, 'verify reads it whole');
    is_deeply(Picture::Lock->list(from => "$dir/notes.plock", @one),
        [ { type => 'file', path => 'notes.txt', mode => 0640, mtime => 1_234_567_890, nanoseconds => 0, size => length $notes } ],
        'list gives one entry, by the name it kept: its mode, its time and its size');

    is_deeply(Picture::Lock->unlock(from => "$dir/notes.plock", to => "$dir/back.txt", @one),
        { records => 1, bytes => length $notes, holds => 'file', name => 'notes.txt', times => 0, told => [] }, 'it is unlocked to a name it is given');
    ok(slurp("$dir/back.txt") eq $notes, 'and holds every byte');
    is(join(' ', sprintf('%04o', (stat "$dir/back.txt")[2] & 07777), (stat "$dir/back.txt")[9]), '0640 1234567890', 'with the mode and the time the first had');
    is(names($dir), 'back.txt notes.plock notes.txt', 'and nothing else is left beside it');

    is(derived(sub { Picture::Lock->unlock(locked => $locked, image_bytes => $harbour, clicks => [ reverse @$five ]) }),
        'unlock needs to: what is locked is one file, and only bytes are handed back after 0',
        'asked for as bytes out of memory it is refused for what it holds, before anything is derived');
    is(ended(sub { Picture::Lock->unlock(from => "$dir/notes.plock", to => "$dir/other", image_bytes => $harbour, clicks => [ reverse @$five ]) }),
        'cannot unlock', 'and with the clicks in another order it does not open');
    is(names($dir), 'back.txt notes.plock notes.txt', 'neither made anything');

    is(ended(sub { Picture::Lock->lock(file => "$dir/notes.txt", to => "$dir/notes.plock", @one) }), 'notes.plock is there already', 'a name that is taken is not written over');
    put("$dir/new.partial", 'left');
    like(ended(sub { Picture::Lock->lock(file => "$dir/notes.txt", to => "$dir/new", @one) }), qr/\Anew\.partial is there: a run that did not finish left it/, 'nor is one whose partial file is there');
    unlink "$dir/new.partial";

    put("$dir/empty", '');
    chmod 0600, "$dir/empty";
    utime 1_000_000_000, 1_000_000_000, "$dir/empty";
    Picture::Lock->lock(file => "$dir/empty", to => "$dir/empty.plock", @one);
    is_deeply(Picture::Lock->unlock(from => "$dir/empty.plock", to => "$dir/empty.back", @one), { records => 1, bytes => 0, holds => 'file', name => 'empty', times => 0, told => [] }, 'a file of no bytes is locked and unlocked');
    is(join(' ', -s "$dir/empty.back", (stat "$dir/empty.back")[9]), '0 1000000000', 'and comes back empty, with its time');

    # The nine permission bits are kept and no other. Whoever unlocks a file
    # makes it, and a setuid bit on what they make, over bytes that somebody
    # else chose, is not theirs to be handed.
    my $bits = fresh();
    put("$bits/tool", 'run me');
    chmod 04755, "$bits/tool";
  SKIP: {
        skip 'a file here takes no setuid bit from its owner', 2 unless ((stat "$bits/tool")[2] & 07777) == 04755;
        Picture::Lock->lock(file => "$bits/tool", to => "$bits/tool.plock", @one);
        is(sprintf('%04o', Picture::Lock->list(from => "$bits/tool.plock", @one)->[0]{mode}), '0755',
            'a file that has its setuid bit is locked with its nine permission bits and no other');
        Picture::Lock->unlock(from => "$bits/tool.plock", to => "$bits/back", @one);
        is(sprintf('%04o', (stat "$bits/back")[2] & 07777), '0755', 'and what is unlocked has no such bit');
    }

    mkdir "$dir/sub" or die "cannot make $dir/sub: $!";
    symlink 'notes.txt', "$dir/link" or die "cannot link: $!";
    like(ended(sub { Picture::Lock->lock(file => "$dir/sub", to => "$dir/x", @one) }), qr/\Acannot read sub: /, 'a directory given as a file is refused');
    like(ended(sub { Picture::Lock->lock(file => "$dir/link", to => "$dir/x", @one) }), qr/\Acannot read link: /, 'and a link, which is not followed');
    like(ended(sub { Picture::Lock->lock(file => "$dir/none", to => "$dir/x", @one) }), qr/\Acannot read none: /, 'and what is not there');
    ok(!-e "$dir/x" && !-e "$dir/x.partial", 'with nothing made for any of them');

    # A file that grows while it is read.
    put("$dir/moving", $notes);
    Picture::Lock::_container_hook(how => 'count');
    Picture::Lock->lock(file => "$dir/moving", to => "$dir/counted", @one);
    my @steps = Picture::Lock::_container_steps();
    is(join(' ', $steps[0], $steps[1], @steps[ -3 .. -1 ]), 'make write sync check publish', 'a file is locked in the steps a directory is: ' . @steps . ' of them');
    Picture::Lock::_container_hook(at => 3, how => 'append', file => "$dir/moving");
    my $said = ended(sub { Picture::Lock->lock(file => "$dir/moving", to => "$dir/moved", @one) });
    Picture::Lock::_container_steps();
    is($said, 'a file changed while it was being read', 'a file that grows while it is read is refused');
    ok(!-e "$dir/moved" && !-e "$dir/moved.partial", 'and nothing is left of the try');

    my (@said, @left);
    for my $at (1 .. @steps) {
        Picture::Lock::_container_hook(at => $at, how => 'fail');
        my $how = ended(sub { Picture::Lock->lock(file => "$dir/notes.txt", to => "$dir/out", @one) });
        Picture::Lock::_container_steps();
        push @said, "$at $steps[$at - 1]: $how" unless $how =~ /\Acannot (?:write out\.partial|make out): No space left on device\z/;
        push @left, "$at: " . names($dir) if -e "$dir/out" || -e "$dir/out.partial";
    }
    is_deeply([ \@said, \@left ], [ [], [] ], 'a lock of one file whose every step fails in turn says which file could not be written, and leaves nothing');

    # What was written is read back before it is given its name.
    my ($check) = grep { $steps[$_ - 1] eq 'check' } 1 .. @steps;
    Picture::Lock::_container_hook(at => $check, how => 'corrupt', file => "$dir/out.partial");
    $said = ended(sub { Picture::Lock->lock(file => "$dir/notes.txt", to => "$dir/out", @one) });
    Picture::Lock::_container_steps();
    is($said, 'what was written did not read back as what was sealed (damaged data)',
        'a locked file that is changed before it is read back does not read back, and the lock fails');
    ok(!-e "$dir/out" && !-e "$dir/out.partial", 'with no file given the name, and no partial one left');

    Picture::Lock::_container_hook(how => 'count');
    Picture::Lock->unlock(from => "$dir/notes.plock", to => "$dir/first", @one);
    @steps = Picture::Lock::_container_steps();
    is(join(' ', $steps[0], $steps[1], $steps[-1]), 'make piece publish', 'an unlock of one file makes it, fills it piece by piece and gives it its name: ' . @steps . ' steps');
    (@said, @left) = ();
    for my $at (1 .. @steps) {
        Picture::Lock::_container_hook(at => $at, how => 'fail');
        my $how = ended(sub { Picture::Lock->unlock(from => "$dir/notes.plock", to => "$dir/out", @one) });
        Picture::Lock::_container_steps();
        push @said, "$at $steps[$at - 1]: $how" unless $how =~ /\Acannot (?:write out\.partial|make out): No space left on device\z/;
        push @left, "$at: " . names($dir) if -e "$dir/out" || -e "$dir/out.partial";
    }
    is_deeply([ \@said, \@left ], [ [], [] ], 'and an unlock whose every step fails in turn says so, and leaves no file and no partial one');
}

# ---- the name of one file ------------------------------------------------------- #

{
    my $NAME  = 'lock: the name kept for a file is 1 to 255 bytes with no / and no zero byte in it, and is neither . nor ..';
    my $dir   = fresh();
    my $notes = join '', map { "line $_ of a report\n" } 1 .. 300;
    mkdir "$dir/in" or die "cannot make $dir/in: $!";
    put("$dir/in/report.pdf", $notes);
    chmod 0640, "$dir/in/report.pdf";
    utime 1_234_567_890, 1_234_567_890, "$dir/in/report.pdf";
    my $back = sub { my ($path) = @_; join ' ', (slurp($path) eq $notes ? 'whole' : 'not whole'), sprintf('%04o', (stat $path)[2] & 07777), (stat $path)[9] };

    # Beside the locked file, under the name it was locked with.
    mkdir "$dir/away" or die "cannot make $dir/away: $!";
    Picture::Lock->lock(file => "$dir/in/report.pdf", to => "$dir/away/vault.plock", @one);
    is(Picture::Lock->info("$dir/away/vault.plock")->{named}, 1, 'info says that a file keeps its name, which anyone may know');
    ok(index(slurp("$dir/away/vault.plock"), 'report') < 0, 'and the name itself is nowhere to be read in the locked file');
    is_deeply(Picture::Lock->unlock(from => "$dir/away/vault.plock", @one),
        { records => 1, bytes => length $notes, holds => 'file', name => 'report.pdf', to => "$dir/away/report.pdf", times => 0, told => [] },
        'with no to, one file is unlocked beside its locked file, under the name it was locked with');
    is($back->("$dir/away/report.pdf"), 'whole 0640 1234567890', 'with its bytes, its mode and its time');
    is(names("$dir/away"), 'report.pdf vault.plock', 'and nothing else is left beside it');
    is(ended(sub { Picture::Lock->unlock(from => "$dir/away/vault.plock", @one) }), 'away/report.pdf is there already', 'a second time that name is taken, and it is not written over');
    unlink "$dir/away/report.pdf";
    put("$dir/away/report.pdf.partial", 'left');
    like(ended(sub { Picture::Lock->unlock(from => "$dir/away/vault.plock", @one) }), qr/\Aaway\/report\.pdf\.partial is there: a run that did not finish left it/, 'nor is it made where its partial file is there');
    is(slurp("$dir/away/report.pdf.partial"), 'left', 'which is left as it was');
    unlink "$dir/away/report.pdf.partial";
    is(derived(sub { Picture::Lock->unlock(from => "$dir/away/vault.plock", image_bytes => $harbour, clicks => [ reverse @$five ]) }),
        'cannot unlock after 1', 'the wrong clicks do not open it');
    is(names("$dir/away"), 'vault.plock', 'and nothing is made for them');

    # In a directory that is there.
    mkdir "$dir/out" or die "cannot make $dir/out: $!";
    is_deeply(Picture::Lock->unlock(from => "$dir/away/vault.plock", to => "$dir/out", @one),
        { records => 1, bytes => length $notes, holds => 'file', name => 'report.pdf', to => "$dir/out/report.pdf", times => 0, told => [] },
        'a to that is a directory has the file made in it, under its own name');
    is($back->("$dir/out/report.pdf"), 'whole 0640 1234567890', 'as it was');
    is(ended(sub { Picture::Lock->unlock(from => "$dir/away/vault.plock", to => "$dir/out", @one) }), 'out/report.pdf is there already', 'and not a second time');
    is(names("$dir/out"), 'report.pdf', 'with nothing left of the second try');
    mkdir "$dir/slash" or die "cannot make $dir/slash: $!";
    is(Picture::Lock->unlock(from => "$dir/away/vault.plock", to => "$dir/slash/", @one)->{to}, "$dir/slash/report.pdf", 'a directory may be given with a slash after it');
    symlink 'out', "$dir/linked" or die "cannot link: $!";
    unlink "$dir/out/report.pdf";
    is(Picture::Lock->unlock(from => "$dir/away/vault.plock", to => "$dir/linked", @one)->{to}, "$dir/linked/report.pdf", 'or by a link to it');
    ok(-f "$dir/out/report.pdf", 'and the file is then in the directory the link is to');
    unlink "$dir/slash/report.pdf";
    is(Picture::Lock->unlock(locked => slurp("$dir/away/vault.plock"), to => "$dir/slash", @one)->{to}, "$dir/slash/report.pdf", 'a locked file in memory is unlocked into a directory the same way');

    # A to that is not there is the name of the file, as it always was.
    is_deeply(Picture::Lock->unlock(from => "$dir/away/vault.plock", to => "$dir/other.txt", @one),
        { records => 1, bytes => length $notes, holds => 'file', name => 'report.pdf', times => 0, told => [] },
        'a to that is not there names the file itself, and the name it kept is told');
    is($back->("$dir/other.txt"), 'whole 0640 1234567890', 'and that file is what was locked');
    is(ended(sub { Picture::Lock->unlock(from => "$dir/away/vault.plock", to => "$dir/other.txt", @one) }), 'other.txt is there already', 'a file that is there is not written over');

    # A directory is not made inside a directory that is there.
    mkdir "$dir/tree" or die "cannot make $dir/tree: $!";
    put("$dir/tree/a", 'a');
    Picture::Lock->lock(directory => "$dir/tree", to => "$dir/tree.plock", @one);
    is(Picture::Lock->info("$dir/tree.plock")->{named}, 0, 'a locked directory keeps no name');
    is(ended(sub { Picture::Lock->unlock(from => "$dir/tree.plock", to => "$dir/out", @one) }), 'out is there already', 'and a directory that is there is a name that is taken, for it');
    is(derived(sub { Picture::Lock->unlock(from => "$dir/tree.plock", @one) }),
        'unlock needs to: what is locked is a directory, and only bytes are handed back after 0', 'and with no to it is refused as it was');

    # A name that is given, and no name.
    Picture::Lock->lock(file => "$dir/in/report.pdf", to => "$dir/given.plock", name => "caf\xc3\xa9 notes.txt", @one);
    is(Picture::Lock->list(from => "$dir/given.plock", @one)->[0]{path}, "caf\xc3\xa9 notes.txt", 'a file is locked under another name where one is given');
    is(Picture::Lock->unlock(from => "$dir/given.plock", @one)->{to}, "$dir/caf\xc3\xa9 notes.txt", 'and is unlocked under that one');
    is($back->("$dir/caf\xc3\xa9 notes.txt"), 'whole 0640 1234567890', 'with what the file held');

    my $bare = Picture::Lock->lock(file => "$dir/in/report.pdf", to => "$dir/bare.plock", name => '', @one);
    is_deeply($bare, { records => 1, bytes => length $notes, length => -s "$dir/bare.plock", told => [] }, 'with the empty name a file is locked with no name');
    is(Picture::Lock->info("$dir/bare.plock")->{named}, 0, 'and info says so');
    is_deeply(Picture::Lock->list(from => "$dir/bare.plock", @one),
        [ { type => 'file', path => '', mode => 0640, mtime => 1_234_567_890, nanoseconds => 0, size => length $notes } ], 'list has it by no name');
    is_deeply(Picture::Lock->verify(from => "$dir/bare.plock", @one), { records => 1, bytes => length $notes, length => -s "$dir/bare.plock", holds => 'file' }, 'and verify tells none');
    is(derived(sub { Picture::Lock->unlock(from => "$dir/bare.plock", @one) }),
        'unlock needs to: what is locked is one file, and only bytes are handed back after 0', 'with no to it has nowhere to go, and is refused before anything is derived');
    is(ended(sub { Picture::Lock->unlock(from => "$dir/bare.plock", to => "$dir/out", @one) }), 'out is there already', 'and a directory that is there is a name that is taken');
    is_deeply(Picture::Lock->unlock(from => "$dir/bare.plock", to => "$dir/bare.back", @one), { records => 1, bytes => length $notes, holds => 'file', times => 0, told => [] }, 'it is unlocked to the name it is given');
    is($back->("$dir/bare.back"), 'whole 0640 1234567890', 'as a file with a name is');

    # The longest name there is, and the names that are none.
    my $long = 'n' x 255;
    Picture::Lock->lock(file => "$dir/in/report.pdf", to => "$dir/long.plock", name => $long, @one);
    is(Picture::Lock->unlock(from => "$dir/long.plock", to => "$dir/long.back", @one)->{name}, $long, 'a name of 255 bytes is kept');
    for my $case ([ 'of 256 bytes', 'n' x 256 ], [ 'with a slash in it', 'a/b' ], [ 'that is a dot', '.' ], [ 'that is two dots', '..' ], [ 'with a zero byte in it', "a\0b" ]) {
        my ($what, $name) = @$case;
        is(derived(sub { Picture::Lock->lock(file => "$dir/in/report.pdf", to => "$dir/x", name => $name, @one) }), "$NAME after 0", "a name $what is refused before anything is derived");
    }
    ok(!-e "$dir/x" && !-e "$dir/x.partial", 'with nothing made for any of them');
    is(ended(sub { Picture::Lock->lock(directory => "$dir/tree", to => "$dir/x", name => 'tree', @one) }), 'lock: name is for a file', 'a name is not given for a directory');
    is(ended(sub { Picture::Lock->lock(data => 'x', name => 'x', @one) }), 'lock: name is for a file', 'nor for bytes');

    # A file made under its own name is made in the steps any other is, and a
    # step that fails leaves nothing.
    Picture::Lock::_container_hook(how => 'count');
    Picture::Lock->unlock(from => "$dir/away/vault.plock", @one);
    my @steps = Picture::Lock::_container_steps();
    is(join(' ', $steps[0], $steps[1], $steps[-1]), 'make piece publish', 'a file is unlocked under its own name in the steps of any unlock: ' . @steps . ' of them');
    unlink "$dir/away/report.pdf";
    my (@said, @left);
    for my $at (1 .. @steps) {
        Picture::Lock::_container_hook(at => $at, how => 'fail');
        my $how = ended(sub { Picture::Lock->unlock(from => "$dir/away/vault.plock", @one) });
        Picture::Lock::_container_steps();
        push @said, "$at $steps[$at - 1]: $how" unless $how =~ /\Acannot (?:write away\/report\.pdf\.partial|make away\/report\.pdf): No space left on device\z/;
        push @left, "$at: " . names("$dir/away") if names("$dir/away") ne 'vault.plock';
    }
    is_deeply([ \@said, \@left ], [ [], [] ], 'and one whose every step fails in turn says which file could not be made, and leaves nothing');

    # That a file keeps its name is one bit of the flags, the eighth, which
    # anyone may read and which is under the key as every flag is.
    my $mended = sub {
        my ($file) = @_;
        substr($file, 299, 8, Crypt::Symmetric::Primitives::BLAKE2b->new(bytes => 8, personal => 'piclock header')->add(substr $file, 0, 299)->digest);
        return $file;
    };
    my $flag = sub { my ($file, $bits) = @_; substr($file, 8, 4, pack 'V', unpack('V', substr $file, 8, 4) ^ $bits); return $mended->($file) };
    my ($with, $without, $tree) = map { slurp("$dir/$_") } 'away/vault.plock', 'bare.plock', 'tree.plock';
    is(join(' ', map { unpack 'V', substr $_, 8, 4 } $with, $without, $tree), '130 2 0', 'the flags of a file that keeps its name, of one that keeps none, and of a directory');
    ok($mended->($with) eq $with, 'the check of a header is the one a second hand works out');
    is(derived(sub { Picture::Lock->verify(locked => $flag->($with, 0x80), @one) }), 'cannot unlock after 1', 'a file whose flag is taken away, with its check put right, does not open');
    is(derived(sub { Picture::Lock->verify(locked => $flag->($without, 0x80), @one) }), 'cannot unlock after 1', 'nor does one that is given the flag');
    is(derived(sub { Picture::Lock->verify(locked => $flag->($tree, 0x80), @one) }), 'made by a later version of Picture::Lock after 0',
        'a directory that says it keeps a name is of a later making, and nothing is derived for it');
    is(derived(sub { Picture::Lock->verify(locked => $flag->($with, 0x100), @one) }), 'made by a later version of Picture::Lock after 0', 'as is a flag that nothing here knows');

    # The locked file is what says where the file goes, and it is damaged
    # like any other.
    my $whole = slurp("$dir/away/vault.plock");
    put("$dir/away/cut.plock", substr $whole, 0, -1);
    is(ended(sub { Picture::Lock->unlock(from => "$dir/away/cut.plock", @one) }), 'damaged at chunk 0', 'a locked file that is a byte short is damaged');
    is(names("$dir/away"), 'cut.plock vault.plock', 'and nothing is made of it');
    unlink "$dir/away/cut.plock";
}

# ---- bytes ----------------------------------------------------------------------- #

{
    my $dir    = fresh();
    my $secret = "what is kept\0and a zero byte, and \xff" . noise(70_000);
    my $before = names($scratch);
    my $locked = Picture::Lock->lock(data => $secret, @one);
    ok(!ref $locked && length($locked) > length $secret, 'bytes are locked with no file named, and what comes back is the locked file itself');
    is(names($scratch), $before, 'nothing was made on the disk for it');
    Picture::Lock->lock(directory => $dir, to => "$dir.plock", @one);
    is(substr($locked, 0, 8), substr(slurp("$dir.plock"), 0, 8), 'it begins as every locked file does');

    ok(Picture::Lock->unlock(locked => $locked, @one) eq $secret, 'and it is unlocked from memory to the bytes it was');
    is(told(Picture::Lock->info(locked => $locked)), 'holds bytes inside 0 pictures 5/13/-', 'info reads it from memory as from a file');
    is_deeply(Picture::Lock->verify(locked => $locked, @one), { records => 1, bytes => length $secret, length => length $locked, holds => 'bytes' }, 'so does verify');
    is_deeply(Picture::Lock->list(locked => $locked, @one), [ { type => 'bytes', path => '', size => length $secret } ], 'and list, which has one entry and no name');
    is(ended(sub { Picture::Lock->unlock(locked => $locked, image_bytes => $harbour, clicks => [ reverse @$five ]) }), 'cannot unlock', 'other clicks do not open it');
    is(ended(sub { Picture::Lock->unlock(locked => substr($locked, 0, -1), @one) }), 'damaged at chunk 1', 'a byte short, it is damaged');
    is(ended(sub { Picture::Lock->unlock(locked => substr($locked, 0, 100), @one) }), 'damaged data', 'and so is one that ends in its header');
    is(ended(sub { Picture::Lock->unlock(locked => 'not a locked file at all', @one) }), 'not made by Picture::Lock', 'what is not a locked file is said not to be one');
    is(ended(sub { Picture::Lock->unlock(locked => '', @one) }), 'not made by Picture::Lock', 'nor are no bytes at all');

    for my $case ([ 'no bytes', '' ], [ 'one byte', 'x' ]) {
        my ($what, $bytes) = @$case;
        my $made = Picture::Lock->lock(data => $bytes, @one);
        ok(Picture::Lock->unlock(locked => $made, @one) eq $bytes, "$what are locked and come back");
    }

    my $made = Picture::Lock->lock(data => $secret, to => "$dir/kept.plock", @one);
    is_deeply($made, { records => 1, bytes => length $secret, length => -s "$dir/kept.plock", told => [] }, 'bytes are locked into a file where one is named');
    ok(slurp("$dir/kept.plock") ne $locked && length(slurp("$dir/kept.plock")) == length $locked, 'which is as long as the one in memory, and is not the same bytes');
    ok(Picture::Lock->unlock(from => "$dir/kept.plock", @one) eq $secret, 'it is unlocked to memory from the file');
    is_deeply(Picture::Lock->unlock(from => "$dir/kept.plock", to => "$dir/kept", @one), { records => 1, bytes => length $secret, holds => 'bytes', times => 0, told => [] }, 'or to a file');
    ok(slurp("$dir/kept") eq $secret, 'which holds them');
    is(sprintf('%04o', (stat "$dir/kept")[2] & 07777), '0600', 'and is its owner\'s alone');

    is(derived(sub { Picture::Lock->unlock(from => "$dir.plock", image_bytes => $harbour, clicks => [ reverse @$five ]) }),
        'unlock needs to: what is locked is a directory, and only bytes are handed back after 0', 'a directory is not handed back as bytes, and nothing is derived to say so');

    my $most = "\0" x (64 * 1024 * 1024 + 1);
    is(ended(sub { Picture::Lock->lock(data => $most, @one) }), 'lock: data is at most 64 MiB', 'one byte more than 64 MiB is refused, with the limit in words');
}

# ---- a list of pictures ---------------------------------------------------------- #

{
    my $dir = fresh();
    mkdir "$dir/tree" or die "cannot make $dir/tree: $!";
    put("$dir/tree/a", 'held');
    Picture::Lock->lock(directory => "$dir/tree", to => "$dir/set.plock", pictures => \@set);
    is(told(Picture::Lock->info("$dir/set.plock")), 'holds directory inside 0 pictures 3/13/- 2/13/- 4/13/-',
        'a directory locked with three pictures says how many there are, and for each its clicks and its radius');
    is(join(' ', @{ Picture::Lock->info("$dir/set.plock") }{qw(clicks radius)}), '3 13', 'the clicks and the radius at the top are the first picture\'s');
    is(derived(sub { Picture::Lock->verify(from => "$dir/set.plock", pictures => \@set) }), 'done after 1', 'it opens with the three in order, and one derivation is all that is run');
    is_deeply(Picture::Lock->unlock(from => "$dir/set.plock", to => "$dir/back", pictures => \@set), { records => 2, bytes => 4, holds => 'directory', times => 0, told => [] }, 'and unlocks');
    is(slurp("$dir/back/a"), 'held', 'to what was locked');

    my %tried = (
        'the clicks of one picture on another of its size' => [ { image_bytes => $harbour, clicks => [ [ 40, 60 ], [ 300, 220 ], [ 88, 901 ] ] }, @set[ 1, 2 ] ],
        'a wrong first picture'           => [ { image_bytes => png(1920, 1080, 'another'), clicks => $on[0] }, @set[ 1, 2 ] ],
        'a wrong last picture'            => [ @set[ 0, 1 ], { image_bytes => png(1600, 900, 'another'), clicks => $on[2] } ],
        'a wrong click on the first'      => [ { image_bytes => $harbour, clicks => [ [ 500, 500 ], @{ $on[0] }[ 1, 2 ] ] }, @set[ 1, 2 ] ],
        'a wrong click on the last'       => [ @set[ 0, 1 ], { image_bytes => $map, clicks => [ @{ $on[2] }[ 0 .. 2 ], [ 5, 5 ] ] } ],
    );
    is_deeply({ map { $_ => derived(sub { Picture::Lock->verify(from => "$dir/set.plock", pictures => $tried{$_}) }) } keys %tried },
        { map { $_ => 'cannot unlock after 1' } keys %tried },
        'a wrong picture and a wrong click, first or last, are one answer after one derivation');
    is(derived(sub { Picture::Lock->verify(from => "$dir/set.plock", pictures => [ @set[ 1, 0, 2 ] ]) }), "$NUMBER after 0",
        'the pictures in another order, where each then brings another number of clicks than its place takes, are refused for that');
    is(derived(sub { Picture::Lock->verify(from => "$dir/set.plock", pictures => [ @set[ 0, 1 ] ]) }), "$PICTURES after 0", 'two pictures for three are refused before any');
    is(derived(sub { Picture::Lock->verify(from => "$dir/set.plock", @one) }), "$PICTURES after 0", 'and one, given as an image and its clicks');
    is(derived(sub { Picture::Lock->verify(from => "$dir/set.plock", pictures => [ @set[ 0, 1 ], { image_bytes => $map, clicks => [ @{ $on[2] }[ 0 .. 2 ] ] } ]) }),
        "$NUMBER after 0", 'and three clicks on a picture that takes four');
    is(derived(sub { Picture::Lock->verify(from => "$dir/set.plock", clicks => \@run) }), "$PICTURES after 0", 'and clicks alone, for its pictures are not inside it');
    {
        # Two pictures that take as many clicks each: the clicks of one given to the other.
        my @pair   = ({ image_bytes => $harbour, clicks => [ [ 412, 96 ], [ 1310, 540 ] ] }, { image_bytes => $cat, clicks => [ [ 40, 60 ], [ 300, 220 ] ] });
        my $locked = Picture::Lock->lock(data => 'x', pictures => \@pair);
        is(derived(sub { Picture::Lock->verify(locked => $locked, pictures => [ { image_bytes => $harbour, clicks => $pair[1]{clicks} }, { image_bytes => $cat, clicks => $pair[0]{clicks} } ]) }),
            'cannot unlock after 1', 'the clicks of one picture given to another that takes as many do not open it');
        is(derived(sub { Picture::Lock->verify(locked => $locked, pictures => [ @pair[ 1, 0 ] ]) }), 'cannot unlock after 1', 'nor do the two pictures with their own clicks, the other way round');
    }

    my @count;
    for my $many (1 .. 8) {
        my @pictures = map { { image_bytes => png(640 + $_, 480, "picture $_"), clicks => [ [ 10 * $_, 20 * $_ ] ] } } 1 .. $many;
        $pictures[0]{clicks} = [ [ 10, 20 ], [ 100, 200 ], [ 300, 100 ], [ 500, 400 ] ] if $many == 1;
        push @{ $pictures[0]{clicks} }, [ 600, 50 ], [ 30, 300 ] if $many == 2;
        push @{ $pictures[0]{clicks} }, [ 600, 50 ] if $many == 3;
        my $locked = eval { Picture::Lock->lock(data => "held by $many", pictures => \@pictures) };
        push @count, defined $locked && Picture::Lock->unlock(locked => $locked, pictures => \@pictures) eq "held by $many" ? $many : "$many: $@";
    }
    is_deeply(\@count, [ 1 .. 8 ], 'one to eight pictures lock and open, a picture with a single click among them');
    my @nine = map { { image_bytes => png(640, 480, "picture $_"), clicks => [ [ 10, 20 ] ] } } 1 .. 9;
    like(ended(sub { Picture::Lock->lock(data => 'x', pictures => \@nine) }), qr/\Alock: pictures are an array of 1 to 8 hashes/, 'nine are refused');
    like(ended(sub { Picture::Lock->lock(data => 'x', pictures => []) }), qr/\Alock: pictures are an array of 1 to 8 hashes/, 'and none');

    # The rules of a list, each at its edge.
    my $small = png(640, 480, 'small');
    my $other = png(640, 480, 'other');
    my $in_a_list = 'lock: a list of pictures takes at least 4 clicks in all, and each picture 1 to 16';
    my @rules = (
        [ 'three clicks in all',                [ { image_bytes => $small, clicks => [ [ 10, 10 ], [ 200, 200 ] ] }, { image_bytes => $other, clicks => [ [ 10, 10 ] ] } ], $in_a_list ],
        [ 'four in all',                        [ { image_bytes => $small, clicks => [ [ 10, 10 ], [ 200, 200 ] ] }, { image_bytes => $other, clicks => [ [ 10, 10 ], [ 300, 300 ] ] } ], 'done' ],
        [ 'seventeen on one picture of two',    [ { image_bytes => $small, clicks => [ map { [ 30 * $_, 20 * $_ ] } 1 .. 17 ] }, { image_bytes => $other, clicks => [ [ 10, 10 ] ] } ], $in_a_list ],
        [ 'sixteen on one picture of two',      [ { image_bytes => $small, clicks => [ map { [ 30 * $_, 20 * $_ ] } 1 .. 16 ] }, { image_bytes => $other, clicks => [ [ 10, 10 ] ] } ], 'done' ],
        [ 'no click on a picture',              [ { image_bytes => $small, clicks => [ [ 10, 10 ], [ 200, 200 ], [ 400, 100 ], [ 600, 400 ] ] }, { image_bytes => $other, clicks => [] } ], $in_a_list ],
        [ 'four clicks in one place on one picture alone', [ { image_bytes => $small, clicks => [ ([ 100, 100 ]) x 4 ] } ], 'at least three clicks must be in different places' ],
        [ 'the same four, one on each of four pictures', [ map { { image_bytes => png(640, 480, "of four $_"), clicks => [ [ 100, 100 ] ] } } 1 .. 4 ], 'done' ],
        [ 'three in one place and one on another picture', [ { image_bytes => $small, clicks => [ ([ 100, 100 ]) x 3 ] }, { image_bytes => $other, clicks => [ [ 100, 100 ] ] } ], 'at least three clicks must be in different places' ],
        [ 'two places on one picture and one on another', [ { image_bytes => $small, clicks => [ [ 100, 100 ], [ 100, 100 ], [ 400, 300 ] ] }, { image_bytes => $other, clicks => [ [ 100, 100 ] ] } ], 'done' ],
        [ 'a click off one picture of two',     [ { image_bytes => $small, clicks => [ [ 10, 10 ], [ 200, 200 ], [ 640, 100 ] ] }, { image_bytes => $other, clicks => [ [ 10, 10 ] ] } ], 'a click is outside the image' ],
        [ 'the same picture twice',             [ { image_bytes => $small, clicks => [ [ 10, 10 ], [ 200, 200 ] ] }, { image_bytes => $small, clicks => [ [ 10, 10 ], [ 300, 300 ] ] } ], 'done' ],
    );
    is_deeply([ map { my $case = $_; "$case->[0]: " . ended(sub { Picture::Lock->lock(data => 'x', pictures => $case->[1]) }) } @rules ],
        [ map { "$_->[0]: $_->[2]" } @rules ], 'a list takes four clicks in all and one to sixteen on each, three of them in different places, and clicks on different pictures are in different places');

    # Each picture has a radius of its own, from its own size or as it is given.
    my $locked = Picture::Lock->lock(data => 'x', pictures => [ { image_bytes => $harbour, clicks => $on[0], radius => 40 }, { image_bytes => $cat, clicks => $on[1] } ]);
    is(told(Picture::Lock->info(locked => $locked)), 'holds bytes inside 0 pictures 3/40/- 2/13/-', 'a radius is given picture by picture');
    like(ended(sub { Picture::Lock->lock(data => 'x', pictures => [ { image_bytes => $harbour, clicks => $on[0], radius => 12 }, $set[1] ]) }), qr/\Alock: the radius is one of/, 'and one off the ladder is refused');
}

# ---- the key of a list, worked out a second time --------------------------------- #

# A file that three pictures lock is opened here by a second hand: from the
# primitives and from what Picture::Lock::Format says, with nothing of the
# engine's own key schedule. Then it is forged as someone who has the key
# could forge it: its key check changed, and its master key sealed again over
# the change. A reader that looked at the seal alone would open that.
{
    my $locked = Picture::Lock->lock(data => 'what three pictures keep', pictures => \@set);
    my $hashed = sub {
        my (%a) = @_;
        my @with = (bytes => $a{bytes}, personal => $a{personal});
        push @with, key => $a{key} if defined $a{key};
        return Crypt::Symmetric::Primitives::BLAKE2b->new(@with)->add($a{message} // '')->digest;
    };
    my $flags = unpack 'V', substr $locked, 8, 4;
    my ($memory, $passes, $lanes) = unpack 'V3', substr $locked, 12, 12;
    my $more  = substr $locked, 307, 2 * 136 + 8;
    my $nonce = substr $locked, 195, 24;
    is(join(' ', $flags >> 1 & 3, $flags >> 3 & 1, ($flags >> 4 & 7) + 1), '2 0 3', 'its flags say bytes, pictures that are not inside it, and three of them');
    is(substr($more, -8), $hashed->(message => substr($more, 0, -8), bytes => 8, personal => 'piclock more'),
        'what follows its header ends in a check of itself that anyone can work out');

    # The click bytes of each picture, in order: every click as the corner of
    # its cell, on the largest picture there is.
    my $password = '';
    for my $i (0 .. 2) {
        my ($radius, $count) = unpack 'V2', $i ? substr($more, 136 * ($i - 1), 8) : substr($locked, 24, 8);
        my @offsets = unpack 'V32', $i ? substr($more, 136 * ($i - 1) + 8, 128) : substr($locked, 48, 128);
        my $side    = 2 * $radius + 1;
        $password .= pack 'V5', 1, $radius, 16777216, 16777216, $count;
        for my $n (0 .. $count - 1) {
            my ($x, $y)   = @{ $on[$i][$n] };
            my ($dx, $dy) = @offsets[ 2 * $n, 2 * $n + 1 ];
            $password .= pack 'V2', POSIX::floor(($x - $dx) / $side) * $side + $dx, POSIX::floor(($y - $dy) / $side) * $side + $dy;
        }
    }
    my @hashes = map { $hashed->(message => $_->{image_bytes}, bytes => 64, personal => 'piclock image') } @set;
    my $unlock = Crypt::Symmetric::Primitives::argon2id(
        password => $password,
        salt     => substr($locked, 32, 16),
        secret   => $hashed->(message => join('', @hashes), bytes => 64, personal => 'piclock set'),
        data     => 'piclock 1 container' . $hashed->(message => $more, bytes => 32, personal => 'piclock bound'),
        memory   => $memory, passes => $passes, lanes => $lanes, bytes => 32);
    my $wrap = $hashed->(bytes => 32, key => $unlock, personal => 'piclock wrap');
    ok(substr($locked, 219, 32) eq $hashed->(message => substr($locked, 0, 219), bytes => 32, key => $unlock, personal => 'piclock check'),
        'its key check is the one a second hand works out, from the click bytes of each picture in order, the hash of their hashes, and what follows the header bound in');
    my $master = eval { Crypt::Symmetric::Primitives::open_sealed($wrap, $nonce, substr($locked, 251, 48), substr $locked, 0, 251) };
    is(length($master // ''), 32, 'and its master key opens under the key made from that one');

    my $changed = sub { my ($file, $at, $bit) = @_; substr($file, $at, 1, chr(ord(substr $file, $at, 1) ^ $bit)); return $file };
    my $mended  = sub { my ($file) = @_; substr($file, 299, 8, $hashed->(message => substr($file, 0, 299), bytes => 8, personal => 'piclock header')); return $file };
    my $sealed  = sub { my ($file) = @_; substr($file, 251, 48, Crypt::Symmetric::Primitives::seal($wrap, $nonce, $master, substr $file, 0, 251)); return $mended->($file) };
    ok($sealed->($locked) eq $locked, 'sealed again and mended with nothing changed, it is the same file byte for byte');
    is(derived(sub { Picture::Lock->unlock(locked => $sealed->($changed->($locked, 219 + 7, 0x10)), pictures => \@set) }), 'cannot unlock after 1',
        'a file whose seal is right and whose key check is not does not open');
    is(derived(sub { Picture::Lock->unlock(locked => $mended->($changed->($locked, 251 + 5, 0x01)), pictures => \@set) }), 'cannot unlock after 1',
        'nor does one whose key check is right and whose sealed key has a bit changed');
}

# ---- pictures inside the file ---------------------------------------------------- #

{
    my $dir = fresh();
    put("$dir/notes.txt", 'some notes');
    put("$dir/harbour.png", $harbour);
    my @files = ({ image => "$dir/harbour.png", clicks => $on[0] }, { image_bytes => $cat, clicks => $on[1] }, { image_bytes => $map, clicks => $on[2] });
    Picture::Lock->lock(file => "$dir/notes.txt", to => "$dir/notes.plock", pictures => \@files, bake => 1);
    my $locked = slurp("$dir/notes.plock");
    is(told(Picture::Lock->info("$dir/notes.plock")), 'holds file inside 1 pictures 3/13/' . length($harbour) . ' 2/13/' . length($cat) . ' 4/13/' . length($map),
        'a file locked with its pictures inside says so, and how long each picture is');
    is(Picture::Lock->info("$dir/notes.plock")->{chunks}, 1, 'and its chunks are counted from where the pictures end');
    is_deeply([ Picture::Lock->pictures("$dir/notes.plock") ], [ $harbour, $cat, $map ], 'anyone is given the pictures, byte for byte and in order');
    is_deeply([ Picture::Lock->pictures(locked => $locked) ], [ $harbour, $cat, $map ], 'from memory as from the file');
    ok(index($locked, $cat) > 0, 'they stand in the file in the clear');

    is(derived(sub { Picture::Lock->unlock(from => "$dir/notes.plock", to => "$dir/back.txt", clicks => \@run) }), 'done after 1',
        'it is unlocked with clicks alone, given as one run that the file deals out to its pictures, after one derivation');
    is(slurp("$dir/back.txt"), 'some notes', 'to what was locked');
    is(ended(sub { Picture::Lock->verify(from => "$dir/notes.plock", clicks => join ' ', map { "$_->[0],$_->[1]" } @run) }), 'done', 'the run may be text');
    is(ended(sub { Picture::Lock->verify(from => "$dir/notes.plock", pictures => [ map { { clicks => $_ } } @on ]) }), 'done', 'or the clicks may come picture by picture');
    is(ended(sub { Picture::Lock->verify(locked => $locked, clicks => \@run) }), 'done', 'and the file may be in memory');
    is_deeply(Picture::Lock->list(from => "$dir/notes.plock", clicks => \@run)->[0]{size}, 10, 'list reads it the same way');

    is(derived(sub { Picture::Lock->verify(from => "$dir/notes.plock", clicks => [ @run[ 0 .. 7 ] ]) }), "$NUMBER after 0", 'a run one click short is refused before anything is derived');
    is(derived(sub { Picture::Lock->verify(from => "$dir/notes.plock", clicks => [ @run, [ 1, 1 ] ]) }), "$NUMBER after 0", 'and one too long');
    is(derived(sub { Picture::Lock->verify(from => "$dir/notes.plock", clicks => [ (@run) x 15 ]) }), "$NUMBER after 0", 'and one longer than any set takes');
    is(derived(sub { Picture::Lock->verify(from => "$dir/notes.plock", clicks => [ reverse @run ]) }), 'cannot unlock after 1', 'the right clicks in another order do not open it');
    is(derived(sub { Picture::Lock->verify(from => "$dir/notes.plock", pictures => [ map { { clicks => $_ } } @on[ 0, 1 ] ]) }), "$PICTURES after 0", 'clicks for two pictures of three are refused');
    is(derived(sub { Picture::Lock->verify(from => "$dir/notes.plock", pictures => [ map { { clicks => $_ } } @on[ 1, 0, 2 ] ]) }), "$NUMBER after 0", 'and the clicks of one picture given to another');
    is(derived(sub { Picture::Lock->verify(from => "$dir/notes.plock", pictures => \@set) }), "$PICTURES after 0", 'given the pictures as well it is refused: it has its own');
    is(derived(sub { Picture::Lock->verify(from => "$dir/notes.plock", @one) }), "$PICTURES after 0", 'and given one');

    # A byte of a picture inside is changed.
    {
        my $at   = index($locked, $cat) + length($cat) - 1;
        my $hurt = $locked;
        substr($hurt, $at, 1) ^= "\1";
        is(derived(sub { Picture::Lock->verify(locked => $hurt, clicks => \@run) }), 'damaged data after 0', 'a file with one byte of a picture changed is called damaged, and no click is tried against it');
        is(ended(sub { Picture::Lock->pictures(locked => $hurt) }), 'damaged data', 'and its pictures are not given out');
        is(ended(sub { Picture::Lock->verify(locked => substr($locked, 0, index($locked, $map) + 5), clicks => \@run) }), 'damaged data', 'one that ends inside a picture is damaged too');
    }

    # What holds the secret up where the pictures are not one.
    my @seven = ({ image_bytes => $harbour, clicks => $on[0] }, { image_bytes => $map, clicks => $on[2] });
    is(ended(sub { Picture::Lock->lock(data => 'x', pictures => \@seven, bake => 1) }), 'with its pictures inside and no passphrase a file takes at least 8 clicks',
        'seven clicks with the pictures inside and no passphrase are refused');
    is(ended(sub { Picture::Lock->lock(data => 'x', pictures => [ $seven[0], { image_bytes => $map, clicks => [ @{ $on[2] }, [ 5, 5 ] ] } ], bake => 1) }), 'done', 'eight are taken');
    is(ended(sub { Picture::Lock->lock(data => 'x', pictures => \@seven) }), 'done', 'seven are taken where the pictures stay outside');
    my $four = Picture::Lock->lock(data => 'kept', image_bytes => $harbour, clicks => [ @$five[ 0 .. 3 ] ], passphrase => 'and a passphrase', bake => 1);
    ok(Picture::Lock->unlock(locked => $four, clicks => [ @$five[ 0 .. 3 ] ], passphrase => 'and a passphrase') eq 'kept', 'and four with a passphrase, which opens it with them');
    is(ended(sub { Picture::Lock->unlock(locked => $four, clicks => [ @$five[ 0 .. 3 ] ]) }),
        'a passphrase is expected and none was given, or one was given and none is expected', 'and without which it is refused');

    # What such a file asks by default.
    {
        local $Picture::Lock::MEMORY_INSIDE = 16384;
        my $eight = [ @$five, [ 200, 200 ], [ 700, 700 ], [ 1500, 900 ] ];
        is(Picture::Lock->info(locked => Picture::Lock->lock(data => 'x', image_bytes => $harbour, clicks => $eight, bake => 1))->{memory}, 16384,
            'with its pictures inside and no passphrase a file asks for $Picture::Lock::MEMORY_INSIDE');
        is(Picture::Lock->info(locked => Picture::Lock->lock(data => 'x', image_bytes => $harbour, clicks => $eight, bake => 1, passphrase => 'p'))->{memory}, 8192,
            'with a passphrase it asks for what any file does');
        is(Picture::Lock->info(locked => Picture::Lock->lock(data => 'x', image_bytes => $harbour, clicks => $eight, bake => 1, memory => 32768))->{memory}, 32768,
            'and told how much, it asks for that');
        is(Picture::Lock->info(locked => Picture::Lock->lock(data => 'x', image_bytes => $harbour, clicks => $eight, bake => 0))->{memory}, 8192,
            'a bake that is not asked for is none');
    }

    # What cannot go inside.
    my $eight = [ @$five, [ 200, 200 ], [ 700, 700 ], [ 1500, 900 ] ];
    like(ended(sub { Picture::Lock->lock(data => 'x', image_hash => Picture::Lock::_image_hash($harbour), width => 1920, height => 1080, clicks => $eight, bake => 1) }),
        qr/\Alock: a picture that goes inside comes as image or image_bytes/, 'a picture given as its hash cannot go inside');
    is(ended(sub { Picture::Lock->lock(data => 'x', image_bytes => 'no size to read', width => 1920, height => 1080, clicks => $eight, bake => 1) }),
        'lock: a picture that goes inside is one whose size can be read from its own bytes', 'nor one whose size cannot be read from it');
    my $large = png(1920, 1080, "\0" x (32 * 1024 * 1024));
    is(ended(sub { Picture::Lock->lock(data => 'x', image_bytes => $large, clicks => $eight, bake => 1) }), 'lock: a picture that goes inside is 1 byte to 32 MiB', 'nor one of more than 32 MiB');
    {
        open my $out, '>:raw', "$dir/large.png" or die "cannot write $dir/large.png: $!";
        print {$out} png(1920, 1080, '');
        seek $out, 32 * 1024 * 1024, 0;
        print {$out} 'x';
        close $out or die "cannot write $dir/large.png: $!";
        is(ended(sub { Picture::Lock->lock(data => 'x', image => "$dir/large.png", clicks => $eight, bake => 1) }),
            'lock: large.png is not a picture that can go inside: one is 1 byte to 32 MiB', 'given as a file or as bytes');
        is(ended(sub { Picture::Lock->lock(data => 'x', image => "$dir/none.png", clicks => $eight, bake => 1) }), "cannot read none.png: $NOT_THERE", 'a picture that is not there is said to be so');
    }
    undef $large;

    # A picture kept outside is the owner's, and is not in the file.
    my $outside = Picture::Lock->lock(data => 'x', pictures => \@set);
    ok(index($outside, $cat) < 0, 'a file that keeps its pictures outside holds none of their bytes');
    is_deeply([ Picture::Lock->pictures(locked => $outside) ], [], 'and has none to give');
}

# ---- what the doors will not take ------------------------------------------------ #

{
    my $dir = fresh();
    put("$dir/f", 'x');
    my $locked = Picture::Lock->lock(data => 'x', pictures => \@set);
    my @wrong = (
        [ 'a file and bytes at once',        sub { Picture::Lock->lock(file => "$dir/f", data => 'x', to => "$dir/x", @one) },               qr/\Alock takes one of directory, file and data/ ],
        [ 'a file and a directory',          sub { Picture::Lock->lock(file => "$dir/f", directory => $dir, to => "$dir/x", @one) },           qr/\Alock takes one of directory, file and data/ ],
        [ 'a file with nowhere to go',       sub { Picture::Lock->lock(file => "$dir/f", @one) },                                               qr/\Alock needs to/ ],
        [ 'a file to be removed',            sub { Picture::Lock->lock(file => "$dir/f", to => "$dir/x", @one, remove => 1) },                  qr/\Alock: remove is for a directory/ ],
        [ 'pictures and an image',           sub { Picture::Lock->lock(data => 'x', pictures => \@set, image_bytes => $harbour) },              qr/\Alock takes a list of pictures, or one image and its clicks, and not both/ ],
        [ 'pictures and clicks',             sub { Picture::Lock->lock(data => 'x', pictures => \@set, clicks => $five) },                      qr/\Alock takes a list of pictures, or one image and its clicks, and not both/ ],
        [ 'pictures and a radius',           sub { Picture::Lock->lock(data => 'x', pictures => \@set, radius => 13) },                         qr/\Alock takes a list of pictures, or one image and its clicks, and not both/ ],
        [ 'pictures that are no list',       sub { Picture::Lock->lock(data => 'x', pictures => { %{ $set[0] } }) },                            qr/\Alock: pictures are an array of 1 to 8 hashes, each with an image and its clicks/ ],
        [ 'a picture that is no hash',       sub { Picture::Lock->lock(data => 'x', pictures => [ $set[0], [ $cat, $on[1] ] ]) },               qr/\Alock: pictures are an array of 1 to 8 hashes/ ],
        [ 'a name no picture has',           sub { Picture::Lock->lock(data => 'x', pictures => [ { %{ $set[0] }, colour => 'red' } ]) },        qr/\Alock does not know 'colour'/ ],
        [ 'a picture with no image',         sub { Picture::Lock->lock(data => 'x', pictures => [ $set[0], { clicks => $on[1] } ]) },           qr/\Alock takes one of image, image_bytes and image_hash/ ],
        [ 'a picture with two',              sub { Picture::Lock->lock(data => 'x', pictures => [ { %{ $set[0] }, image => "$dir/f" } ]) },      qr/\Alock takes one of image, image_bytes and image_hash/ ],
        [ 'a picture with no clicks',        sub { Picture::Lock->lock(data => 'x', pictures => [ $set[0], { image_bytes => $cat } ]) },        qr/\Alock needs clicks/ ],
        [ 'clicks that are not clicks',      sub { Picture::Lock->lock(data => 'x', pictures => [ $set[0], { image_bytes => $cat, clicks => [ [ 1 ] ] } ]) }, qr/\Alock: clicks are an array of \[x, y\] pairs/ ],
        [ 'a width with no height',          sub { Picture::Lock->lock(data => 'x', pictures => [ { %{ $set[0] }, width => 1920 } ]) },          qr/\Alock: width and height go together/ ],
        [ 'a size that is not the picture\'s', sub { Picture::Lock->lock(data => 'x', pictures => [ { %{ $set[0] }, width => 9, height => 9 } ]) }, qr/\Alock: width and height are not those of the image/ ],
        [ 'bytes wider than a byte',         sub { Picture::Lock->lock(data => "\x{100}", @one) },                                              qr/Wide character/ ],
        [ 'a radius for a picture to open',  sub { Picture::Lock->verify(locked => $locked, pictures => [ { %{ $set[0] }, radius => 13 }, @set[ 1, 2 ] ]) }, qr/\Averify does not know 'radius'/ ],
        [ 'some pictures with and some without', sub { Picture::Lock->verify(locked => $locked, pictures => [ $set[0], { clicks => $on[1] }, $set[2] ]) }, qr/\Averify: every picture of a list comes with its image, or none of them does/ ],
        [ 'a size with clicks alone',        sub { Picture::Lock->verify(locked => $locked, clicks => \@run, width => 9, height => 9) },         qr/\Averify: width and height go with an image/ ],
        [ 'no picture and no clicks',        sub { Picture::Lock->verify(locked => $locked) },                                                  qr/\Averify takes one of image, image_bytes and image_hash/ ],
        [ 'a list with a picture of no clicks', sub { Picture::Lock->verify(locked => $locked, pictures => [ { clicks => $on[0] }, {}, { clicks => $on[2] } ]) }, qr/\Averify needs clicks/ ],
        [ 'a zero byte in a file\'s path',   sub { Picture::Lock->lock(file => "$dir/f\0g", to => "$dir/x", @one) },                            qr/\Alock: a path may not hold a zero byte/ ],
        [ 'info of two things',              sub { Picture::Lock->info(from => "$dir/f", locked => $locked) },                                  qr/\Ainfo takes a file, or one of from and locked/ ],
        [ 'info of nothing',                 sub { Picture::Lock->info() },                                                                     qr/\Ainfo takes a file, or one of from and locked/ ],
        [ 'pictures of a name it does not know', sub { Picture::Lock->pictures(file => "$dir/f") },                                             qr/\Apictures does not know 'file'/ ],
        [ 'pictures of what is not a locked file', sub { Picture::Lock->pictures("$dir/f") },                                                   qr/\Anot made by Picture::Lock/ ],
        [ 'pictures of what is not there',   sub { Picture::Lock->pictures("$dir/none") },                                                      qr/\Acannot read \S+none: \Q$NOT_THERE\E/ ],
    );
    for my $case (@wrong) {
        my ($what, $code, $message) = @$case;
        ok(!eval { $code->(); 1 } && $@ =~ $message, "refused: $what") or diag($@);
    }
    is(names($dir), 'f', 'and nothing was made for any of them');
}

# ---- a list read once ------------------------------------------------------------ #

{
    package Picture::Lock::Test::Counted;
    sub TIEHASH  { my ($class, %held) = @_; return bless { held => {%held}, fetched => {} }, $class }
    sub FETCH    { my ($self, $key) = @_; $self->{fetched}{$key}++; return $self->{held}{$key} }
    sub FIRSTKEY { my ($self) = @_; my @keys = sort keys %{ $self->{held} }; $self->{at} = 1; return $keys[0] }
    sub NEXTKEY  { my ($self) = @_; my @keys = sort keys %{ $self->{held} }; return $keys[ $self->{at}++ ] }
    sub EXISTS   { my ($self, $key) = @_; return exists $self->{held}{$key} }

    package Picture::Lock::Test::Listed;
    sub TIEARRAY  { my ($class, @held) = @_; return bless { held => [@held], fetched => [] }, $class }
    sub FETCH     { my ($self, $at) = @_; $self->{fetched}[$at]++; return $self->{held}[$at] }
    sub FETCHSIZE { my ($self) = @_; return scalar @{ $self->{held} } }
}

{
    my (@tied, @objects);
    for my $picture (@set) {
        tie my %one, 'Picture::Lock::Test::Counted', %$picture;
        push @objects, tied %one;
        push @tied, \%one;
    }
    tie my @list, 'Picture::Lock::Test::Listed', @tied;
    my $locked = Picture::Lock->lock(data => 'read once', pictures => \@list);
    is_deeply([ map { my $seen = $_->{fetched}; join ' ', map { "$_ $seen->{$_}" } sort keys %$seen } @objects ], [ ('clicks 1 image_bytes 1') x 3 ],
        'each name of each picture of a tied list is fetched once where a file is locked');
    is_deeply(tied(@list)->{fetched}, [ 1, 1, 1 ], 'and each picture of the list once');
    $_->{fetched} = {} for @objects;
    tied(@list)->{fetched} = [];
    ok(Picture::Lock->unlock(locked => $locked, pictures => \@list) eq 'read once', 'what was locked with them opens with them');
    is_deeply([ map { my $seen = $_->{fetched}; join ' ', map { "$_ $seen->{$_}" } sort keys %$seen } @objects ], [ ('clicks 1 image_bytes 1') x 3 ],
        'and each is fetched once where it is opened');
    ok(Picture::Lock->unlock(locked => $locked, pictures => \@set) eq 'read once', 'the plain list opens it too');
}

done_testing;
