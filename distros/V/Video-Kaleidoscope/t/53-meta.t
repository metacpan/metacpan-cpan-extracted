#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use File::Basename ();
use File::Spec ();
use File::Temp ();
use Video::Frames qw(meta reader writer);
use Video::Kaleidoscope qw(kaleidoscope);

# What a video says of itself: write is given the hash Video::Frames'
# writer takes, and gives it on. The file is then what that writer writes
# from the same frames and the same hash.

eval { alarm 300 };

my $dir = File::Temp::tempdir(CLEANUP => 1);
sub path { File::Spec->catfile($dir, @_) }
sub left { opendir my $d, $dir or die $!; my @left = sort grep { !/^\.\.?$/ } readdir $d; closedir $d; @left }
sub bytes_of { my ($file) = @_; open my $in, '<:raw', $file or die "cannot read $file: $!"; local $/; return scalar <$in> }
sub said { my ($code) = @_; return '' if eval { $code->(); 1 }; my $words = $@; $words =~ s/ at \S+ line \d+\.\n\z//; return $words }

my @colours = ('#ff0044', '#ffd400', '#0b3d91');
my $k = kaleidoscope(colours => \@colours, seed => 'tulip', size => 32, seconds => 1);
my $plain = $k->write(path('plain.mp4'));
is_deeply(meta(path('plain.mp4')), {}, 'a video written with nothing asked says nothing of itself');

my $cover = "\x89PNG\r\n\x1A\n a cover that is no picture past its first bytes";
my %given = (
    title => "Caf\x{E9}", artist => 'LNATION', comment => 'thirty frames', season => 3, track => [ 3, 12 ], cover => $cover,
    own => { 'com.apple.iTunes' => { SEED => 'tulip' } }, keys => { 'org.example.seed' => 'tulip' },
    made => 9_000_000_000, language => 'fra', track_name => 'Tulips', rotation => 90, xmp => '<x:xmpmeta/>',
    chapters => [ { frame => 0, title => 'Opening' }, { frame => 15, title => 'Return' } ],
);

# Written with a hash, and read back.
{
    my $made = $k->write(path('said.mp4'), meta => \%given);
    is_deeply([ sort keys %$made ], [qw(bytes frames level path)], 'writing with a hash says what writing says');
    is_deeply([ $made->{frames}, $made->{bytes}, $made->{path} ], [ 30, -s path('said.mp4'), path('said.mp4') ], 'thirty frames, the bytes of the file, at the path');
    cmp_ok($made->{bytes}, '>', $plain->{bytes}, 'and the file is larger by what it says');
    my $read = meta(path('said.mp4'));
    is_deeply([ @$read{qw(title artist comment season track cover language track_name rotation xmp made)} ],
              [ "Caf\x{E9}", 'LNATION', 'thirty frames', 3, [ 3, 12 ], $cover, 'fra', 'Tulips', 90, '<x:xmpmeta/>', 9_000_000_000 ],
              'Video::Frames reads back each tag, the cover, the fields of the header and the packet');
    is_deeply([ $read->{own}, $read->{keys} ], [ $given{own}, $given{keys} ], 'the tag of the caller\'s own and the key');
    is_deeply([ map { [ @$_{qw(frame title)} ] } @{ $read->{chapters} } ], [ [ 0, 'Opening' ], [ 15, 'Return' ] ], 'and the two chapters at their frames');

    # The same frames and the same hash through Video::Frames' own writer.
    my $video = writer(path('theirs.mp4'), width => 32, height => 32, frames => 30, meta => \%given);
    $video->frame($k->frame($_)) for 0 .. 29;
    $video->end;
    ok(bytes_of(path('said.mp4')) eq bytes_of(path('theirs.mp4')), 'the file is, byte for byte, what Video::Frames\' writer writes from the same frames and the same hash');

    my ($with, $without) = (reader(path('said.mp4')), reader(path('plain.mp4')));
    is(scalar(grep { $with->frame($_) ne $without->frame($_) } 0 .. 29), 0, 'every frame of it is the frame of the video that says nothing');
    my $check = $k->decodes(path('said.mp4'));
    is_deeply([ @$check{qw(ok said frames)} ], [ 1, 1, 30 ], 'and the check of the decoder holds on it');
    is_deeply(meta(path('said.mp4')), meta(path('theirs.mp4')), 'what it says is what that file says');
    $k->write(path('twice.mp4'), meta => { %given });
    ok(bytes_of(path('twice.mp4')) eq bytes_of(path('said.mp4')), 'written again from a copy of the hash, it is the same bytes');
}

# Nothing given is nothing written.
for my $case ([ 'an empty hash', meta => {} ], [ 'undef', meta => undef ], [ 'a recipe and chapters that are false', recipe => 0, chapters => 0 ],
              [ 'all three, each as good as not given', meta => {}, recipe => undef, chapters => '' ]) {
    my ($what, @with) = @$case;
    $k->write(path('none.mp4'), @with);
    ok(bytes_of(path('none.mp4')) eq bytes_of(path('plain.mp4')), "with $what the file is the bytes of the file that says nothing");
}
{
    $k->write(path('only.mp4'), meta => { title => undef, cover => undef });
    ok(bytes_of(path('only.mp4')) eq bytes_of(path('plain.mp4')), 'and so it is where every value of the hash is undef');
}

# A mistake in the hash is answered in the words Video::Frames has, with
# this function's name before them.
{
    unlink path('x.mp4');
    my @mistakes = (
        [ 'a title that is a list', { title => [] }, qr/\Awrite: title is text, and a reference was given\z/ ],
        [ 'a name that is no metadata', { tittle => 'Tulip' }, qr/\Awrite: no metadata is called tittle\z/ ],
        [ 'a season below nought', { season => -1 }, qr/\Awrite: season is a whole number from 0 to \d+\z/ ],
        [ 'a cover that is no picture', { cover => 'words' }, qr/\Awrite: cover is a JPEG or a PNG picture, or a list of up to 16\z/ ],
        [ 'a chapter past the last frame', { chapters => [ { frame => 0, title => 'a' }, { frame => 30, title => 'b' } ] }, qr/\Awrite: chapters begin at frame 0 and rise, each below the 30 frames\z/ ],
        [ 'keys that are a word', { keys => 'word' }, qr/\Awrite: keys is a hash of names, each with text or a hash of type and value\z/ ],
        [ 'a language of four letters', { language => 'fren' }, qr/\Awrite: language is / ],
    );
    for my $mistake (@mistakes) {
        my ($what, $meta, $want) = @$mistake;
        like(said(sub { $k->write(path('x.mp4'), meta => $meta) }), $want, $what);
    }
    ok(!-e path('x.mp4'), 'and after each of them nothing is at the path');
    like(said(sub { $k->write(path('x.mp4'), meta => 'word') }), qr/\Awrite: meta is a hash\z/, 'a hash that is a word');
    like(said(sub { $k->write(path('x.mp4'), meta => [ title => 'Tulip' ]) }), qr/\Awrite: meta is a hash\z/, 'and one that is a list');
    like(said(sub { $k->decodes(path('said.mp4'), meta => {}) }), qr/\Adecodes: no argument is called meta\z/, 'the check of the decoder takes no hash');
}

# What reads the hash runs Perl: an object for a title, and one that
# changes the caller's path as it is read.
{
    package Video::Kaleidoscope::Test::Titled;
    use overload '""' => sub { $_[0]{said}++; 'said by an object' }, fallback => 1;
    package Video::Kaleidoscope::Test::Spoils;
    use overload '""' => sub { ${ $_[0]{target} } = 'elsewhere.mp4'; 'read while the path was changed' }, fallback => 1;
    package main;
    my $object = bless { said => 0 }, 'Video::Kaleidoscope::Test::Titled';
    $k->write(path('object.mp4'), meta => { title => $object });
    is(meta(path('object.mp4'))->{title}, 'said by an object', 'an object that turns itself into a string is its string');
    my $where = path('tied.mp4');
    my $comment = bless { target => \$where }, 'Video::Kaleidoscope::Test::Spoils';
    my $made = $k->write($where, meta => { comment => $comment });
    is_deeply([ $made->{path}, meta(path('tied.mp4'))->{comment}, -e 'elsewhere.mp4' ? 1 : 0 ], [ path('tied.mp4'), 'read while the path was changed', 0 ],
              'a value that changes the caller\'s path as it is read changes nothing of where the video goes');
}

# each still stops a writing, and a death in it is still given on.
{
    unlink path('x.mp4');
    my @left = left();
    my $calls = 0;
    is($k->write(path('x.mp4'), meta => \%given, each => sub { ++$calls < 3 }), undef, 'with a hash given, each that answers false stops the writing');
    is_deeply([ $calls, [ left() ] ], [ 3, \@left ], 'after three frames, with nothing left at the path or beside it');
    like(said(sub { $k->write(path('x.mp4'), meta => \%given, each => sub { die "enough\n" }) }), qr/\Aenough\n?\z/, 'and one that dies is given on as it died');
    is_deeply([ left() ], \@left, 'with nothing left again');
    my @seen;
    my $made = $k->write(path('counted.mp4'), meta => \%given, each => sub { push @seen, "@_"; 1 });
    is_deeply([ scalar(@seen), $seen[0], $seen[-1], meta(path('counted.mp4'))->{title} ], [ 30, '1 30', '30 30', "Caf\x{E9}" ], 'and one that answers true sees every frame of a video that says what it was given');
}

# What Video::Frames gives back is looked at before it is followed.
{
    no warnings 'redefine';
    local *Video::Frames::_abi_items = sub { return 'no list' };
    like(said(sub { $k->write(path('x.mp4'), meta => { title => 'Tulip' }) }), qr/\Awrite: Video::Frames gave no list of what the video says\z/, 'a Video::Frames that gives no list of items is refused in words');
    local *Video::Frames::_abi_items = sub { return [ undef ] };
    like(said(sub { $k->write(path('x.mp4'), meta => { title => 'Tulip' }) }), qr/\Awrite: Video::Frames gave no list/, 'and so is one whose list holds no structures');
    local *Video::Frames::_abi_items = sub { return };
    like(said(sub { $k->write(path('x.mp4'), meta => { title => 'Tulip' }) }), qr/\Awrite: Video::Frames gave no list/, 'or that gives nothing at all');
    ok(!-e path('x.mp4'), 'with nothing written');
}

# Memory that runs out in Video::Frames, at each of its askings in turn.
{
    my %all = (meta => { %given, chapters => undef }, recipe => 1, chapters => 1);
    unlink path('x.mp4');
    my @left = left();
    Video::Frames::_allocator_hook(-1);
    $k->write(path('whole.mp4'), %all);
    my $askings = Video::Frames::_allocator_calls();
    Video::Frames::_allocator_restore();
    my $want = bytes_of(path('whole.mp4'));
    unlink path('whole.mp4');
    my ($unsaid, $held, $stray) = (0, 0, 0);
    for my $n (0 .. $askings - 1) {
        Video::Frames::_allocator_hook($n);
        my $words = said(sub { $k->write(path('x.mp4'), %all) });
        $held++ if Video::Frames::_allocator_live();
        Video::Frames::_allocator_restore();
        $unsaid++ unless $words eq 'write: no memory';
        $stray++ if "@{[ left() ]}" ne "@left";
    }
    cmp_ok($askings, '>=', 5, "a video with a hash, its recipe and its chapters asks Video::Frames for memory $askings times");
    is_deeply([ $unsaid, $held, $stray ], [ 0, 0, 0 ], 'with each asking failing in turn, write says there is no memory, nothing is held and nothing is left');
    $k->write(path('after.mp4'), %all);
    ok(bytes_of(path('after.mp4')) eq $want, 'and after all of that the video is written still, to the same bytes');
}

# A table of Video::Frames from before it took lists of items: a video
# that says nothing is written through it as it was, and one that says
# something is refused in words.
{
    Video::Kaleidoscope::_frames_older(1);
    unlink path('x.mp4');
    like(said(sub { $k->write(path('x.mp4'), meta => { title => 'Tulip' }) }), qr/\Awrite: Video::Frames refused: \S/, 'a Video::Frames whose table has no member for a list refuses a video that says something');
    ok(!-e path('x.mp4'), 'with nothing written');
    $k->write(path('older.mp4'));
    Video::Kaleidoscope::_frames_older(0);
    ok(bytes_of(path('older.mp4')) eq bytes_of(path('plain.mp4')), 'and writes one that says nothing, to the bytes it always was');
    $k->write(path('newer.mp4'), meta => { title => 'Tulip' });
    is(meta(path('newer.mp4'))->{title}, 'Tulip', 'with the whole table back, the title is written');
}

done_testing;
