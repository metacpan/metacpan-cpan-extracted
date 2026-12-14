#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use File::Basename ();
use File::Copy ();
use File::Spec ();
use File::Temp ();
use Errno ();
use Video::Frames;

my $here = File::Basename::dirname(File::Spec->rel2abs(__FILE__));
require(File::Spec->catfile($here, $_)) for qw(mp4-reference.pl frames.pl meta-reference.pl mp4-build.pl samples-reference.pl);

my $dir = File::Temp::tempdir(CLEANUP => 1);
sub path { File::Spec->catfile($dir, @_) }
sub held { opendir my $d, $dir or die; return [ sort grep { !/^\.\.?$/ } readdir $d ] }
sub made { my ($bytes, $name) = @_; return Mp4Build::written(path($name // 'made.mp4'), $bytes) }
sub slurp { Mp4Reference::slurp(@_) }
my $outside = File::Spec->catfile($here, 'data', 'outside');

my ($CLEAR, $VIDEO) = (1, 3);
my @some = map { TestFrames::frame($_, 32, 16) } qw(discs bars noise-24 blend);
my %size = (width => 32, height => 16);

# The items of a file, each as a short list.
sub short {
    my ($item) = @_;
    my $value = $item->{kind} == 2 ? $item->{bytes} // '' : $item->{type} == 21 ? $item->{number} : $item->{type} == 0x01000000 ? "$item->{number}/$item->{second}" : $item->{bytes} // '';
    return [ $item->{from} // 0, $item->{kind}, join(':', grep { defined } @$item{qw(space name)}), $value ];
}
sub items_of { my ($file) = @_; my ($code, $why, @items) = Video::Frames::_meta_items($file); return [ map { short($_) } @items ] }
sub amend { my ($from, $to, $items, $flags) = @_; return [ Video::Frames::_amend($from, $to, $items, $flags // 0) ] }

Video::Frames::_file(path('plain.mp4'), \@some, %size);
my $plain = slurp(path('plain.mp4'));

# A file written with no metadata and amended with a list is the file
# written with that list.
{
    my $picture = MetaReference::png('picture' x 40);
    my %kinds = (
        'a tag'             => [ MetaReference::text(title => 'Tulip') ],
        'every kind of tag' => [ MetaReference::text(artist => "Caf\xC3\xA9"), MetaReference::number(tempo => 120), MetaReference::pair(track => 3, 12), MetaReference::cover($picture),
                                 MetaReference::cover(MetaReference::jpeg()), MetaReference::code("\xA9xyz", 1, '+51/'), MetaReference::code("\xA9xyz", 1, 'again'), MetaReference::own('com.apple.iTunes', 'SEED', 'tulip') ],
        'keys'              => [ MetaReference::key('org.example.seed', 'tulip'), MetaReference::key('com.apple.quicktime.title', 'Tulip'), MetaReference::key('org.example.ratio', "\x3F\xC0\0\0", 23) ],
        'a time of making'  => [ MetaReference::head(made => 3_880_000_001) ],
        'a time past 32 bits' => [ MetaReference::head(changed => 9_000_000_000) ],
        'a language'        => [ MetaReference::head(language => 'fra') ],
        "a track's name"    => [ MetaReference::head(track_name => 'Tulips') ],
        'a rotation'        => [ MetaReference::head(rotation => 270) ],
        'a packet of XMP'   => [ MetaReference::xmp('<x:xmpmeta/>' . ' ' x 500) ],
    );
    $kinds{'everything together'} = [ map { @{ $kinds{$_} } } sort grep { $_ ne 'a tag' } keys %kinds ];
    for my $what (sort keys %kinds) {
        my @r = Video::Frames::_file_with(path('written.mp4'), \@some, $kinds{$what}, %size);
        my $said = amend(path('plain.mp4'), path('amended.mp4'), $kinds{$what});
        is_deeply($said, [ 0, 0, 0, -s path('written.mp4') ], "$what: the plain file is amended, and is said to be as long as the file written with it");
        ok(slurp(path('amended.mp4')) eq slurp(path('written.mp4')), 'and is that file, byte for byte');
    }
    is(slurp(path('plain.mp4')), $plain, 'the plain file is as it was through all of that');
    unlink path('written.mp4'), path('amended.mp4');
}

# Amended with nothing, a file is the same bytes.
for my $file ([ 'a file of this module\'s', path('plain.mp4') ], map { [ "Apple's $_", File::Spec->catfile($outside, $_) ] } qw(apple-itunes.m4v apple-front.m4v apple-keys.mov apple-udta.mov apple-3gpp.mp4)) {
    my ($what, $from) = @$file;
    is_deeply(amend($from, path('same.mp4'), []), [ 0, 0, 0, -s $from ], "$what is amended with nothing");
    ok(slurp(path('same.mp4')) eq slurp($from), 'and is the same bytes');
}
unlink path('same.mp4');

# Every sample of every track is the same bytes before and after, where
# its index says.
my @samples = map { "sample $_ " x ($_ % 7 + 1) } 1 .. 40;
my @sound = map { "s$_" x 3 } 1 .. 25;
my %layout = (
    'a file of this module\'s, with tags'   => sub { Video::Frames::_file_with(path('in.mp4'), \@some, [ MetaReference::text(comment => 'was here') ], %size); slurp(path('in.mp4')) },
    "Apple's file with moov in front"       => sub { slurp(File::Spec->catfile($outside, 'apple-front.m4v')) },
    "Apple's file with moov behind"         => sub { slurp(File::Spec->catfile($outside, 'apple-itunes.m4v')) },
    "Apple's .mov with a box named wide"    => sub { slurp(File::Spec->catfile($outside, 'apple-keys.mov')) },
    'a file with two tracks'                => sub { Mp4Build::tracked(tracks => [ { samples => \@samples, chunks => [ 7, 7, 7, 7, 7, 5 ] }, { kind => 'soun', samples => \@sound, chunks => [ 5, 5, 5, 5, 5 ] } ]) },
    'a file with places of 64 bits'         => sub { Mp4Build::tracked(tracks => [ { samples => \@samples, chunks => [ 20, 20 ], wide => 1 }, { kind => 'soun', samples => \@sound, chunks => [ 25 ] } ]) },
    'a file with free boxes at the top'     => sub { Mp4Build::tracked(tracks => [ { samples => \@samples, chunks => [ 40 ] } ], before => [ Mp4Build::box('free', 'x' x 9) ],
                                                                       between => [ Mp4Build::box('skip', ''), Mp4Build::box('wide', ''), Mp4Build::box('abcd', 'a box of no known name') ], after => Mp4Build::box('free', 'the end')) },
    'a file with moov behind two tracks'    => sub { Mp4Build::tracked(tracks => [ { samples => \@samples, chunks => [ 10, 30 ] }, { kind => 'soun', samples => \@sound, chunks => [ 25 ] } ], moov_last => 1) },
    'a file whose moov has a length of 64 bits' => sub { Mp4Build::tracked(tracks => [ { samples => \@samples, chunks => [ 40 ] } ], wide_moov => 1) },
);
my @change = (MetaReference::text(title => 'A new title, longer than any that was there ' x 3), MetaReference::text(comment => 'c'), MetaReference::key('org.example.added', 'by the test'),
              MetaReference::head(made => 9_000_000_000), MetaReference::head(track_name => 'A name for the track'), MetaReference::xmp('<x:xmpmeta/>'), MetaReference::cover(MetaReference::png('cover' x 99)));
for my $what (sort keys %layout) {
    my $from = made($layout{$what}->(), 'in.mp4');
    my $before = SamplesReference::tracks($from);
    my $top = [ map { $_->[0] } Mp4Reference::boxes(slurp($from)) ];
    my $said = amend($from, path('out.mp4'), \@change);
    is_deeply([ @$said[ 0 .. 2 ] ], [ 0, 0, 0 ], "$what is amended");
    my $after = SamplesReference::tracks(path('out.mp4'));
    is_deeply([ map { $_->{samples} } @$after ], [ map { $_->{samples} } @$before ], 'and every sample of every track is the bytes it was, where the new index says');
    cmp_ok(scalar(map { @{ $_->{samples} } } @$after), '>=', 4, 'which is ' . scalar(map { @{ $_->{samples} } } @$after) . ' samples in ' . scalar(@$after) . (@$after == 1 ? ' track' : ' tracks'));
    my $moov_last = $top->[-1] eq 'moov' || ($top->[-2] // '') eq 'moov' && $top->[-1] eq 'free';
    is_deeply([ map { $_->{places} } @$after ], [ map { $_->{places} } @$before ], 'with moov behind the frames, no place changes') if $top->[-1] eq 'moov';
    isnt("@{ $after->[0]{places} }", "@{ $before->[0]{places} }", 'with moov in front, the places move') if $top->[-1] ne 'moov';
    my $now = [ map { $_->[0] } Mp4Reference::boxes(slurp(path('out.mp4'))) ];
    my @want = map { $_ eq 'moov' ? ('moov', 'uuid') : $_ } @$top;
    is_deeply($now, \@want, 'the boxes at the top are those there were, with the packet after moov');
    my %read = map { $_->[2] => $_->[3] } @{ items_of(path('out.mp4')) };
    is_deeply([ @read{qw(title comment org.example.added made track_name)} ], [ $change[0]{bytes}, 'c', 'by the test', 9_000_000_000, 'A name for the track' ], 'and what was set is read back');
    is($said->[3], -s path('out.mp4'), 'the new file is as long as it was said to be');
}

# One name in the middle of a list of twelve: set, replaced, removed.
{
    my @names = map { $_->[0] } (MetaReference::tags())[ 0 .. 11 ];
    my @twelve = map { MetaReference::text($_ => "the $_ as it was") } @names;
    Video::Frames::_file_with(path('twelve.mp4'), \@some, \@twelve, %size);
    my @before = @{ Mp4Reference::meta(path('twelve.mp4'))->{items} };
    amend(path('twelve.mp4'), path('out.mp4'), [ MetaReference::text($names[5] => 'replaced, and longer than it was by a good many bytes') ]);
    my @after = @{ Mp4Reference::meta(path('out.mp4'))->{items} };
    is_deeply([ @after[ 0 .. 4, 6 .. 11 ] ], [ @before[ 0 .. 4, 6 .. 11 ] ], 'one tag of twelve replaced: the other eleven are the same bytes in the same order');
    is_deeply($after[5], { code => $before[5]{code}, data => [ [ 1, 0, 'replaced, and longer than it was by a good many bytes' ] ], mean => undef, name => undef }, 'and it is in its place');
    amend(path('twelve.mp4'), path('out.mp4'), [ MetaReference::none(MetaReference::text($names[5] => '')) ]);
    is_deeply(Mp4Reference::meta(path('out.mp4'))->{items}, [ @before[ 0 .. 4, 6 .. 11 ] ], 'the same tag removed: the eleven are left as they were');
    amend(path('out.mp4'), path('back.mp4'), [ MetaReference::text($names[5] => "the $names[5] as it was") ]);
    is_deeply(Mp4Reference::meta(path('back.mp4'))->{items}, [ @before[ 0 .. 4, 6 .. 11, 5 ] ], 'and set again, it follows them');
    amend(path('twelve.mp4'), path('out.mp4'), [ MetaReference::text(lyrics => 'new'), MetaReference::own('a.space', 'NAME', 'new'), MetaReference::code('abcd', 1, 'new'), MetaReference::number(season => 3) ]);
    is_deeply([ map { $_->{code} } @{ Mp4Reference::meta(path('out.mp4'))->{items} } ], [ (map { $_->{code} } @before), "\xA9lyr", 'tvsn', 'abcd', '----' ],
              'what is set and was not there follows what was there, in the order of the contract');
    unlink path($_) for qw(twelve.mp4 out.mp4 back.mp4);
}

# Covers, unknown codes, own names and keys: replaced in the place of the
# first, kept where they are not named.
{
    my @was = (MetaReference::text(title => 't'), MetaReference::cover(MetaReference::png('one')), MetaReference::cover(MetaReference::png('two')), MetaReference::code('abcd', 1, 'first'),
               MetaReference::code('abcd', 1, 'second'), MetaReference::code('wxyz', 0, 'kept'), MetaReference::own('s', 'a', 'kept'), MetaReference::own('s', 'b', 'was'),
               MetaReference::key('k.a', 'kept'), MetaReference::key('k.b', 'was'), MetaReference::key('k.c', 'kept too'));
    Video::Frames::_file_with(path('in.mp4'), \@some, \@was, %size);
    amend(path('in.mp4'), path('out.mp4'), [ MetaReference::cover(MetaReference::jpeg('new')), MetaReference::code('abcd', 21, "\7"), MetaReference::own('s', 'b', 'now'), MetaReference::key('k.b', 'now'), MetaReference::key('k.d', 'added') ]);
    is_deeply(items_of(path('out.mp4')), [ [ 0, 1, 'title', 't' ], [ 0, 1, 'cover', MetaReference::jpeg('new') ], [ 0, 2, 'abcd', "\7" ], [ 0, 2, 'wxyz', 'kept' ], [ 0, 3, 's:a', 'kept' ], [ 0, 3, 's:b', 'now' ],
                                           [ 0, 4, 'k.a', 'kept' ], [ 0, 4, 'k.b', 'now' ], [ 0, 4, 'k.c', 'kept too' ], [ 0, 4, 'k.d', 'added' ] ],
              'two covers become one, two of an unknown code become one, an own name and a key are replaced in their places, and a new key follows');
    amend(path('in.mp4'), path('out.mp4'), [ MetaReference::none(MetaReference::cover('')), MetaReference::none(MetaReference::code('abcd', 0, '')), MetaReference::none(MetaReference::own('s', 'a', '')),
                                             MetaReference::none(MetaReference::key('k.a', '')), MetaReference::none(MetaReference::key('k.c', '')), MetaReference::none(MetaReference::key('k.none', '')) ]);
    is_deeply(items_of(path('out.mp4')), [ [ 0, 1, 'title', 't' ], [ 0, 2, 'wxyz', 'kept' ], [ 0, 3, 's:b', 'was' ], [ 0, 4, 'k.b', 'was' ] ], 'each removed, and what is not named is left');
    is_deeply(Mp4Reference::meta(path('out.mp4'))->{keys}, [ [ 'mdta', 'k.b' ] ], 'the one key that is left is numbered 1');
    amend(path('in.mp4'), path('out.mp4'), [ map { MetaReference::none(MetaReference::key($_, '')) } qw(k.a k.b k.c) ]);
    is_deeply(Mp4Reference::meta(path('out.mp4'))->{moov}, [qw(mvhd trak udta)], 'with every key removed there is no meta of keys');
    amend(path('in.mp4'), path('out.mp4'), [ MetaReference::none(MetaReference::text(title => '')), MetaReference::none(MetaReference::cover('')), MetaReference::none(MetaReference::code('abcd', 0, '')),
                                             MetaReference::none(MetaReference::code('wxyz', 0, '')), MetaReference::none(MetaReference::own('s', 'a', '')), MetaReference::none(MetaReference::own('s', 'b', '')) ]);
    is_deeply(Mp4Reference::meta(path('out.mp4'))->{moov}, [qw(mvhd trak meta)], 'and with every tag removed there is no udta: a box left empty is not written');
    unlink path($_) for qw(in.mp4 out.mp4);
}

# A name said in all three forms.
{
    my $udta = sub { Mp4Build::box('udta', @_) };
    my $three = made(Mp4Build::tracked(tracks => [ { samples => \@samples, chunks => [40] } ],
                                       moov => [ $udta->(Mp4Build::third(titl => "third\0"), Mp4Build::classic("\xA9nam", 'second'), Mp4Build::meta(items => [ Mp4Build::text("\xA9nam", 'first'), Mp4Build::text("\xA9cmt", 'kept') ]),
                                                         Mp4Build::third(dscp => "kept too\0"), Mp4Build::classic("\xA9xyz", '+51/'), Mp4Build::third(auth => "An Author\0"), Mp4Build::box('vend', 'a box of no known name')) ]), 'three.mp4');
    amend($three, path('out.mp4'), [ MetaReference::none(MetaReference::text(title => '')) ]);
    is_deeply(items_of(path('out.mp4')), [ [ 0, 1, 'comment', 'kept' ], [ 1, 2, "\xA9xyz", '+51/' ], [ 2, 1, 'description', 'kept too' ], [ 2, 2, 'auth', 'An Author' ] ], 'removed, a name said in all three forms is gone from all three');
    amend($three, path('out.mp4'), [ MetaReference::text(title => 'now') ]);
    is_deeply(items_of(path('out.mp4')), [ [ 0, 1, 'title', 'now' ], [ 0, 1, 'comment', 'kept' ], [ 1, 2, "\xA9xyz", '+51/' ], [ 2, 1, 'description', 'kept too' ], [ 2, 2, 'auth', 'An Author' ] ],
              'set, it is in the list alone, in the place it had there');
    is_deeply(Mp4Reference::meta(path('out.mp4'))->{udta}, [ 'meta', 'dscp', "\xA9xyz", 'auth', 'vend' ], 'and the other boxes of udta are where they were, one of no known name among them');
    amend($three, path('out.mp4'), [ MetaReference::none(MetaReference::code("\xA9xyz", 0, '')), MetaReference::none(MetaReference::code('auth', 0, '')), MetaReference::text(description => 'set') ]);
    is_deeply(items_of(path('out.mp4')), [ [ 0, 1, 'title', 'first' ], [ 0, 1, 'comment', 'kept' ], [ 0, 1, 'description', 'set' ] ], 'an unknown code of udta and one of the 3GPP boxes are removed by their four bytes');
    amend($three, path('out.mp4'), [], $CLEAR);
    is_deeply([ items_of(path('out.mp4')), Mp4Reference::meta(path('out.mp4'))->{udta} ], [ [], ['vend'] ], 'cleared, all of them go, and the box of no known name is left');
    is_deeply([ map { $_->{samples} } @{ SamplesReference::tracks(path('out.mp4')) } ], [ \@samples ], 'with every sample where its index says');
    unlink path($_) for qw(three.mp4 out.mp4);
}

# The header's fields, in files of other writers.
{
    my $two = made(Mp4Build::tracked(tracks => [ { kind => 'soun', samples => \@sound, chunks => [25], name => "Sound\0", language => 0x15C7 }, { samples => \@samples, chunks => [40], name => "\x07Picture" } ],
                                     mvhd => Mp4Build::mvhd_with(made => 5, changed => 6)), 'two.mp4');
    amend($two, path('out.mp4'), [ MetaReference::head(made => 9_000_000_000), MetaReference::head(language => 'deu'), MetaReference::head(track_name => 'Renamed'), MetaReference::head(rotation => 180) ]);
    my %read = map { $_->[2] => $_->[3] } @{ items_of(path('out.mp4')) };
    is_deeply(\%read, { made => 9_000_000_000, changed => 6, language => 'deu', track_name => 'Renamed', rotation => 180 }, 'a time past 32 bits, a language, a name and a half turn are set in a file of two tracks');
    my $bytes = slurp(path('out.mp4'));
    my @moov = Mp4Reference::boxes(Mp4Reference::box('moov', Mp4Reference::boxes($bytes))->[1]);
    my @traks = map { [ Mp4Reference::boxes($_->[1]) ] } grep { $_->[0] eq 'trak' } @moov;
    my @versions = (ord Mp4Reference::box('mvhd', @moov)->[1], map { my @t = @$_; (ord Mp4Reference::box('tkhd', @t)->[1], ord Mp4Reference::box('mdhd', Mp4Reference::boxes(Mp4Reference::box('mdia', @t)->[1]))->[1]) } @traks);
    is_deeply(\@versions, [ 1, 1, 1, 1, 1 ], 'every box of times, of both tracks, is version 1');
    my @mdhd = map { Mp4Reference::box('mdhd', Mp4Reference::boxes(Mp4Reference::box('mdia', @$_)->[1]))->[1] } @traks;
    is_deeply([ map { [ Mp4Build::u64(substr $_, 4, 8), Mp4Build::u64(substr $_, 12, 8), unpack('N', substr $_, 20, 4), Mp4Build::u64(substr $_, 24, 8), unpack('n', substr $_, 32, 2) ] } @mdhd ], [ [ 9_000_000_000, 0, 600, 600, 0x15C7 ], [ 9_000_000_000, 0, 600, 600, 0x10B5 ] ],
              'each with the time, its own time of change, ticks and length as they were, and the language of the track of sound left as it was');
    is_deeply([ map { substr Mp4Reference::box('hdlr', Mp4Reference::boxes(Mp4Reference::box('mdia', @$_)->[1]))->[1], 24 } @traks ], [ "Sound\0", "Renamed\0" ], 'the name is that of the video track alone');
    is_deeply([ map { $_->{samples} } @{ SamplesReference::tracks(path('out.mp4')) } ], [ \@sound, \@samples ], 'and every sample of both is where its index says');
    amend(path('out.mp4'), path('back.mp4'), [ MetaReference::head(made => 7), MetaReference::none(MetaReference::head(changed => 0)), MetaReference::none(MetaReference::head(language => '')),
                                               MetaReference::none(MetaReference::head(track_name => '')), MetaReference::none(MetaReference::head(rotation => 0)) ]);
    is_deeply({ map { $_->[2] => $_->[3] } @{ items_of(path('back.mp4')) } }, { made => 7 }, 'a small time set and the rest removed: the boxes stay version 1, and say nothing else');
    amend($two, path('out.mp4'), [], $CLEAR);
    is_deeply(items_of(path('out.mp4')), [], 'cleared, the times are nought and the track has no name');
    is_deeply(amend(made(Mp4Build::tracked(tracks => [ { kind => 'soun', samples => \@sound, chunks => [25] } ]), 'sound.mp4'), path('out.mp4'), [ MetaReference::head(made => 5), MetaReference::text(title => 't') ])->[0], 0,
              'a file with no video track takes a time and a tag');
    unlink path($_) for qw(two.mp4 out.mp4 back.mp4 sound.mp4);
}

# XMP, where a file has it.
{
    my $id = pack 'H*', 'be7acfcb97a942e89c71999491e3afac';
    my $top = sub { [ map { $_->[0] } Mp4Reference::boxes(slurp(path('out.mp4'))) ] };
    my $packets = sub { [ map { $_->[3] } grep { $_->[1] == 6 } @{ items_of(path('out.mp4')) } ] };
    # The boxes of udta, by a walk that stops at what is no box: a .mov ends its udta with four bytes of nought.
    my $in_udta_now = sub { [ map { $_->[0] } SamplesReference::boxes(SamplesReference::inside(slurp(path('out.mp4')), qw(moov udta)) // '') ] };
    my $in_moov_now = sub { [ map { $_->[0] } SamplesReference::boxes(SamplesReference::inside(slurp(path('out.mp4')), 'moov')) ] };
    my @tracks = (tracks => [ { samples => \@samples, chunks => [40] } ]);
    my $after = made(Mp4Build::tracked(@tracks, after => Mp4Build::box('uuid', $id, 'old, after the frames') . Mp4Build::box('uuid', 'another kind of box.....')), 'x.mp4');
    amend($after, path('out.mp4'), [ MetaReference::xmp('new') ]);
    is_deeply([ $top->(), $packets->() ], [ [qw(ftyp moov mdat uuid uuid)], ['new'] ], 'a packet at the top is replaced where it lies, and a uuid box of another kind is left');
    is_deeply([ map { $_->{samples} } @{ SamplesReference::tracks(path('out.mp4')) } ], [ \@samples ], 'with every sample where its index says');
    amend($after, path('out.mp4'), [ MetaReference::none(MetaReference::xmp('')) ]);
    is_deeply([ $top->(), $packets->() ], [ [qw(ftyp moov mdat uuid)], [] ], 'removed, its box is gone');
    my $in_udta = made(Mp4Build::tracked(@tracks, moov => [ Mp4Build::box('udta', Mp4Build::box('XMP_', 'old, in udta'), "\0\0\0\0") ]), 'x.mp4');
    amend($in_udta, path('out.mp4'), [ MetaReference::xmp('new, in udta') ]);
    is_deeply([ $top->(), $packets->(), $in_udta_now->() ], [ [qw(ftyp moov mdat)], ['new, in udta'], ['XMP_'] ], 'a packet in udta is replaced there, and no box is added at the top');
    amend($in_udta, path('out.mp4'), [ MetaReference::text(title => 't') ]);
    my $udta = SamplesReference::inside(slurp(path('out.mp4')), qw(moov udta));
    is(substr($udta, -4), "\0\0\0\0", 'a udta that ends in four bytes of nought, as a .mov has it, still ends in them when a tag is added');
    is_deeply(items_of(path('out.mp4')), [ [ 0, 1, 'title', 't' ], [ 0, 6, '', 'old, in udta' ] ], 'and both the tag and the packet are read');
    amend($in_udta, path('out.mp4'), [], $CLEAR);
    is_deeply($in_moov_now->(), [qw(mvhd trak)], 'cleared, a udta left with nothing but its four bytes of nought is not written');
    unlink path($_) for qw(x.mp4 out.mp4);
}

# Clear.
{
    my @all = (MetaReference::text(title => 'Tulip'), MetaReference::cover(MetaReference::png()), MetaReference::own('s', 'n', 'v'), MetaReference::code('abcd', 1, 'x'),
               MetaReference::key('org.example.seed', 'tulip'), MetaReference::head(made => 9_000_000_000), MetaReference::head(changed => 5), MetaReference::head(language => 'fra'),
               MetaReference::head(track_name => 'Tulips'), MetaReference::head(rotation => 90), MetaReference::xmp('<x/>'));
    Video::Frames::_file_with(path('full.mp4'), \@some, \@all, %size);
    amend(path('full.mp4'), path('out.mp4'), [], $CLEAR);
    my $m = Mp4Reference::meta(path('out.mp4'));
    is_deeply([ $m->{top}, $m->{moov}, items_of(path('out.mp4')) ], [ [qw(ftyp moov mdat)], [qw(mvhd trak)], [] ], 'cleared, a file with everything has no udta, no meta of keys and no packet, and says nothing');
    my $h = Mp4Reference::head(path('out.mp4'));
    is_deeply([ @$h{qw(mvhd_made mvhd_changed tkhd_made mdhd_made language handler_name mvhd_version)}, $h->{matrix} ], [ 0, 0, 0, 0, 0x55C4, "\0", 1, [ 0x10000, 0, 0, 0, 0x10000, 0, 0, 0, 0x40000000 ] ],
              'its times are nought, its language is und, its track has no name and its matrix is the unit one');
    is_deeply(Mp4Reference::read_file(path('out.mp4'))->{frames} ? [ map { [ Video::Frames::_decode(path('out.mp4'), $_) ] } 0 .. 3 ] : [], [ map { [ Video::Frames::_decode(path('plain.mp4'), $_) ] } 0 .. 3 ], 'and every frame decodes as it does in the plain file');
    amend(path('full.mp4'), path('out.mp4'), [ MetaReference::text(artist => 'only this'), MetaReference::key('k', 'and this') ], $CLEAR);
    is_deeply(items_of(path('out.mp4')), [ [ 0, 1, 'artist', 'only this' ], [ 0, 4, 'k', 'and this' ] ], 'cleared and given two things, a file has those two and nothing else');
    unlink path($_) for qw(full.mp4 out.mp4);
}

# What is refused, and why.
{
    my @tracks = (tracks => [ { samples => \@samples, chunks => [40] } ]);
    my %refused = (
        'a file with no moov'                => [ 1, Mp4Build::ftyp() . Mp4Build::box('mdat', 'frames') ],
        'an empty file'                      => [ 1, '' ],
        'a file whose moov holds nothing'    => [ 1, Mp4Build::ftyp() . Mp4Build::box('moov') . Mp4Build::box('mdat', 'frames') ],
        'a file whose boxes do not fill it'  => [ 1, Mp4Build::tracked(@tracks) . 'x' x 5 ],
        'a file whose last box lies'         => [ 1, Mp4Build::tracked(@tracks) . pack('N a4', 900, 'free') . 'short' ],
        'a file of more boxes than are read' => [ 1, Mp4Build::tracked(@tracks) . Mp4Build::box('free', '') x 1100 ],
        'a moov that is packed'              => [ 1, Mp4Build::tracked(@tracks, moov => [ Mp4Build::box('cmov', 'packed') ]) ],
        'a file in fragments, by its moof'   => [ 2, Mp4Build::tracked(@tracks, after => Mp4Build::box('moof', 'a fragment')) ],
        'a file in fragments, by its mvex'   => [ 2, Mp4Build::tracked(@tracks, moov => [ Mp4Build::box('mvex', 'more follows') ]) ],
        'a file with a meta at the top'      => [ 3, Mp4Build::tracked(@tracks, after => Mp4Build::box('meta', 'places')) ],
        'a file with an sidx'                => [ 3, Mp4Build::tracked(@tracks, before => [ Mp4Build::box('sidx', 'places') ]) ],
        'a file with an mfra'                => [ 3, Mp4Build::tracked(@tracks, after => Mp4Build::box('mfra', 'places')) ],
        'a track with an saio'               => [ 3, Mp4Build::tracked(tracks => [ { samples => \@samples, chunks => [40], stbl => [ Mp4Build::box('saio', 'places') ] } ]) ],
        'a track whose frames are elsewhere' => [ 3, Mp4Build::tracked(tracks => [ { samples => \@samples, chunks => [40], dinf => Mp4Build::box('dinf', Mp4Build::box('dref', pack('N N', 0, 1), Mp4Build::box('url ', pack('N', 0), 'file://elsewhere'))) } ]) ],
    );
    for my $what (sort keys %refused) {
        my ($reason, $bytes) = @{ $refused{$what} };
        my $from = made($bytes, 'bad.mp4');
        is_deeply(amend($from, path('out.mp4'), [ MetaReference::text(title => 't') ]), [ 3, 0, $reason, 0 ], "$what is refused, for reason $reason");
        is_deeply(held(), [ 'bad.mp4', 'plain.mp4' ], 'and nothing is written');
    }
    my $sound = made(Mp4Build::tracked(tracks => [ { kind => 'soun', samples => \@sound, chunks => [25] } ]), 'bad.mp4');
    for my $field ([ language => 'eng' ], [ track_name => 'n' ], [ rotation => 90 ]) {
        is_deeply(amend($sound, path('out.mp4'), [ MetaReference::head(@$field) ]), [ 3, 0, 5, 0 ], "a file with no video track is refused a $field->[0], for reason 5");
    }
    is_deeply(amend($sound, path('out.mp4'), [ map { MetaReference::none(MetaReference::head($_ => 0)) } qw(language track_name rotation) ])->[0], 0, 'but not their removal, which leaves it as it was');
    unlink path('out.mp4');
    my $moved = made(Mp4Build::tracked(tracks => [ { samples => \@samples, chunks => [40], dinf => Mp4Build::box('dinf', Mp4Build::box('dref', 'short')) }, { samples => \@sound, chunks => [25], dinf => '' } ]), 'bad.mp4');
    is_deeply(amend($moved, path('out.mp4'), [ MetaReference::text(title => 't') ])->[0], 0, 'a track with no dref, and one too short to say, are taken to keep their frames in this file');
    unlink path('out.mp4'), path('bad.mp4');
    is_deeply(amend(path('plain.mp4'), path('out.mp4'), [ MetaReference::text(colour => 'red') ]), [ 1, 0, 0, 0 ], 'a list that is not held is the mistake of the one who gave it');
    is_deeply(amend(path('plain.mp4'), path('out.mp4'), [ MetaReference::chapter(5, 'late', 30) ]), [ 1, 0, 0, 0 ], 'so are chapters that begin after the video does');
    is_deeply(amend(path('plain.mp4'), path('out.mp4'), [], 2), [ 1, 0, 0, 0 ], 'and a flag that is not known');
    is_deeply(amend(path('plain.mp4'), '', []), [ 1, 0, 0, 0 ], 'and a path of no bytes to write to');
    is_deeply(amend('', path('out.mp4'), []), [ 1, 0, 0, 0 ], 'or to read');
    is_deeply(amend("a\0b", undef, []), [ 1, 0, 0, 0 ], 'or one with a nought in it');
    is_deeply(amend(path('nothing.mp4'), path('out.mp4'), []), [ 4, Errno::ENOENT, 0, 0 ], 'a file that is not there could not be read, for the system\'s reason');
    my $said = amend($dir, path('out.mp4'), []);
    is_deeply([ $said->[0], scalar(grep { $said->[1] == $_ } Errno::EISDIR, Errno::EACCES, Errno::EINVAL), @$said[ 2, 3 ] ], [ 4, 1, 0, 0 ], 'nor could a directory');
    is_deeply(amend(path('plain.mp4'), path('no', 'such', 'place.mp4'), []), [ 5, Errno::ENOENT, 0, 0 ], 'and a path in no directory could not be written');
    is_deeply(held(), ['plain.mp4'], 'and nothing is written for any of them');
}

# A place that would pass 4 GiB where it is held in 32 bits.
SKIP: {
    my $file = path('far.mp4');
    my $unmade = Mp4Build::past_4gib($file);
    skip $unmade, 3 if $unmade;
    is_deeply(amend($file, path('out.mp4'), [ MetaReference::text(title => 'ten bytes!') ]), [ 3, 0, 4, 0 ], 'a place 6 bytes short of 4 GiB, moved by a tag, is refused for reason 4');
    is_deeply(held(), [ 'far.mp4', 'plain.mp4' ], 'and nothing is written');
    is_deeply(amend($file, path('out.mp4'), [ MetaReference::text(title => 'ten bytes!') ], 2)->[0], 1, 'before a byte of its frames is read');
    unlink $file;
}
is_deeply(held(), ['plain.mp4'], 'made or not, the long file is gone');

# Where the new file goes: beside the path, or elsewhere.
{
    File::Copy::copy(path('plain.mp4'), path('in.mp4')) or die;
    my $then = time - 1000;
    utime $then, $then, path('in.mp4') or die;
    my $said = amend(path('in.mp4'), path('copy.mp4'), [ MetaReference::text(title => 'Tulip') ]);
    is_deeply([ slurp(path('in.mp4')) eq $plain, (stat path('in.mp4'))[9] ], [ 1, $then ], 'written elsewhere, the first file is the same bytes and was changed when it was');
    is_deeply(held(), [ 'copy.mp4', 'in.mp4', 'plain.mp4' ], 'and one new file is there');
    $said = amend(path('in.mp4'), undef, [ MetaReference::text(title => 'Tulip') ]);
    is_deeply([ $said->[0], slurp(path('in.mp4')) eq slurp(path('copy.mp4')) ], [ 0, 1 ], 'written beside its own path, the file takes its own place');
    is_deeply(held(), [ 'copy.mp4', 'in.mp4', 'plain.mp4' ], 'with nothing left beside it');
    open my $taken, '>', path('in.mp4.writing') or die;
    print {$taken} 'another writer';
    close $taken;
    is(amend(path('in.mp4'), undef, [ MetaReference::text(artist => 'A') ])->[0], 0, 'where PATH.writing is taken the next name is used');
    is(slurp(path('in.mp4.writing')), 'another writer', 'and the other file is as it was');
    unlink path($_) for qw(in.mp4 copy.mp4 in.mp4.writing);
}

# The mode of the file, and a link at its path.
SKIP: {
    skip 'a mode is not kept on this system', 5 if $^O eq 'MSWin32';
    my $was = umask 022;
    File::Copy::copy(path('plain.mp4'), path('in.mp4')) or die;
    chmod 0600, path('in.mp4') or die;
    amend(path('in.mp4'), undef, [ MetaReference::text(title => 'Tulip') ]);
    is(sprintf('%04o', (stat path('in.mp4'))[2] & 07777), '0600', 'a file of mode 0600 is 0600 when it has been amended, under a umask that would give 0644');
    chmod 0664, path('in.mp4') or die;
    umask 077;
    amend(path('in.mp4'), path('other.mp4'), [ MetaReference::text(artist => 'A') ]);
    is(sprintf('%04o', (stat path('other.mp4'))[2] & 07777), '0664', 'and one of mode 0664 written elsewhere is 0664 there, under a umask that would give 0600');
    umask $was;
    unlink path('other.mp4');
    skip 'no links here', 3 unless eval { symlink path('in.mp4'), path('link.mp4') };
    my $target = slurp(path('in.mp4'));
    is(amend(path('link.mp4'), undef, [ MetaReference::text(comment => 'through a link') ])->[0], 0, 'a file is amended through a link to it');
    ok(!-l path('link.mp4'), 'the link is replaced by the new file');
    is(slurp(path('in.mp4')), $target, 'and the file it pointed at is as it was');
    unlink path($_) for qw(in.mp4 link.mp4);
}

# A failing disk, and failing memory.
{
    my $from = made(Mp4Build::tracked(tracks => [ { samples => \@samples, chunks => [40] } ], moov => [ Mp4Build::box('udta', Mp4Build::meta(items => [ Mp4Build::text("\xA9nam", 'was') ])) ],
                                      after => Mp4Build::box('uuid', pack('H*', 'be7acfcb97a942e89c71999491e3afac'), 'old')), 'in.mp4');
    my $was = slurp($from);
    my @change = (MetaReference::text(title => 'now'), MetaReference::key('k', 'v'), MetaReference::xmp('new'));
    Video::Frames::_filing_hook(-1);
    my $good = amend($from, path('out.mp4'), \@change);
    my $calls = Video::Frames::_filing_restore();
    is($good->[0], 0, 'through the seams a file is amended');
    my $want = slurp(path('out.mp4'));
    unlink path('out.mp4');
    my ($wrong, $left, $changed, %answers) = (0, 0, 0);
    for my $n (0 .. $calls - 1) {
        Video::Frames::_filing_hook($n, Errno::ENOSPC);
        my $said = amend($from, path('out.mp4'), \@change);
        Video::Frames::_filing_restore();
        $answers{ $said->[0] }++;
        $wrong++ unless ($said->[0] == 4 || $said->[0] == 5) && $said->[1] == Errno::ENOSPC;
        $left++ if "@{ held() }" ne 'in.mp4 plain.mp4';
        $changed++ if slurp($from) ne $was;
    }
    cmp_ok($calls, '>=', 20, "it is amended in $calls system calls");
    is($wrong, 0, 'with each failing in turn the file could not be read or could not be written, for the system\'s reason');
    is_deeply([ sort keys %answers ], [ 4, 5 ], 'some of them calls of reading and some of writing');
    is($left, 0, 'the directory holds what it held');
    is($changed, 0, 'and the old file is as it was');
    for my $n (0 .. $calls - 1) {
        Video::Frames::_filing_hook($n, Errno::EIO);
        my $said = amend($from, undef, \@change);
        Video::Frames::_filing_restore();
        $left++ if "@{ held() }" ne 'in.mp4 plain.mp4';
        $changed++ if slurp($from) ne $was;
    }
    is_deeply([ $left, $changed ], [ 0, 0 ], 'amended in its own place with each call failing in turn, the file is as it was and nothing is left beside it');
    Video::Frames::_allocator_hook(-1);
    amend($from, path('out.mp4'), \@change);
    my $askings = Video::Frames::_allocator_calls();
    unlink path('out.mp4');
    my ($unsaid, $live) = (0, 0);
    for my $n (0 .. $askings - 1) {
        Video::Frames::_allocator_hook($n);
        my $said = amend($from, path('out.mp4'), \@change);
        $unsaid++ unless $said->[0] == 2;
        $live++ if Video::Frames::_allocator_live();
        $left++ if "@{ held() }" ne 'in.mp4 plain.mp4';
    }
    Video::Frames::_allocator_restore();
    is($askings, 6, 'it asks for memory six times: the list, the boxes at the top, the old moov, room for keys, the new moov and a block');
    is_deeply([ $unsaid, $live, $left ], [ 0, 0, 0 ], 'with each asking failing in turn there is no memory, nothing is held and nothing is written');
    is(amend($from, path('out.mp4'), \@change)->[0], 0, 'and after all of that it is amended still');
    is(slurp(path('out.mp4')), $want, 'to the same bytes as the first time');
    unlink path($_) for qw(in.mp4 out.mp4);
}

# Memory does not grow with the frames.
{
    my %asked;
    for my $megabytes (1, 24) {
        my $from = made(Mp4Build::tracked(tracks => [ { samples => [ ('x' x 1_048_576) x $megabytes ], chunks => [$megabytes] } ]), 'big.mp4');
        Video::Frames::_allocator_hook(-1);
        my $said = amend($from, path('out.mp4'), [ MetaReference::text(title => 'Tulip') ]);
        $asked{$megabytes} = [ Video::Frames::_allocator_bytes(), Video::Frames::_allocator_calls(), Video::Frames::_allocator_live() ];
        Video::Frames::_allocator_restore();
        is($said->[0], 0, "a file of $megabytes MiB of frames is amended");
        unlink path('big.mp4'), path('out.mp4');
    }
    cmp_ok($asked{24}[0] - $asked{1}[0], '<', 1000, 'the memory asked for a file of 24 MiB is that asked for one of 1 MiB, but for the lengths of 23 more samples in each moov');
    is_deeply([ $asked{24}[1], $asked{24}[2] ], [ $asked{1}[1], 0 ], 'in the same number of askings, with nothing left held');
}

# Boxes of times too short to hold them, and a file of more lists than one.
{
    for my $which (qw(mdhd tkhd)) {
        my $short = Mp4Build::box($which, pack('N N', 0, 5));
        my $from = made(Mp4Build::tracked(tracks => [ { samples => \@samples, chunks => [40], $which => $short } ]), 'short.mp4');
        is_deeply([ @{ amend($from, path('out.mp4'), [ MetaReference::text(title => 'new'), MetaReference::head(made => 77) ]) }[ 0 .. 2 ] ], [ 0, 0, 0 ], "a file whose $which is too short for its times is amended");
        my $bytes = slurp(path('out.mp4'));
        ok(index($bytes, $short) > 0, 'that box is the bytes it was');
        is_deeply([ [ map { "$_->[2]=$_->[3]" } @{ items_of(path('out.mp4')) } ], [ map { @{ $_->{samples} } } @{ SamplesReference::tracks(path('out.mp4')) } ] ], [ [ 'title=new', 'made=77' ], \@samples ],
                  'the title and the time of the movie are read, and the samples are where the index says');
        unlink $from, path('out.mp4');
    }
    my $keys = sub { Mp4Build::box('meta', Mp4Build::hdlr('mdta'), Mp4Build::box('keys', pack('N N', 0, 1), Mp4Build::box('mdta', $_[0])), Mp4Build::box('ilst', pack('N N', 16 + 8 + length $_[1], 1) . Mp4Build::data(1, $_[1]))) };
    my $tags = sub { Mp4Build::meta(items => [ Mp4Build::text("\xA9nam", $_[0]), Mp4Build::text("\xA9cmt", "of $_[0]") ]) };
    my $from = made(Mp4Build::tracked(tracks => [ { samples => \@samples, chunks => [40] } ],
        moov => [ $keys->('a.key', 'first'), $keys->('b.key', 'second'), $tags->('moov one'), $tags->('moov two'),
                  Mp4Build::box('udta', $keys->('c.key', 'in udta'), $keys->('d.key', 'in udta too'), $tags->('udta one'), $tags->('udta two')),
                  Mp4Build::box('udta', $tags->('second udta')) ]), 'lists.mp4');
    my @was = map { "$_->[2]=$_->[3]" } @{ items_of($from) };
    is(scalar(@was), 14, 'a file with four lists of keys and five of tags, in moov and in two udta, says fourteen things');
    is_deeply([ @{ amend($from, path('out.mp4'), [ MetaReference::text(title => 'new'), MetaReference::key('z.key', 'added'), MetaReference::none(MetaReference::key('d.key', '')) ]) }[ 0 .. 2 ] ], [ 0, 0, 0 ],
              'it is given a title and a key, and has a key removed');
    my @now = map { "$_->[2]=$_->[3]" } @{ items_of(path('out.mp4')) };
    is_deeply([ grep { /^title=/ } @now ], ['title=new'], 'the title is said once, where five lists each said one');
    is_deeply([ sort grep { /key=/ } @now ], [ 'a.key=first', 'b.key=second', 'c.key=in udta', 'z.key=added' ], 'the key is added to one list, the other is gone from its own, and every other key is as it was');
    is_deeply([ sort grep { /^comment=/ } @now ], [ sort grep { /^comment=/ } @was ], 'and the five comments are the five there were');
    is_deeply([ map { @{ $_->{samples} } } @{ SamplesReference::tracks(path('out.mp4')) } ], \@samples, 'the samples are where the index says');
    unlink $from, path('out.mp4');
}

# A packet added to a file that had none, on a failing disk.
{
    my $from = made(Mp4Build::tracked(tracks => [ { samples => \@samples, chunks => [40] } ]), 'in.mp4');
    my @change = (MetaReference::xmp('a packet'));
    Video::Frames::_filing_hook(-1);
    amend($from, path('out.mp4'), \@change);
    my $calls = Video::Frames::_filing_restore();
    unlink path('out.mp4');
    my ($wrong, $left) = (0, 0);
    for my $n (0 .. $calls - 1) {
        Video::Frames::_filing_hook($n, Errno::ENOSPC);
        my $said = amend($from, path('out.mp4'), \@change);
        Video::Frames::_filing_restore();
        $wrong++ unless ($said->[0] == 4 || $said->[0] == 5) && $said->[1] == Errno::ENOSPC;
        $left++ if "@{ held() }" ne 'in.mp4 plain.mp4';
    }
    is_deeply([ $wrong, $left ], [ 0, 0 ], "a packet is added in $calls system calls, and with each failing in turn nothing is written and the reason is the system's");
    unlink $from;
}

done_testing;
