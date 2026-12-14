use 5.010;
use strict;
use warnings;

# MP4s made by hand, a box at a time, for the readers to be held to files
# this dist did not write and to files that lie.

package Mp4Build;

# A whole number as eight bytes, and eight bytes as a whole number. A perl
# whose whole numbers are four bytes has no template for either, and
# there a number is exact up to 2**53.
my $eight = eval { my $packed = pack 'Q>', 1; 1 };
sub q64 { my ($v) = @_; return pack 'Q>', $v if $eight; my $high = int($v / 2**32); return pack 'N N', $high, $v - $high * 2**32 }
sub u64 { my ($bytes) = @_; return unpack 'Q>', $bytes if $eight; my ($high, $low) = unpack 'N N', $bytes; return defined $low ? $high * 2**32 + $low : undef }

sub box  { my ($name, @body) = @_; my $body = join '', @body; return pack('N a4', 8 + length $body, $name) . $body }
sub wide { my ($name, @body) = @_; my $body = join '', @body; return pack('N a4 N N', 1, $name, 0, 16 + length $body) . $body }
sub written { my ($path, $bytes) = @_; open my $out, '>:raw', $path or die "cannot write $path: $!"; print {$out} $bytes; close $out; return $path }

# A value of a list: its kind, four bytes of nought and its bytes.
sub data { my ($type, $bytes) = @_; return box('data', pack('N N', $type, 0), $bytes) }
sub text { my ($code, $text) = @_; return box($code, data(1, $text)) }
sub own  { my ($space, $name, $text, $type) = @_; return box('----', box('mean', pack('N', 0), $space), box('name', pack('N', 0), $name), data($type // 1, $text)) }

sub hdlr { my ($kind) = @_; return box('hdlr', pack('N N a4 a4 N N C', 0, 0, $kind, $kind eq 'mdir' ? 'appl' : "\0\0\0\0", 0, 0, 0)) }

# A meta that holds a list of tags, begun with four bytes of nought or,
# as a .mov has it, with none.
sub meta { my (%m) = @_; return box('meta', ($m{bare} ? '' : pack('N', 0)), ($m{no_hdlr} ? '' : hdlr($m{kind} // 'mdir')), ($m{more} // ''), box('ilst', @{ $m{items} // [] })) }

# Text in udta itself, and a 3GPP box.
sub classic { my ($code, $text, $language) = @_; return box($code, pack('n n', length $text, $language // 0x55C4), $text) }
sub third   { my ($name, $text, $language) = @_; return box($name, pack('N n', 0, $language // 0x55C4), $text) }

sub ftyp { return box('ftyp', 'isom', pack('N', 512), 'isomiso2mp41') }
sub mvhd { return box('mvhd', pack('x12 N N N n x10 N9 x24 N', 600, 0, 0x10000, 0x100, 0x10000, 0, 0, 0, 0x10000, 0, 0, 0, 0x40000000, 1)) }

# A track as far as its head goes: tkhd, and an mdia of mdhd and hdlr.
# Each of the two boxes of times is version 0, or version 1 where wide is
# said. A matrix is nine numbers.
sub trak {
    my (%t) = @_;
    my @matrix = @{ $t{matrix} // [ 0x10000, 0, 0, 0, 0x10000, 0, 0, 0, 0x40000000 ] };
    my $times = sub { my ($flags) = @_; $t{wide} ? pack('N', 0x01000000 | $flags) . q64($t{made} // 0) . q64($t{changed} // 0) : pack('N N N', $flags, $t{made} // 0, $t{changed} // 0) };
    my $long = sub { $t{wide} ? q64($_[0]) : pack('N', $_[0]) };
    my $tkhd = box('tkhd', $times->(3), pack('N x4', $t{id} // 1), $long->(600), pack('x16 N9 N N', @matrix, 64 << 16, 48 << 16));
    my $mdhd = box('mdhd', $times->(0), pack('N', $t{timescale} // 600), $long->(600), pack('n n', $t{language} // 0x55C4, 0));
    my $hdlr = box('hdlr', pack('N N a4 x12', 0, 0, $t{kind} // 'vide'), $t{name} // "\0");
    return box('trak', ($t{tkhd} // $tkhd), ($t{after_tkhd} // ''), box('mdia', ($t{mdhd} // $mdhd), ($t{hdlr} // $hdlr), ($t{minf} ? box('minf', @{ $t{minf} }) : '')), @{ $t{more} // [] });
}

# An mvhd with times, at either version.
sub mvhd_with {
    my (%t) = @_;
    return box('mvhd', ($t{wide} ? pack('N', 0x01000000) . q64($t{made} // 0) . q64($t{changed} // 0) . pack('N', 600) . q64(0) : pack('N N N N N', 0, $t{made} // 0, $t{changed} // 0, 600, 0)),
               pack('N n x10 N9 x24 N', 0x10000, 0x100, 0x10000, 0, 0, 0, 0x10000, 0, 0, 0, 0x40000000, 2));
}

# A file with no track at all: ftyp, a moov of mvhd and what is given, and
# an mdat of a few bytes, before moov or after it.
sub file {
    my (%f) = @_;
    my $moov = ($f{wide} ? \&wide : \&box)->('moov', ($f{mvhd} // mvhd()), @{ $f{moov} // [] });
    my $mdat = box('mdat', 'frames would be here');
    return ftyp() . ($f{moov_last} ? $mdat . $moov : $moov . $mdat) . ($f{after} // '');
}

# A file with tracks whose samples are any bytes: each track is its kind,
# its samples and how many of them each of its chunks holds. The chunks of
# the tracks are laid in turn in one mdat. moov lies before the frames, or
# after them where moov_last is said. A track that says wide keeps its
# places in 64 bits.
sub tracked {
    my (%f) = @_;
    my @tracks = @{ $f{tracks} };
    my $moov = sub {
        my (@places) = @_;
        my $id = 0;
        my @traks;
        for my $t (@tracks) {
            my @mine = @{ shift @places };
            my @samples = @{ $t->{samples} };
            my @each = @{ $t->{chunks} };
            my $stbl = box('stbl', box('stsd', pack('N N', 0, 1), box($t->{entry} // 'mp4v', "\0" x 8)),
                           box('stts', $t->{stts} // pack('N N N N', 0, 1, scalar @samples, 10)),
                           box('stsc', pack('N N', 0, scalar @each), map { pack 'N N N', $_ + 1, $each[$_], 1 } 0 .. $#each),
                           box('stsz', pack('N N N', 0, 0, scalar @samples), map { pack 'N', length } @samples),
                           ($t->{wide} ? box('co64', pack('N N', 0, scalar @mine), map { q64($_) } @mine) : box('stco', pack('N N', 0, scalar @mine), map { pack 'N', $_ } @mine)),
                           @{ $t->{stbl} // [] });
            push @traks, trak(id => $t->{id} // ++$id, kind => $t->{kind} // 'vide', name => $t->{name}, language => $t->{language}, timescale => $t->{timescale},
                              after_tkhd => $t->{after_tkhd}, tkhd => $t->{tkhd}, mdhd => $t->{mdhd},
                              minf => [ ($t->{dinf} // box('dinf', box('dref', pack('N N', 0, 1), box('url ', pack 'N', 1)))), $stbl ]);
        }
        return ($f{wide_moov} ? \&wide : \&box)->('moov', ($f{mvhd} // mvhd()), @traks, @{ $f{moov} // [] });
    };
    # The chunks, track by track in turn, and where each begins in mdat.
    my (@chunks, @at, $mdat);
    $mdat = '';
    my @next = map { 0 } @tracks;
    my @chunk = map { 0 } @tracks;
    my $more = 1;
    while ($more) {
        $more = 0;
        for my $n (0 .. $#tracks) {
            next if defined $tracks[$n]{shares};
            my $held = $tracks[$n]{chunks}[ $chunk[$n] ] // next;
            $more = 1;
            push @{ $at[$n] }, length $mdat;
            $mdat .= join '', @{ $tracks[$n]{samples} }[ $next[$n] .. $next[$n] + $held - 1 ];
            $next[$n] += $held;
            $chunk[$n]++;
        }
    }
    # A track that shares has its chunks where another's are: its samples
    # lie on the other's bytes.
    for my $n (0 .. $#tracks) {
        $at[$n] = [ @{ $at[ $tracks[$n]{shares} ] } ] if defined $tracks[$n]{shares};
    }
    my $before = ftyp() . join '', @{ $f{before} // [] };
    my $between = join '', @{ $f{between} // [] };
    my $placed = sub { my ($base) = @_; map { [ map { $_ + $base } @{ $_ // [] } ] } @at[ 0 .. $#tracks ] };
    if ($f{moov_last}) {
        return $before . box('mdat', $mdat) . $between . $moov->($placed->(length($before) + 8)) . ($f{after} // '');
    }
    my $length = length $moov->($placed->(0));
    return $before . $moov->($placed->(length($before) + $length + length($between) + 8)) . $between . box('mdat', $mdat) . ($f{after} // '');
}

# A title as a track of chapters holds it, and the list of chapters of udta.
sub title { my ($text) = @_; return pack('n', length $text) . $text . pack('N a4 N', 12, 'encd', 0x100) }
sub chapter_list { my (@list) = @_; return box('chpl', pack('N N C', 0x01000000, 0, scalar @list), map { q64($_->[0]) . pack('C', length $_->[1]) . $_->[1] } @list) }
sub names_chapters { my ($id) = @_; return box('tref', box('chap', pack 'N', $id)) }

# A file a little over 4 GiB long that takes next to no room: a moov whose
# one frame is placed 6 bytes short of 4 GiB, and an mdat of nothing. What
# comes back is empty where the file is made, and otherwise why it was not,
# with nothing left at the path. Where a file is not made longer by saying
# so, where 4 GiB of nothing takes 4 GiB, and where the system does not say
# what room a file takes, it is not made.
sub past_4gib {
    my ($path) = @_;
    return 'what room a file takes is not said here' if $^O eq 'MSWin32';
    my $head = ftyp() . box('moov', mvhd(), trak(minf => [ box('stbl', box('stsz', pack 'N N N N', 0, 0, 1, 4), box('stsc', pack 'N N N N N', 0, 1, 1, 1, 1), box('stco', pack 'N N N', 0, 1, 4_294_967_290)) ]));
    my $length = 4_294_967_296 + 100;
    open my $out, '>:raw', $path or die "cannot write $path: $!";
    print {$out} $head, pack('N a4', 1, 'mdat'), q64($length - length $head);
    my $longer = truncate $out, $length;
    close $out;
    my ($is, $blocks) = (stat $path)[ 7, 12 ];
    my $why = !$longer || !defined $is || $is != $length ? 'a file is not made longer by saying so here'
            : !defined $blocks || $blocks !~ /\A[0-9]+\z/    ? 'what room a file takes is not said here'
            : $blocks * 512 > 16 * 1024 * 1024               ? 'a file of 4 GiB of nothing takes 4 GiB here'
            :                                                  '';
    unlink $path if $why;
    return $why;
}

1;
