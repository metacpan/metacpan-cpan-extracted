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

# Another set for a locked file of any kind. A directory locked with one
# picture that stays outside is given a new header where it stands, which
# t/50-lock.t asks about. Everything else is rekeyed here: a new file is
# made beside the old, read back whole, and given the old one's name in one
# step, so the name is at every moment the old file or the new.

plan skip_all => 'this build cannot lock a directory' unless Picture::Lock::_container_supported();
plan skip_all => 'written for the disk of a POSIX system: t/57-windows.t is what Windows runs' if $^O eq 'MSWin32';

# What the system says of a thing that is not there. The words are the
# system's own and are not the same on every one, so they are asked for, in
# the plain locale the command is run in.
POSIX::setlocale(POSIX::LC_ALL(), 'C');
my $NOT_THERE = do { local $! = Errno::ENOENT(); "$!" };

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

sub ended {
    my ($code) = @_;
    return 'done' if eval { $code->(); 1 };
    (my $said = $@) =~ s/ at \S+ line \d+\.\n\z//;
    $said =~ s/\Q$scratch\E\/d\d+\///g;
    return $said;
}

sub derived {
    my ($code) = @_;
    Crypt::Symmetric::Primitives::_allocator_hook(-1);
    my $said  = ended($code);
    my $calls = Crypt::Symmetric::Primitives::_allocator_calls();
    Crypt::Symmetric::Primitives::_allocator_restore();
    return "$said after $calls";
}

# A child is ended by the system at one step, and the disk is looked at.
sub ended_at {
    my ($at, $code) = @_;
    my $child = fork // die "cannot fork: $!";
    if (!$child) {
        Picture::Lock::_container_hook(at => $at, how => 'kill');
        eval { $code->() };
        POSIX::_exit(0);
    }
    waitpid $child, 0;
    return ($? & 127) == 9 ? 'killed' : $? == 0 ? 'finished' : "left with $?";
}

my $state = 4242;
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

sub png { my ($width, $height, $rest) = @_; return "\x89PNG\r\n\x1a\n" . pack('N a4 N N', 13, 'IHDR', $width, $height) . $rest }

my $harbour = png(1920, 1080, 'a harbour');
my $cat     = png(800, 600, 'a cat');
my $map     = png(1600, 900, 'a map');
my $port    = png(1920, 1080, 'a port');
my $five    = [ [ 412, 96 ], [ 1310, 540 ], [ 88, 901 ], [ 960, 333 ], [ 1702, 77 ] ];
my $others  = [ [ 100, 100 ], [ 500, 500 ], [ 900, 900 ], [ 1300, 300 ], [ 1700, 700 ] ];
my @one     = (image_bytes => $harbour, clicks => $five);
my @on      = ([ [ 412, 96 ], [ 1310, 540 ], [ 88, 901 ] ], [ [ 40, 60 ], [ 300, 220 ] ], [ [ 700, 410 ], [ 150, 135 ], [ 1030, 567 ], [ 886, 195 ] ]);
my @set     = ({ image_bytes => $harbour, clicks => $on[0] }, { image_bytes => $cat, clicks => $on[1] }, { image_bytes => $map, clicks => $on[2] });
my @run     = map { @$_ } @on;
my $PICTURES = 'not the pictures this takes: how many there are, or whether it has its own inside';
my $PARTIAL  = qr/\.partial is there: a run that did not finish left it/;

sub told { my ($info) = @_; return join ' ', "holds $info->{holds}", "inside $info->{inside}", "passphrase $info->{passphrase}", 'pictures', map { join '/', map { $_ // '-' } @$_{qw(clicks radius length)} } @{ $info->{pictures} } }

# Whether a file opens with what is offered.
sub opens { my ($file, @with) = @_; return ended(sub { Picture::Lock->verify(from => $file, @with) }) }

# ---- from one picture to a list, and back ------------------------------------------ #

{
    my $dir = fresh();
    mkdir "$dir/tree" or die "cannot make $dir/tree: $!";
    put("$dir/tree/a", noise(200_000));
    put("$dir/tree/b", 'held');
    Picture::Lock->lock(directory => "$dir/tree", to => "$dir/t.plock", @one);
    chmod 0640, "$dir/t.plock";
    my $first = slurp("$dir/t.plock");

    is(derived(sub { Picture::Lock->rekey(file => "$dir/t.plock", @one, new_pictures => \@set) }), 'done after 3',
        'a directory locked with one picture is rekeyed to a list of three: the old set, the new, and the new file read back');
    is(names($dir), 't.plock tree', 'and nothing is left beside the file');
    is(told(Picture::Lock->info("$dir/t.plock")), 'holds directory inside 0 passphrase 0 pictures 3/13/- 2/13/- 4/13/-', 'which now says it takes three pictures');
    is(sprintf('%04o', (stat "$dir/t.plock")[2] & 07777), '0640', 'and lets others do what the old file let them');
    my $second = slurp("$dir/t.plock");
    ok(substr($second, -200_000) eq substr($first, -200_000), 'the chunks are the ones it had: they were copied, not sealed again');
    is(opens("$dir/t.plock", pictures => \@set), 'done', 'the three open it');
    is(opens("$dir/t.plock", @one), $PICTURES, 'and the one no longer does');
    Picture::Lock->unlock(from => "$dir/t.plock", to => "$dir/back", pictures => \@set);
    ok(slurp("$dir/back/a") eq slurp("$dir/tree/a") && slurp("$dir/back/b") eq 'held', 'it unlocks to what was locked');

    is(ended(sub { Picture::Lock->rekey(file => "$dir/t.plock", pictures => \@set, new_image_bytes => $port, new_clicks => $others, new_width => 1920, new_height => 1080,
        new_passphrase => 'and a passphrase') }), 'done', 'a list is rekeyed to one picture and a passphrase');
    is(told(Picture::Lock->info("$dir/t.plock")), 'holds directory inside 0 passphrase 1 pictures 5/13/-', 'which the file then says');
    is(opens("$dir/t.plock", image_bytes => $port, clicks => $others, passphrase => 'and a passphrase'), 'done', 'and they open it');
    is(opens("$dir/t.plock", pictures => \@set), $PICTURES, 'where the list no longer does');

    # Back to a plain file, which a new header where it stands is then for again.
    Picture::Lock->rekey(file => "$dir/t.plock", image_bytes => $port, clicks => $others, passphrase => 'and a passphrase', new_image_bytes => $harbour, new_clicks => $five);
    Picture::Lock::_container_hook(how => 'count');
    Picture::Lock->rekey(file => "$dir/t.plock", @one, new_clicks => $others);
    is(join(' ', Picture::Lock::_container_steps()), 'write backup header done', 'a directory with one picture outside is still rekeyed where it stands');
    is(opens("$dir/t.plock", image_bytes => $harbour, clicks => $others), 'done', 'and opens with what it was given');
}

# ---- pictures put inside, and taken out --------------------------------------------- #

{
    my $dir = fresh();
    put("$dir/notes.txt", 'some notes' . noise(70_000));
    put("$dir/harbour.png", $harbour);
    my @files = ({ image => "$dir/harbour.png", clicks => $on[0] }, @set[ 1, 2 ]);
    Picture::Lock->lock(file => "$dir/notes.txt", to => "$dir/n.plock", pictures => \@files);
    my $outside = slurp("$dir/n.plock");

    is(ended(sub { Picture::Lock->rekey(file => "$dir/n.plock", pictures => \@files, bake => 1) }), 'done', 'the pictures of a file are put inside it, with nothing else said');
    is(told(Picture::Lock->info("$dir/n.plock")), 'holds file inside 1 passphrase 0 pictures 3/13/' . length($harbour) . ' 2/13/' . length($cat) . ' 4/13/' . length($map),
        'and the file says it has them, and still holds one file');
    is_deeply([ Picture::Lock->pictures("$dir/n.plock") ], [ $harbour, $cat, $map ], 'they are in it byte for byte, the one that was read from its file among them');
    is(opens("$dir/n.plock", clicks => \@run), 'done', 'and clicks alone open it');
    is(opens("$dir/n.plock", pictures => \@files), $PICTURES, 'where the pictures brought to it are refused');
    is(length(slurp("$dir/n.plock")) - length($outside), 3 * 12 + length($harbour) + length($cat) + length($map), 'it is longer by the pictures, and by twelve bytes for each');

    is(ended(sub { Picture::Lock->rekey(file => "$dir/n.plock", clicks => \@run, new_passphrase => 'kept in a head') }), 'done', 'given a passphrase and nothing else, it keeps its pictures inside');
    is(told(Picture::Lock->info("$dir/n.plock")), 'holds file inside 1 passphrase 1 pictures 3/13/' . length($harbour) . ' 2/13/' . length($cat) . ' 4/13/' . length($map), 'as it says');
    is(opens("$dir/n.plock", clicks => \@run, passphrase => 'kept in a head'), 'done', 'the same clicks open it, with the passphrase');
    is(opens("$dir/n.plock", pictures => [ map { { clicks => $_ } } @on ], passphrase => 'kept in a head'), 'done', 'given picture by picture as well');

    is(ended(sub { Picture::Lock->rekey(file => "$dir/n.plock", pictures => [ map { { clicks => $_ } } @on ], passphrase => 'kept in a head', bake => 0) }), 'done',
        'the pictures are taken out of it again, by clicks alone');
    is(told(Picture::Lock->info("$dir/n.plock")), 'holds file inside 0 passphrase 0 pictures 3/13/- 2/13/- 4/13/-', 'and it no longer has them, nor a passphrase that was not named again');
    is(length slurp("$dir/n.plock"), length $outside, 'it is as long as it was to begin with');
    is(opens("$dir/n.plock", pictures => \@files), 'done', 'and the pictures brought to it open it, with the clicks it always took');
    Picture::Lock->unlock(from => "$dir/n.plock", to => "$dir/back.txt", pictures => \@files);
    ok(slurp("$dir/back.txt") eq slurp("$dir/notes.txt"), 'after all of which it unlocks to the file that was locked');

    # New clicks for the pictures a file has inside it.
    Picture::Lock->rekey(file => "$dir/n.plock", pictures => \@files, bake => 1);
    my @now = map { { image_bytes => $_ } } Picture::Lock->pictures("$dir/n.plock");
    $now[0]{clicks} = [ [ 10, 10 ], [ 900, 500 ], [ 1800, 1000 ], [ 30, 700 ] ];
    $now[1]{clicks} = [ [ 400, 300 ], [ 20, 20 ] ];
    $now[2]{clicks} = [ [ 800, 450 ], [ 100, 800 ] ];
    is(ended(sub { Picture::Lock->rekey(file => "$dir/n.plock", clicks => \@run, new_pictures => \@now, bake => 1) }), 'done',
        'new clicks for the pictures a file has are given with the pictures, which anyone may have of it');
    is(opens("$dir/n.plock", clicks => [ map { @{ $_->{clicks} } } @now ]), 'done', 'and then open it');
    is(opens("$dir/n.plock", clicks => \@run), 'not the number of clicks this takes', 'where the old do not');

    # The name the file kept is the file's, through every one of those.
    is(Picture::Lock->info("$dir/n.plock")->{named}, 1, 'a file that kept its name still says so after every rekey');
    mkdir "$dir/away" or die "cannot make $dir/away: $!";
    rename "$dir/n.plock", "$dir/away/n.plock" or die "cannot move the locked file: $!";
    is(Picture::Lock->unlock(from => "$dir/away/n.plock", clicks => [ map { @{ $_->{clicks} } } @now ])->{to}, "$dir/away/notes.txt", 'and is unlocked under the name it was locked with');
    ok(slurp("$dir/away/notes.txt") eq slurp("$dir/notes.txt"), 'as the file that was locked');

    put("$dir/bare.txt", 'kept with no name');
    Picture::Lock->lock(file => "$dir/bare.txt", to => "$dir/bare.plock", name => '', pictures => \@files);
    is(ended(sub { Picture::Lock->rekey(file => "$dir/bare.plock", pictures => \@files, bake => 1) }), 'done', 'a file that was locked with no name is rekeyed');
    is(Picture::Lock->info("$dir/bare.plock")->{named}, 0, 'and has none after it');
}

# ---- bytes, and what is not said ------------------------------------------------------ #

{
    my $dir = fresh();
    Picture::Lock->lock(data => 'held as bytes', to => "$dir/b.plock", @one);
    is(ended(sub { Picture::Lock->rekey(file => "$dir/b.plock", @one, new_clicks => $others) }), 'done', 'bytes locked with one picture are given new clicks as a directory is');
    is(names($dir), 'b.plock', 'by a new file that took the name of the old, and left nothing');
    ok(Picture::Lock->unlock(from => "$dir/b.plock", image_bytes => $harbour, clicks => $others) eq 'held as bytes', 'the picture that was not named again is the one it had');
    is(ended(sub { Picture::Lock->rekey(file => "$dir/b.plock", image_bytes => $harbour, clicks => $others, new_image_bytes => $port) }), 'done', 'a new picture takes the clicks that were not named again');
    ok(Picture::Lock->unlock(from => "$dir/b.plock", image_bytes => $port, clicks => $others) eq 'held as bytes', 'and opens it with them');
    is(ended(sub { Picture::Lock->rekey(file => "$dir/b.plock", image_bytes => $port, clicks => $others, radius => 40, memory => 16384) }), 'done', 'with nothing new named it is the same picture and clicks, at another radius and cost');
    is(join(' ', @{ Picture::Lock->info("$dir/b.plock") }{qw(radius memory)}), '40 16384', 'which the file then says');

    my $before = slurp("$dir/b.plock");
    my @open   = (image_bytes => $port, clicks => $others);
    my @wrong  = (
        [ 'the wrong clicks',                 sub { Picture::Lock->rekey(file => "$dir/b.plock", image_bytes => $port, clicks => $five, new_clicks => $five) }, qr/\Acannot unlock\z/ ],
        [ 'a list of new pictures and a new image', sub { Picture::Lock->rekey(file => "$dir/b.plock", @open, new_pictures => \@set, new_image_bytes => $map) },
            qr/\Arekey takes a list of new pictures, or one new image and its clicks, and not both/ ],
        [ 'a list of new pictures and a radius', sub { Picture::Lock->rekey(file => "$dir/b.plock", @open, new_pictures => \@set, radius => 13) },
            qr/\Arekey takes a list of new pictures, or one new image and its clicks, and not both/ ],
        [ 'new clicks alone for a list',      sub { Picture::Lock->rekey(file => "$dir/b.plock", pictures => \@set, new_clicks => $five) },
            qr/\Arekey: new clicks for the pictures of a list, or for a file's own, are given in new_pictures/ ],
        [ 'a new image for a list, and no new clicks', sub { Picture::Lock->rekey(file => "$dir/b.plock", pictures => \@set, new_image_bytes => $map) },
            qr/\Arekey needs new_clicks with a new image/ ],
        [ 'a radius for a list that is kept', sub { Picture::Lock->rekey(file => "$dir/b.plock", pictures => \@set, radius => 13) },
            qr/\Arekey: a radius for each picture of a list is given in new_pictures/ ],
        [ 'a picture to go inside given as its hash', sub { Picture::Lock->rekey(file => "$dir/b.plock", image_hash => Picture::Lock::_image_hash($port), width => 1920, height => 1080, clicks => $others, bake => 1) },
            qr/\Arekey: a picture that goes inside comes as image or image_bytes/ ],
        [ 'seven clicks to go inside with no passphrase', sub { Picture::Lock->rekey(file => "$dir/b.plock", @open, bake => 1) },
            qr/\Awith its pictures inside and no passphrase a file takes at least 8 clicks\z/ ],
        [ 'a list for a file of one picture', sub { Picture::Lock->rekey(file => "$dir/b.plock", pictures => \@set, new_pictures => \@set) }, qr/\A\Q$PICTURES\E\z/ ],
        [ 'clicks alone for a file with its pictures outside', sub { Picture::Lock->rekey(file => "$dir/b.plock", clicks => $others, new_passphrase => 'p') }, qr/\A\Q$PICTURES\E\z/ ],
        [ 'three clicks in all for a new list', sub { Picture::Lock->rekey(file => "$dir/b.plock", @open,
            new_pictures => [ { image_bytes => $harbour, clicks => [ [ 1, 1 ], [ 500, 500 ] ] }, { image_bytes => $cat, clicks => [ [ 1, 1 ] ] } ]) },
            qr/\Arekey: a list of pictures takes at least 4 clicks in all, and each picture 1 to 16\z/ ],
        [ 'a file that is not there',         sub { Picture::Lock->rekey(file => "$dir/none", pictures => \@set, new_pictures => \@set) }, qr/\Acannot read none: \Q$NOT_THERE\E\z/ ],
        [ 'what is not a locked file',        sub { put("$dir/plain", 'x' x 500); Picture::Lock->rekey(file => "$dir/plain", pictures => \@set, new_pictures => \@set) }, qr/\Anot made by Picture::Lock\z/ ],
    );
    for my $case (@wrong) {
        my ($what, $code, $message) = @$case;
        my $said = ended($code);
        like($said, $message, "refused: $what");
    }
    ok(slurp("$dir/b.plock") eq $before, 'and the file is as it was after every one');
    is(names($dir), 'b.plock plain', 'with nothing left beside it');
}

# ---- every step, failing, and the process ended at every step ------------------------- #

{
    my $dir = fresh();
    put("$dir/notes.txt", noise(150_000));
    Picture::Lock->lock(file => "$dir/notes.txt", to => "$dir/n.plock", pictures => \@set);
    my @old = (pictures => \@set);
    my @new = (image_bytes => $port, clicks => $others, width => 1920, height => 1080);
    my @to  = (new_image_bytes => $port, new_clicks => $others);
    my $which = sub {
        my $old = opens("$dir/n.plock", @old) eq 'done';
        my $now = opens("$dir/n.plock", @new) eq 'done';
        return $old && !$now ? 'old' : $now && !$old ? 'new' : 'NEITHER OR BOTH';
    };

    put("$dir/copy", slurp("$dir/n.plock"));
    Picture::Lock::_container_hook(how => 'count');
    Picture::Lock->rekey(file => "$dir/copy", @old, @to);
    my @steps = Picture::Lock::_container_steps();
    is(join(' ', $steps[0], $steps[1], @steps[ -3 .. -1 ]), 'make write sync check publish',
        'a rekey by a new file makes it, writes it, flushes it, reads it back and gives it the name: ' . @steps . ' steps here');
    unlink "$dir/copy";

    my (@said, @left, @opened);
    for my $at (1 .. @steps) {
        Picture::Lock::_container_hook(at => $at, how => 'fail');
        my $said = ended(sub { Picture::Lock->rekey(file => "$dir/n.plock", @old, @to) });
        Picture::Lock::_container_steps();
        push @said, "$at $steps[$at - 1]: $said" unless $said =~ /\Acannot (?:write n\.plock\.partial|make n\.plock): No space left on device\z/;
        push @left, "$at $steps[$at - 1]: " . names($dir) unless names($dir) eq 'n.plock notes.txt';
        push @opened, "$at $steps[$at - 1]: " . $which->() unless $which->() eq 'old';
    }
    is_deeply(\@said, [], 'a rekey whose every step fails in turn says which file could not be written, and why');
    is_deeply(\@left, [], 'leaves no partial file, at any step');
    is_deeply(\@opened, [], 'and the old set still opens the file after every one');

    my (@wrong, %seen, $killed);
    for my $at (1 .. 40) {
        my $how = ended_at($at, sub { Picture::Lock->rekey(file => "$dir/n.plock", @old, @to) });
        if ($how eq 'finished') {
            # With no step left to end it at, the rekey was made: it is made back.
            Picture::Lock->rekey(file => "$dir/n.plock", @new, new_pictures => \@set);
            last;
        }
        $killed++;
        my $left  = names($dir);
        my $state = $which->();
        $seen{"$left / $state"}++;
        push @wrong, "$at: $how, left '$left', and it opens with: $state"
            unless $how eq 'killed' && $state ne 'NEITHER OR BOTH' && $left =~ /\An\.plock(?: n\.plock\.partial)? notes\.txt\z/;
        if (-e "$dir/n.plock.partial") {
            my $next = ended(sub { Picture::Lock->rekey(file => "$dir/n.plock", ($state eq 'old' ? (@old, @to) : (@new, new_pictures => \@set))) });
            push @wrong, "$at: with a partial file there the next run said '$next'" unless $next =~ /\An\.plock$PARTIAL/;
            push @wrong, "$at: and the file then opened with: " . $which->() unless $which->() eq $state;
            unlink "$dir/n.plock.partial";
        }
        # Back to the old set for the next round, where this one got as far as the new.
        Picture::Lock->rekey(file => "$dir/n.plock", @new, new_pictures => \@set) if $state eq 'new';
    }
    cmp_ok($killed // 0, '>=', 6, 'a rekey was ended by the system at each of its ' . ($killed // 0) . ' steps');
    is_deeply(\@wrong, [], 'the name is the old file or the new one after every one of them, with at most a partial file beside it, which the next run names and stops at')
        or diag(join "\n", map { "$seen{$_} x $_" } sort keys %seen);
    ok($seen{'n.plock n.plock.partial notes.txt / old'}, 'the old file with a partial one beside it was seen') or diag(join ', ', sort keys %seen);
    is($which->(), 'old', 'at the end of all that the file opens as it did at the start');
    Picture::Lock->unlock(from => "$dir/n.plock", to => "$dir/back", @old);
    ok(slurp("$dir/back") eq slurp("$dir/notes.txt"), 'and unlocks to what was locked');

    # A file with a damaged chunk is not given a new front.
    {
        my $hurt = slurp("$dir/n.plock");
        substr($hurt, -1000, 1) ^= "\1";
        put("$dir/hurt", $hurt);
        like(ended(sub { Picture::Lock->rekey(file => "$dir/hurt", @old, @to) }), qr/\Awhat was written did not read back as what was sealed \(damaged data\)\z/,
            'a rekey reads the new file whole before it takes the name, and is not made where a chunk does not open');
        ok(slurp("$dir/hurt") eq $hurt && !-e "$dir/hurt.partial", 'the file is not touched, and nothing is left beside it');
        unlink "$dir/hurt";
    }
}

# ---- a rekey where the file stands that did not finish --------------------------------- #

{
    my $dir = fresh();
    mkdir "$dir/tree" or die "cannot make $dir/tree: $!";
    put("$dir/tree/a", 'held');
    Picture::Lock->lock(directory => "$dir/tree", to => "$dir/t.plock", @one);
    is(ended_at(3, sub { Picture::Lock->rekey(file => "$dir/t.plock", @one, new_clicks => $others) }), 'killed', 'a rekey where the file stands is ended as it writes the new header');
    ok(-e "$dir/t.plock.header-backup", 'which leaves the old header beside the file');
    is(ended(sub { Picture::Lock->rekey(file => "$dir/t.plock", @one, new_pictures => \@set) }), 'a rekey that did not finish was undone, and this one was not made',
        'a rekey to a list then undoes what was begun, as one where the file stands would, and is not made');
    ok(!-e "$dir/t.plock.header-backup" && !-e "$dir/t.plock.partial", 'nothing is left beside the file');
    is(opens("$dir/t.plock", @one), 'done', 'which opens as it did');
    is(ended(sub { Picture::Lock->rekey(file => "$dir/t.plock", @one, new_pictures => \@set) }), 'done', 'and the next rekey is made');
    is(opens("$dir/t.plock", pictures => \@set), 'done', 'to the list');
}

done_testing;
