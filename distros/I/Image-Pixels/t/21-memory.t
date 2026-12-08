#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use File::Temp ();
use Image::Pixels qw(decode decode_file);

# Every picture of t/data/pictures is read with memory that runs out: at the
# first thing the decoder asks for, then at the second, and so on until it
# has all that it asks for and the picture is read. Each time before that,
# the answer is that there was no memory, and nothing is left held. Then the
# same for a file, which asks for room to be read into as well.

eval { alarm 600 };

my $dir = 't/data/pictures';

sub slurp {
    my ($path) = @_;
    open my $in, '<:raw', $path or die "cannot read $path: $!";
    local $/;
    my $bytes = <$in>;
    close $in;
    return $bytes // '';
}

my $too_many = qr/\Amore pixels than were allowed, or no memory for them at /;

# A picture as one string, whatever is in it: a hash by its names in their
# order, a list by its things in theirs, and bytes as they are spelt in hex.
sub flat {
    my ($thing) = @_;
    return 'undef' unless defined $thing;
    return '[' . join(',', map { flat($_) } @$thing) . ']' if ref $thing eq 'ARRAY';
    return '{' . join(',', map { "$_=" . flat($thing->{$_}) } sort keys %$thing) . '}' if ref $thing eq 'HASH';
    return unpack 'H*', $thing;
}

# What a call gives as one string: the picture, undef, or the words it
# croaked with.
sub said {
    my ($code, @given) = @_;
    my $got;
    return $@ unless eval { $got = $code->(@given); 1 };
    return flat($got);
}

my @pictures;
open my $list, '<', "$dir/manifest.txt" or die "cannot read $dir/manifest.txt: $!";
while (my $line = <$list>) {
    next if $line =~ /^#/;
    my ($name, $kind, $verdict) = split ' ', $line;
    push @pictures, { name => $name, kind => $kind, verdict => $verdict, bytes => slurp("$dir/$name") };
}
close $list;

# A reading with room for none, for one, for two and so on, up to all that it
# asks for. An allocator that has failed once fails from then on, as one with
# no memory left does.
my $tried = 0;
sub starved {
    my ($what, $calls, $whole, $code, @given) = @_;
    my (@wrong, @held);
    for my $room (0 .. $calls - 1) {
        Image::Pixels::_allocator_hook($room);
        my $got  = said($code, @given);
        my $left = Image::Pixels::_allocator_live();
        Image::Pixels::_allocator_restore();
        $tried++;
        push @wrong, "after $room: " . substr($got, 0, 80) unless $got =~ $too_many;
        push @held, "after $room: $left" if $left != 0;
    }
    is_deeply(\@wrong, [], "$what: with memory for fewer than $calls askings the answer is that there was none")
        or return;
    is_deeply(\@held, [], 'and each time nothing is left held');

    Image::Pixels::_allocator_hook($calls);
    my $again = said($code, @given);
    Image::Pixels::_allocator_restore();
    is($again, $whole, "with memory for all $calls it is read as it is with no limit");
    return;
}

my %asked;
for my $picture (@pictures) {
    my ($name, $bytes) = @$picture{qw(name bytes)};

    # The allocator a test puts in hands out memory full of a pattern, where
    # the system's own is mostly noughts. A decoder that read what it had
    # not written would give other pixels through the one than the other.
    my $plain = said(\&decode, $bytes);
    Image::Pixels::_allocator_hook(-1);
    my $whole = said(\&decode, $bytes);
    my ($calls, $live) = (Image::Pixels::_allocator_calls(), Image::Pixels::_allocator_live());
    Image::Pixels::_allocator_restore();
    is($whole, $plain, "$name is read the same from memory that came full of a pattern as from the system's");
    is($live, 0, "$name: all that was asked for is given back, in $calls askings");
    $asked{ $picture->{kind} } += $calls;

    starved($name, $calls, $whole, \&decode, $bytes);
}

cmp_ok($tried, '>', 500, "memory ran out $tried times in all");
cmp_ok($asked{$_} // 0, '>', 0, "a $_ asks for memory: $asked{$_} times over all of them") for qw(bmp gif jpeg png webp);

# ---- a file ------------------------------------------------------------------ #

# A file is read into room that is asked for a piece at a time, and that
# grows by being asked for again, larger. One picture of each kind, and then
# a file too long for the first piece and for the second: a JPEG with five
# comments of the longest there can be put in before its picture, which
# changes no pixel of it. The comments are things the file says, and are
# read with the picture, so they are room that is asked for as well.
{
    my $scratch = File::Temp::tempdir(CLEANUP => 1);
    my %first;
    for my $picture (grep { $_->{verdict} eq 'drawn' } @pictures) {
        $first{ $picture->{kind} } //= $picture;
    }
    my ($plain) = grep { $_->{name} eq 'jpeg-plain.jpg' } @pictures;
    my $long = substr($plain->{bytes}, 0, 2) . ("\xFF\xFE" . pack('n', 65535) . ('c' x 65533)) x 5 . substr($plain->{bytes}, 2);
    open my $out, '>:raw', "$scratch/long.jpg" or die "cannot write $scratch/long.jpg: $!";
    print {$out} $long;
    close $out or die "cannot write $scratch/long.jpg: $!";
    cmp_ok(-s "$scratch/long.jpg", '>', 5 * 65535, 'a JPEG of more than 300 KiB is written');

    my $before = $tried;
    for my $case ((map { [ $first{$_}{name}, "$dir/$first{$_}{name}", $first{$_}{bytes} ] } sort keys %first),
                  [ 'the long JPEG', "$scratch/long.jpg", $long ]) {
        my ($name, $path, $bytes) = @$case;
        my $from_bytes = said(\&decode, $bytes);
        Image::Pixels::_allocator_hook(-1);
        my $whole = said(\&decode_file, $path);
        my ($calls, $live) = (Image::Pixels::_allocator_calls(), Image::Pixels::_allocator_live());
        Image::Pixels::_allocator_restore();
        is($whole, $from_bytes, "$name read from its file is the picture read from its bytes");
        is($live, 0, "and all that was asked for is given back, in $calls askings");

        Image::Pixels::_allocator_hook(-1);
        said(\&decode, $bytes);
        my $without = Image::Pixels::_allocator_calls();
        Image::Pixels::_allocator_restore();
        cmp_ok($calls, '>', $without, "which is more than the $without its bytes alone ask for: the file needs room too");

        starved("$name, from its file", $calls, $whole, \&decode_file, $path);
    }
    cmp_ok($tried - $before, '>=', 12, 'memory ran out ' . ($tried - $before) . ' times more while files were read');
}

is(Image::Pixels::_allocator_live(), 0, 'and afterwards no allocator is left in the place of the system\'s');

done_testing;
