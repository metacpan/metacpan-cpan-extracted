use 5.010;
use strict;
use warnings;

# Every sample of every track of an MP4, found a second time, in Perl, by
# the tables of its index: how long each is, how many a chunk holds, and
# where each chunk begins.

package SamplesReference;

# Eight bytes at a place, as a whole number. A perl whose whole numbers
# are four bytes has no template for it, and there a number is exact up
# to 2**53.
my $eight = eval { my $packed = pack 'Q>', 1; 1 };
sub u64 {
    my ($bytes, $at) = @_;
    my $part = substr $bytes, $at, 8;
    return undef unless defined $part && length $part == 8;
    return unpack 'Q>', $part if $eight;
    my ($high, $low) = unpack 'N N', $part;
    return $high * 2**32 + $low;
}

sub boxes {
    my ($bytes) = @_;
    my (@found, $at);
    $at = 0;
    while ($at + 8 <= length $bytes) {
        my ($length, $name) = unpack 'N a4', substr $bytes, $at, 8;
        my $head = 8;
        if ($length == 1) {
            $length = u64($bytes, $at + 8);
            $head = 16;
        } elsif ($length == 0) {
            $length = length($bytes) - $at;
        }
        last if $length < $head || $at + $length > length $bytes;
        push @found, [ $name, substr($bytes, $at + $head, $length - $head) ];
        $at += $length;
    }
    return @found;
}

sub inside { my ($bytes, @path) = @_; for my $name (@path) { my ($box) = grep { $_->[0] eq $name } boxes($bytes); return undef unless $box; $bytes = $box->[1] } return $bytes }

# For each track of a file, in order: the places of its chunks and its
# samples, each as its bytes.
sub tracks {
    my ($path) = @_;
    open my $in, '<:raw', $path or die "cannot read $path: $!";
    my $bytes = do { local $/; <$in> };
    close $in;
    my $moov = inside($bytes, 'moov');
    my @tracks;
    for my $trak (grep { $_->[0] eq 'trak' } boxes($moov)) {
        my $stbl = inside($trak->[1], qw(mdia minf stbl));
        my $stsz = inside($stbl, 'stsz');
        my ($one, $count) = unpack 'N N', substr $stsz, 4, 8;
        my @sizes = $one ? (($one) x $count) : unpack 'N*', substr $stsz, 12;
        my @runs = unpack 'N*', substr inside($stbl, 'stsc'), 8;
        my $stco = inside($stbl, 'stco');
        my @places = defined $stco ? unpack('N*', substr $stco, 8) : do { my $co64 = inside($stbl, 'co64') // ''; map { u64($co64, 8 * $_) } 1 .. int(length($co64) / 8) - 1 };
        my (@samples, $sample);
        $sample = 0;
        for my $chunk (0 .. $#places) {
            my $held = 0;
            for (my $r = 0; $r < @runs; $r += 3) {
                $held = $runs[ $r + 1 ] if $runs[$r] <= $chunk + 1;
            }
            my $at = $places[$chunk];
            for (1 .. $held) {
                last if $sample >= @sizes;
                push @samples, substr $bytes, $at, $sizes[$sample];
                $at += $sizes[ $sample++ ];
            }
        }
        push @tracks, { places => \@places, samples => \@samples };
    }
    return \@tracks;
}

1;
