#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use Image::Pixels qw(metadata metadata_file);

# Every file of t/data/meta is read with memory that runs out: at the first
# thing the reading asks for, then at the second, and so on until it has all
# that it asks for and what the file says is read. Each time before that,
# the answer is that there was no memory, and nothing is left held. Then
# the same for the file read from its path, which asks for room to be read
# into as well.
#
# What a file says beside its pixels is never worth more than the memory
# there is. But it is not passed over for want of memory either, as it is
# for being unsound: a caller that was told a file said nothing, when what
# it said was not read, would have been told what is not so.

eval { alarm 600 };

my $dir = 't/data/meta';

sub slurp {
    my ($path) = @_;
    open my $in, '<:raw', $path or die "cannot read $path: $!";
    local $/;
    my $bytes = <$in>;
    close $in;
    return $bytes // '';
}

my $no_memory = qr/\Amore pixels than were allowed, or no memory for them at /;

# An answer as one string, whatever is in it: a hash by its names in their
# order, a list by its things in theirs, and bytes as they are spelt in hex.
sub flat {
    my ($thing) = @_;
    return 'undef' unless defined $thing;
    return '[' . join(',', map { flat($_) } @$thing) . ']' if ref $thing eq 'ARRAY';
    return '{' . join(',', map { "$_=" . flat($thing->{$_}) } sort keys %$thing) . '}' if ref $thing eq 'HASH';
    return unpack 'H*', $thing;
}

# What a call gives as one string: what was found, undef, or the words it
# croaked with.
sub said {
    my ($code, @given) = @_;
    my $got;
    return $@ unless eval { $got = $code->(@given); 1 };
    return flat($got);
}

my @names;
{
    open my $list, '<', "$dir/manifest.txt" or die "cannot read $dir/manifest.txt: $!";
    while (my $line = <$list>) {
        next if $line =~ /^[#=~]/ || $line !~ /\S/;
        push @names, (split ' ', $line)[0];
    }
    close $list;
}
is(scalar @names, 41, 'forty-one files');

# A reading with room for none, for one, for two and so on, up to all that
# it asks for. An allocator that has failed once fails from then on, as one
# with no memory left does.
my ($tried, %asked, @differ, @kept, @wrong, @held, @again) = (0);
sub starved {
    my ($what, $code, @given) = @_;
    my $plain = said($code, @given);
    # The allocator a test puts in hands out memory full of a pattern,
    # where the system's own is mostly noughts. A reader that read what it
    # had not written would find other things through the one than the
    # other.
    Image::Pixels::_allocator_hook(-1);
    my $whole = said($code, @given);
    my ($calls, $live) = (Image::Pixels::_allocator_calls(), Image::Pixels::_allocator_live());
    Image::Pixels::_allocator_restore();
    push @differ, $what if $whole ne $plain;
    push @kept, "$what: $live" if $live != 0;

    for my $room (0 .. $calls - 1) {
        Image::Pixels::_allocator_hook($room);
        my $got  = said($code, @given);
        my $left = Image::Pixels::_allocator_live();
        Image::Pixels::_allocator_restore();
        $tried++;
        push @wrong, "$what after $room: " . substr($got, 0, 80) unless $got =~ $no_memory;
        push @held, "$what after $room: $left" if $left != 0;
    }

    Image::Pixels::_allocator_hook($calls);
    my $enough = said($code, @given);
    Image::Pixels::_allocator_restore();
    push @again, "$what with memory for all $calls" if $enough ne $whole;
    return $calls;
}

my (%from_bytes, @fewer);
for my $name (@names) {
    my ($kind) = $name =~ /\A([a-z]+)-/;
    my $calls  = starved($name, \&metadata, slurp("$dir/$name"));
    $asked{$kind} += $calls;
    $from_bytes{$name} = $calls;
}
my $of_bytes = $tried;
for my $name (@names) {
    my $calls = starved("$name, from its file", \&metadata_file, "$dir/$name");
    push @fewer, "$name: $calls for its file and $from_bytes{$name} for its bytes" unless $calls > $from_bytes{$name};
}

is_deeply(\@differ, [], 'each file says the same through memory that came full of a pattern as through the system\'s');
is_deeply(\@kept, [], 'and all that was asked for to read it is given back');
is_deeply(\@wrong, [], "memory ran out $tried times in all, at each asking of each reading in turn, and each time the answer was that there was none");
is_deeply(\@held, [], 'and each time nothing is left held');
is_deeply(\@again, [], 'with memory for all that it asks for, each is read as it is with no limit');
cmp_ok($of_bytes, '>', 60, "$of_bytes of those times were while bytes were read");
cmp_ok($tried - $of_bytes, '>', $of_bytes + 40, 'and more than that while files were, since a file needs room to be read into');
is_deeply(\@fewer, [], 'the file of each asks for more than its bytes alone');
cmp_ok($asked{$_} // 0, '>', 0, "a $_ that says something asks for memory: $asked{$_} times over all of them") for qw(gif jpeg png webp);

{
    # What says nothing asks for nothing, and so cannot be starved.
    Image::Pixels::_allocator_hook(0);
    my @said  = map { said(\&metadata, slurp("t/data/smoke/$_")) } qw(smoke.png smoke.jpg smoke.gif smoke.bmp smoke-lossy.webp);
    my $asked = Image::Pixels::_allocator_calls();
    Image::Pixels::_allocator_restore();
    is_deeply(\@said, [ ('{}') x 5 ], 'with no memory to be had at all, a file of each kind that says nothing is read as saying nothing');
    is($asked, 0, 'since none was asked for');

    Image::Pixels::_allocator_hook(0);
    my $none = said(\&metadata, 'not a picture');
    Image::Pixels::_allocator_restore();
    is($none, 'undef', 'and what is no picture is none, as it is with memory');
}

is(Image::Pixels::_allocator_live(), 0, 'and afterwards no allocator is left in the place of the system\'s');

done_testing;
