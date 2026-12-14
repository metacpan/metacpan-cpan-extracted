#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use File::Basename ();
use File::Spec ();
use File::Temp ();
use Video::Frames;

my $here = File::Basename::dirname(File::Spec->rel2abs(__FILE__));
require(File::Spec->catfile($here, $_)) for qw(mp4-reference.pl frames.pl meta-reference.pl mp4-build.pl);

my $dir = File::Temp::tempdir(CLEANUP => 1);
sub path { File::Spec->catfile($dir, @_) }
sub made { my ($bytes) = @_; return Mp4Build::written(path('made.mp4'), $bytes) }

my $KEY = 4;
my @some = map { TestFrames::frame($_, 32, 16) } qw(discs bars noise-24 blend);
my %size = (width => 32, height => 16);

# The keys of a file: each its name, the kind of its value and the value.
sub keys_read {
    my ($from) = @_;
    my ($code, $why, @items) = Video::Frames::_meta_items($from);
    return [ map { [ @$_{qw(name type bytes)} ] } grep { $_->{kind} == $KEY } @items ];
}
sub written { my (@items) = @_; my @r = Video::Frames::_file_with(path('k.mp4'), \@some, \@items, %size); die "not written: @r" if $r[0]; return path('k.mp4') }

Video::Frames::_file(path('plain.mp4'), \@some, %size);
my $plain_frames = Mp4Reference::read_file(path('plain.mp4'))->{frames};

# One key.
{
    my @items = (MetaReference::key('com.apple.quicktime.location.ISO6709', '+51.5074-000.1278/'));
    my $m = Mp4Reference::meta(written(@items));
    is_deeply($m->{top}, [qw(ftyp moov mdat)], 'a file with a key has its three boxes at the top');
    is_deeply($m->{moov}, [qw(mvhd trak meta)], 'and a meta in moov, after the track, with no udta');
    is($m->{keys_bare}, 1, 'meta begins at once with its first box, and has no four bytes of nought');
    is_deeply($m->{keys_meta}, [qw(hdlr keys ilst)], 'and holds hdlr, keys and ilst');
    is($m->{keys_hdlr}, pack('N N a4 x12 C', 0, 0, 'mdta', 0), 'hdlr: mdta, and noughts');
    is_deeply([ @$m{qw(keys_flags keys_count)} ], [ 0, 1 ], 'keys: four bytes of nought and the count');
    my ($names, $values) = MetaReference::keys_of(@items);
    is_deeply([ $m->{keys}, $m->{key_values} ], [ $names, $values ], 'the key under mdta, and its value under the number 1, as text');
    is_deeply(keys_read(path('k.mp4')), [ [ 'com.apple.quicktime.location.ISO6709', 1, '+51.5074-000.1278/' ] ], 'and it is read back');
    is_deeply(Mp4Reference::read_file(path('k.mp4'))->{frames}, $plain_frames, 'with the frames as they are in a file with no key');
}

# Three hundred keys, given in a shuffled order.
{
    TestFrames::seeded(606);
    my @items = map { MetaReference::key(sprintf('org.example.k%03d', $_), "value $_") } 0 .. 299;
    for (my $i = $#items; $i > 0; $i--) {
        my $j = TestFrames::drawn() % ($i + 1);
        @items[ $i, $j ] = @items[ $j, $i ];
    }
    my $m = Mp4Reference::meta(written(@items));
    my ($names, $values) = MetaReference::keys_of(@items);
    is($m->{keys_count}, 300, '300 keys are counted');
    is_deeply($m->{keys}, $names, 'and lie in the order of their names, whatever order they were given in');
    is_deeply($m->{key_values}, $values, 'each value numbered as its key is');
    is_deeply(keys_read(path('k.mp4')), [ map { [ sprintf('org.example.k%03d', $_), 1, "value $_" ] } 0 .. 299 ], 'and all 300 are read back');
    my $forwards = Mp4Reference::slurp(path('k.mp4'));
    is(Mp4Reference::slurp(written(reverse @items)), $forwards, 'the same keys given backwards are the same file');
}

# A key beside a tag, and values that are not text.
{
    my @items = (MetaReference::key('com.apple.quicktime.title', 'the key'), MetaReference::text(title => 'the tag'),
                 MetaReference::key('org.example.count', pack('N', 7), 21), MetaReference::key('org.example.ratio', "\x3F\xC0\0\0", 23),
                 MetaReference::key('org.example.blob', "\0\1\2\xFF", 0), MetaReference::key('org.example.empty', ''));
    my $m = Mp4Reference::meta(written(@items));
    is_deeply($m->{moov}, [qw(mvhd trak meta udta)], 'with a key and a tag, moov holds meta and then udta');
    is_deeply($m->{items}, [ MetaReference::ilst(@items) ], 'the tag is in the list of udta');
    is_deeply([ $m->{keys}, $m->{key_values} ], [ MetaReference::keys_of(@items) ], 'and the keys in the list of moov, each value under the kind it was given as');
    my ($code, $why, @read) = Video::Frames::_meta_items(path('k.mp4'));
    is_deeply([ map { [ @$_{qw(kind name type bytes)} ] } @read ],
              [ [ 1, 'title', 1, 'the tag' ], [ $KEY, 'com.apple.quicktime.title', 1, 'the key' ], [ $KEY, 'org.example.blob', 0, "\0\1\2\xFF" ], [ $KEY, 'org.example.count', 21, pack 'N', 7 ],
                [ $KEY, 'org.example.empty', 1, '' ], [ $KEY, 'org.example.ratio', 23, "\x3F\xC0\0\0" ] ],
              'all are read back: a whole number and a float as the bytes and the kind they had, with the tag of the same meaning beside its key');
    is_deeply(Mp4Reference::meta(written(MetaReference::text(title => 'alone')))->{moov}, [qw(mvhd trak udta)], 'a file with tags and no key has no meta in moov');
    is(-s written(@items), (-s path('plain.mp4')) + Video::Frames::_added(\@items, %size), 'and the file is longer by what the list was said to add');
}

# A file of Apple's writing.
{
    is_deeply(keys_read(File::Spec->catfile($here, 'data', 'outside', 'apple-keys.mov')),
              [ [ 'com.apple.quicktime.title', 1, 'Tulip' ], [ 'com.apple.quicktime.location.ISO6709', 1, '+51.5074-000.1278/' ], [ 'org.example.seed', 1, "tulip \xF0\x9F\x8C\xB7" ],
                [ 'org.example.count', 21, pack 'N', 7 ], [ 'org.example.ratio', 23, "\x3F\xC0\0\0" ] ],
              "the five keys Apple's writer was given are read: three of text, a whole number, and a float as its four bytes");
}

# Files made by hand.
{
    my $key = sub { my ($name, $space) = @_; Mp4Build::box($space // 'mdta', $name) };
    my $value = sub { my ($number, $type, $bytes) = @_; pack('N N', 8 + 16 + length $bytes, $number) . Mp4Build::data($type, $bytes) };
    my $meta = sub {
        my (%m) = @_;
        my @keys = @{ $m{keys} };
        return Mp4Build::box('meta', ($m{bare} ? '' : pack 'N', 0), Mp4Build::hdlr('mdta'),
                             ($m{no_keys} ? '' : Mp4Build::box('keys', pack('N N', 0, $m{count} // scalar @keys), @keys, $m{after_keys} // '')), Mp4Build::box('ilst', @{ $m{values} }));
    };
    my $read = sub { my (%m) = @_; keys_read(made(Mp4Build::file(moov => [ $meta->(%m) ]))) };
    my @two = (keys => [ $key->('first.key'), $key->('second.key') ], values => [ $value->(1, 1, 'one'), $value->(2, 1, 'two') ]);
    my $want = [ [ 'first.key', 1, 'one' ], [ 'second.key', 1, 'two' ] ];
    is_deeply($read->(@two), $want, 'two keys in a meta that begins with four bytes of nought');
    is_deeply($read->(@two, bare => 1), $want, 'and in one that does not, as a .mov has it');
    is_deeply(keys_read(made(Mp4Build::file(moov => [ Mp4Build::box('udta', $meta->(@two)) ]))), $want, 'and in a meta that lies in udta');
    is_deeply($read->(keys => [ $key->('first.key'), $key->('second.key') ], values => [ $value->(2, 1, 'two'), $value->(1, 1, 'one'), $value->(2, 1, 'again') ]),
              [ [ 'second.key', 1, 'two' ], [ 'first.key', 1, 'one' ], [ 'second.key', 1, 'again' ] ], 'values are given in the order the file has them, a key as often as it has a value');
    is_deeply($read->(keys => [ $key->('a.key', 'itsk'), $key->('b.key', "\0\0\0\0") ], values => [ $value->(1, 1, 'one'), $value->(2, 1, 'two') ]),
              [ [ 'a.key', 1, 'one' ], [ 'b.key', 1, 'two' ] ], 'a key under another four bytes than mdta is read by its name all the same');
    is_deeply($read->(keys => [ $key->('a.key') ], values => [ $value->(1, 1, "caf\xE9"), $value->(1, 1, "cut\0here"), $value->(1, 2, "\0u") ]),
              [ [ 'a.key', 0, "caf\xE9" ], [ 'a.key', 1, 'cut' ], [ 'a.key', 2, "\0u" ] ], 'text that is not UTF-8 is bytes, text ends at a nought, and any other kind is given as it is');
    # Lies.
    is_deeply($read->(keys => [ $key->('a.key') ], values => [ $value->(0, 1, 'nought'), $value->(1, 1, 'one'), $value->(2, 1, 'two'), $value->(4294967295, 1, 'last') ]),
              [ [ 'a.key', 1, 'one' ] ], 'a value numbered 0, and one numbered past the count, are each left out');
    is_deeply($read->(keys => [ $key->('a.key'), pack('N a4', 500, 'mdta') . 'longer than keys' ], values => [ $value->(1, 1, 'one'), $value->(2, 1, 'two') ]),
              [ [ 'a.key', 1, 'one' ] ], 'a key whose length passes its box is left out, and the key before it is given');
    is_deeply($read->(keys => [ $key->(''), $key->("a\0b"), $key->('k' x 256), $key->('k' x 255) ], values => [ map { $value->($_, 1, "v$_") } 1 .. 4 ]),
              [ [ 'k' x 255, 1, 'v4' ] ], 'a key of no bytes, one with a nought in it and one of 256 bytes are left out');
    is_deeply($read->(keys => [ $key->('a.key') ], count => 5, values => [ $value->(1, 1, 'one'), $value->(3, 1, 'three') ]),
              [ [ 'a.key', 1, 'one' ] ], 'a count of more keys than there are gives the keys there are');
    is_deeply($read->(keys => [ $key->('a.key'), $key->('b.key') ], count => 1, values => [ $value->(1, 1, 'one'), $value->(2, 1, 'two') ]),
              [ [ 'a.key', 1, 'one' ] ], 'and a count of fewer gives no more than it says');
    is_deeply($read->(@two, no_keys => 1), [], 'a list of values with no list of keys gives nothing');
    is_deeply(keys_read(made(Mp4Build::file(moov => [ Mp4Build::box('meta', pack('N', 0), Mp4Build::hdlr('mdta'), Mp4Build::box('keys', 'short'), Mp4Build::box('ilst', $value->(1, 1, 'one'))) ]))),
              [], 'nor does a list of keys too short for its count');
    is_deeply(keys_read(made(Mp4Build::file(moov => [ Mp4Build::box('meta', pack('N', 0), Mp4Build::hdlr('mdta'), Mp4Build::box('keys', pack('N N', 0, 1), $key->('a.key'))) ]))),
              [], 'nor keys with no list of values');
    is_deeply($read->(keys => [ $key->('a.key') ], values => [ pack('N N', 8, 1), pack('N N', 16, 1) . Mp4Build::box('data', ''), $value->(1, 1, 'whole') ]),
              [ [ 'a.key', 1, 'whole' ] ], 'a value with no data, and one whose data is too short, are passed over');
}

# Memory that runs out at each asking while a list of keys is read.
{
    my $file = written(map { MetaReference::key("org.example.k$_", "v$_") } 1 .. 5);
    Video::Frames::_allocator_hook(-1);
    keys_read($file);
    my $askings = Video::Frames::_allocator_calls();
    my ($unsaid, $live) = (0, 0);
    for my $n (0 .. $askings - 1) {
        Video::Frames::_allocator_hook($n);
        my ($code, $why, @items) = Video::Frames::_meta_items($file);
        $unsaid++ unless $code == 2 && !@items;
        $live++ if Video::Frames::_allocator_live();
    }
    Video::Frames::_allocator_restore();
    cmp_ok($askings, '>=', 8, "five keys are read in $askings askings for memory, one for each name among them");
    is($unsaid, 0, 'with each failing in turn there is no memory, and that is the answer');
    is($live, 0, 'and nothing is left held');
}

done_testing;
