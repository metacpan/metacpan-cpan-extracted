#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use Config;
use Cwd ();
use File::Copy ();
use File::Spec;
use File::Temp ();
use FindBin ();
use Video::Frames qw(coded reader meta);

# The members that came with metadata, called from another extension's C,
# and an extension built against the header as it was before they came.
#
# Two consumers are built here. The first is given the header of this
# build and calls each of the eight new members. The second is the consumer
# of t/60-abi.t, given the header that version 0.04 installed, which is
# kept as test data: it asks for the shorter table that header declares.

eval { alarm 900 };

require(File::Spec->catfile($FindBin::Bin, $_)) for qw(frames.pl stream-reference.pl);

sub in_path {
    my ($program) = @_;
    return 1 if File::Spec->file_name_is_absolute($program) && -e $program;
    my @suffix = ('', $^O eq 'MSWin32' ? split /;/, ($ENV{PATHEXT} || '.COM;.EXE;.BAT;.CMD') : ());
    for my $dir (File::Spec->path) {
        return 1 if grep { -f File::Spec->catfile($dir, "$program$_") } @suffix;
    }
    return 0;
}

my $why_not = !$Config{usedl}                             ? 'this perl loads no extension at run time'
            : !$Config{make} || !in_path($Config{make})   ? 'there is no ' . ($Config{make} || 'make') . ' to build one with'
            : !eval { require ExtUtils::Configure; 1 }    ? 'ExtUtils::Configure is not here'
            :                                               '';
plan skip_all => "no consumer is built: $why_not" if $why_not;

my $here = Cwd::abs_path($FindBin::Bin);

# A consumer built as one would be built: its files copied to a directory
# of its own, configured and made, and what was built put where perl looks.
sub built {
    my ($name, %files) = @_;
    my $build = $^O ne 'MSWin32' && $^O ne 'cygwin'
        && eval { File::Temp::tempdir('abi-build-XXXXXX', DIR => $here, CLEANUP => 1) }
        || File::Temp::tempdir(CLEANUP => 1);
    for my $file (sort keys %files) {
        if (ref $files{$file}) {
            open my $out, '>', File::Spec->catfile($build, $file) or die "cannot write $file: $!";
            print {$out} ${ $files{$file} };
            close $out or die;
        } else {
            File::Copy::copy($files{$file}, File::Spec->catfile($build, $file)) or die "cannot copy $file: $!";
        }
    }
    local %ENV = %ENV;
    delete @ENV{qw(MAKEFLAGS MFLAGS MAKELEVEL MAKEOVERRIDES)};
    $ENV{PERL5LIB} = join $Config{path_sep}, map { File::Spec->rel2abs($_) } grep { !ref && -d } @INC;
    $ENV{PERL_MM_USE_DEFAULT} = 1;
    my $back = Cwd::getcwd();
    chdir $build or die "cannot enter $build: $!";
    my $log = `"$^X" Makefile.PL 2>&1`;
    $log .= `"$Config{make}" 2>&1` if $? == 0;
    my $status = $?;
    chdir $back or die "cannot return to $back: $!";
    return ($status, $log, $build);
}

sub loaded {
    my ($name, $build) = @_;
    unshift @INC, File::Spec->catdir($build, 'blib', 'arch');
    require DynaLoader;
    return eval { DynaLoader::bootstrap_inherit($name, '0.01'); 1 };
}

my $dir = File::Temp::tempdir(CLEANUP => 1);
sub path { File::Spec->catfile($dir, @_) }
sub bytes_of { my ($file) = @_; open my $in, '<:raw', $file or die "cannot read $file: $!"; local $/; return scalar <$in> }
sub held { opendir my $d, $dir or die; return [ sort grep { !/^\.\.?$/ } readdir $d ] }

# ---- the eight members ---------------------------------------------------------

my ($status, $log, $build) = built('VidfrmMeta', map { $_ => File::Spec->catfile($here, 'abi-meta', $_) } 'Makefile.PL', 'VidfrmMeta.xs');
is($status, 0, 'a consumer of the members of metadata configures and builds against the header of this build') or do { diag($log); done_testing; exit };
unlike($log, qr/warning:/i, 'without a warning from the compiler') or diag($log) if $ENV{RELEASE_TESTING};
ok(loaded('VidfrmMeta', $build), 'and loads beside Video::Frames') or do { diag($@); done_testing; exit };

my ($version, $size, $declared, $item, $amended, $how, $has_first, $has_last) = VidfrmMeta::sizes();
is_deeply([ $version, $size, $declared ], [ 1, 8 + 25 * $Config{ptrsize}, 8 + 25 * $Config{ptrsize} ], 'the table is still version 1, and is its two numbers and twenty-five pointers');
is_deeply([ $amended, $how ], [ 16, 52 ], 'the two structures of these members with no pointer in them are the same size on every machine');
is($item, 12 + ($Config{ptrsize} == 8 ? 4 : 0) + 4 * $Config{ptrsize} + 16, "an item is $item bytes where a pointer is $Config{ptrsize}");
ok($has_first && $has_last, 'and the consumer finds the first and the last of them in the table it was given');
diag("an item is $item bytes, and the table $size, where a pointer is $Config{ptrsize}");
like((eval { Video::Frames::_abi_ptr(1, $size + $Config{ptrsize}); 1 } ? '' : $@), qr/\AVideo::Frames: a C interface table of \d+ bytes was asked for and this one is $size at /,
     'a consumer that asks for one member more than there are is refused in words, as one built for this header is by an older install');

my @frames = map { TestFrames::frame($_, 16, 16) } qw(discs bars noise-24 blend);
my @said = VidfrmMeta::given();

# Written with everything, and read back an item at a time.
{
    is_deeply([ (VidfrmMeta::write_tagged(path('t.mp4'), \@frames, 16, 16))[ 0, 1 ] ], [ 0, 0 ], 'from the consumer\'s C a video is written with one of every kind of metadata, and data on each frame');
    my ($code, $why, @items) = VidfrmMeta::read_tagged(path('t.mp4'));
    my $past = pop @items;
    is_deeply([ $code, $why ], [ 0, 0 ], 'and what it says is read back through the table');
    # A cover comes back as the kind of picture it is, and a time and a
    # chapter are where they were put.
    my @want = map { my $w = $_; $w =~ s/\A1\|0\|0\|cover/1|14|0|cover/; $w =~ s/\|(\d+)\|0\z/|$1|30/ if $w =~ /\A7\|/; $w } @said;
    is_deeply(\@items, \@want, 'each of its ' . scalar(@said) . ' items is the item it was given, in the order of a file');
    ok($past, 'and past the last, an item is refused and what was to be filled holds noughts');
    my $m = meta(path('t.mp4'));
    is_deeply([ @$m{qw(title season track language rotation xmp)}, $m->{keys}{'org.example.seed'}, [ map { $_->{title} } @{ $m->{chapters} } ] ],
              [ 'Tulip', 3, [ 3, 12 ], 'fra', 90, '<x/>', 'tulip', [ 'Opening', 'Later' ] ], 'Perl reads the same of the file the consumer wrote');
    my ($side, $count, @data) = VidfrmMeta::reader_side(path('t.mp4'));
    my $none = pop @data;
    is_deeply([ $side, $count ], [ 0, scalar @said ], 'through a reader the same number of items is read');
    my $own = StreamReference::own_id();
    is_deeply(\@data, [ map { $own . "frame $_" } 0 .. 3 ], 'and the data of each frame, behind this module\'s id');
    ok($none, 'a second unit of a frame that has one is none, and that is no failure');
    my $back = reader(path('t.mp4'));
    is_deeply([ map { $back->data($_) } 0 .. 3 ], [ map { "frame $_" } 0 .. 3 ], 'and Perl reads the same data');
    is($back->frame(2), Video::Frames::rgba(coded($frames[2], width => 16, height => 16)), 'the frames are as they are with no metadata');
}

# Amended through the table.
{
    my ($code, $why, $reason, $bytes) = VidfrmMeta::amend_it(path('t.mp4'), path('a.mp4'));
    is_deeply([ $code, $why, $reason, $bytes ], [ 0, 0, 0, -s path('a.mp4') ], 'the file is amended to another path, and the length of the new file is told');
    my $m = meta(path('a.mp4'));
    is_deeply([ $m->{title}, exists $m->{season} ? 1 : 0, $m->{keys}, $m->{language} ], [ 'Rose', 0, { 'org.example.seed' => 'tulip', 'org.example.amended' => 'yes' }, 'fra' ],
              'its title is set, its season is removed, a key is added, and the rest is kept');
    ($code, $why, $reason, $bytes) = VidfrmMeta::amend_it(path('t.mp4'), undef, 1);
    is_deeply([ $code, [ sort keys %{ meta(path('t.mp4')) } ] ], [ 0, [qw(keys title)] ], 'in its own place and cleared first, it has what was set and nothing more');
    is_deeply([ (VidfrmMeta::amend_it(path('a.mp4'), path('b.mp4'), 2))[0] ], [1], 'a flag that is not known is the mistake of the one who gave it');
    ($code, $why, $reason, $bytes) = VidfrmMeta::amend_it(path('a.mp4'), path('b.mp4'), 0, 8);
    ok($code == 0 && $reason == 0 && $bytes > 1.7e19, 'told back into a structure of eight bytes, the reason is written and what lies past it is as the caller left it');
    ($code, $why, $reason, $bytes) = VidfrmMeta::amend_it(path('a.mp4'), path('b.mp4'), 0, 3);
    is($code, 1, 'and a structure too short to hold its own size is refused');
    open my $out, '>', path('no.mp4') or die;
    print {$out} 'not an MP4';
    close $out;
    ($code, $why, $reason, $bytes) = VidfrmMeta::amend_it(path('no.mp4'), path('c.mp4'));
    is_deeply([ $code, $why, $reason, $bytes ], [ 3, 0, 1, 0 ], 'what is no MP4 is refused, and the reason is told');
    ($code, $why, $reason, $bytes) = VidfrmMeta::amend_it(path('nothing.mp4'), path('c.mp4'));
    is_deeply([ $code, $why == 0 ? 0 : 1 ], [ 4, 1 ], 'and a file that is not there could not be read, for the system\'s reason');
    is_deeply([ (VidfrmMeta::read_tagged(path('no.mp4')))[ 0 .. 2 ] ], [ 3, 0, 1 ], 'asked what it says, what is no MP4 is refused and no handle is given');
}

# A how as it was before, and a NULL in each place.
{
    is_deeply([ VidfrmMeta::old_how(path('o.mp4'), $frames[0]) ], [ 0, 0, 1 ], 'a how of the size it had before takes a frame, and has no room for data, whatever lies past its size');
    my ($tried, $were) = VidfrmMeta::nulls(path('n.mp4'), $frames[0]);
    is($tried, 18, 'eighteen places a pointer goes are handed a NULL in turn');
    is($were, $tried, 'and each is refused and not followed');
    is(Video::Frames::_allocator_live(), 0, 'with nothing left held');
}

# ---- a hash a person gave ---------------------------------------------------------

# Another extension is given a hash and hands it to the door, which gives
# it the items the table takes. What it then writes is what writer writes.
{
    my $cover = "\x89PNG\r\n\x1A\n one";
    my %said = (
        title => "Caf\x{E9}", artist => 'LNATION', season => 3, track => [ 3, 12 ], cover => [ $cover, "\xFF\xD8\xFF two" ],
        own => { 'com.apple.iTunes' => { SEED => 'tulip' } }, unknown => [ { code => "\xA9xyz", type => 1, value => '+51/' } ],
        keys => { 'org.example.seed' => 'tulip', 'org.example.raw' => { type => 0, value => "\0\1\xFF" } },
        made => 9_000_000_000, language => 'fra', track_name => 'Tulips', rotation => 90, xmp => '<x:xmpmeta/>',
        chapters => [ { frame => 0, title => 'Opening' }, { frame => 2, title => 'Return' } ],
    );
    my $video = Video::Frames::writer(path('perl.mp4'), width => 16, height => 16, frames => 4, meta => \%said);
    $video->frame($_) for @frames;
    $video->end;
    my ($code, $why, $bytes, $count) = VidfrmMeta::write_from(path('door.mp4'), \@frames, 16, 16, \%said);
    is_deeply([ $code, $why, $bytes ], [ 0, 0, -s path('perl.mp4') ], "a hash of every kind of metadata is $count items through the door, and the consumer writes a video with them");
    ok(bytes_of(path('door.mp4')) eq bytes_of(path('perl.mp4')), 'which is, byte for byte, the file writer writes from the same hash');
    is_deeply(meta(path('door.mp4')), meta(path('perl.mp4')), 'and says what that file says');

    $video = Video::Frames::writer(path('plain.mp4'), width => 16, height => 16, frames => 4);
    $video->frame($_) for @frames;
    $video->end;
    ($code, $why, $bytes, $count) = VidfrmMeta::write_from(path('none.mp4'), \@frames, 16, 16, {});
    is_deeply([ $code, $count ], [ 0, 0 ], 'an empty hash is no items');
    ok(bytes_of(path('none.mp4')) eq bytes_of(path('plain.mp4')), 'and the file written with them is the file of no metadata');

    my $list = Video::Frames::_abi_items('write', \%said, 4, 30, 1);
    is_deeply([ ref $list, length($list->[0]) / $item ], [ 'ARRAY', 17 ], 'the door gives a list whose first member is the structures, each the size of an item: seventeen for this hash');
    is(length(Video::Frames::_abi_items('write', {}, 4, 30, 1)->[0]), 0, 'and for an empty hash a first member of no bytes');
    my $mine = $cover;
    $list = Video::Frames::_abi_items('write', { cover => $mine, title => 'kept' }, 4, 30, 1);
    $mine = 'x' x 100_000;
    undef $mine;
    is_deeply([ sort @$list[ 1 .. $#$list ] ], [ sort $cover, 'kept' ], 'what the structures point at is the list\'s own: a scalar changed and let go by the caller is still what it was there');
    require Scalar::Util;
    Scalar::Util::weaken(my $weak = $list);
    undef $list;
    ok(!defined $weak, 'and the list let go is gone');

    my $refused = sub { my @with = @_; return '' if eval { Video::Frames::_abi_items(@with); 1 }; my $words = $@; $words =~ s/ at \S+ line \d+\.\n\z//; return $words };
    is($refused->('write', { title => [] }, 4, 30, 1), 'write: title is text, and a reference was given', 'a mistake is answered in the words writer has, with the caller\'s name before them');
    is($refused->('write', { nonsense => 1 }, 4, 30, 1), 'write: no metadata is called nonsense', 'a name that is no metadata');
    is($refused->('make', [], 4, 30, 1), 'make: meta is a hash', 'what is no hash, to a caller of another name');
    is($refused->('write', { chapters => [ { frame => 0, title => 'a' }, { frame => 4, title => 'b' } ] }, 4, 30, 1), 'write: chapters begin at frame 0 and rise, each below the 4 frames',
       'a chapter past the frames it was told of');
    like($refused->('write', {}, 0, 30, 1), qr/\Awrite: frames is a whole number from 1 to \d+\z/, 'no frames');
    like($refused->('write', {}, 4, 0, 1), qr/\Awrite: the rate's upper number is a whole number from 1 to \d+\z/, 'and no rate');
    is($refused->(undef, {}, 4, 30, 1), '_abi_items: the name of a function is bytes, and undef was given', 'a caller with no name is told so in the door\'s own');
}

# ---- a consumer of the header as it was -------------------------------------------

{
    my $old = File::Spec->catdir($here, 'data', 'abi-0.04');
    ok(-f File::Spec->catfile($old, 'vidfrm_abi.h'), 'the header that version 0.04 installed is kept') or do { done_testing; exit };
    my $makefile = <<"PL";
use ExtUtils::MakeMaker;
WriteMakefile(NAME => 'VidfrmConsumer', VERSION => '0.01', INC => '-I"$old"');
PL
    ($status, $log, $build) = built('VidfrmConsumer', 'Makefile.PL' => \$makefile, 'VidfrmConsumer.xs' => File::Spec->catfile($here, 'abi-consumer', 'VidfrmConsumer.xs'));
    is($status, 0, 'the consumer of t/60-abi.t builds against that header, unchanged') or do { diag($log); done_testing; exit };
    ok(loaded('VidfrmConsumer', $build), 'and loads beside this Video::Frames, asking for the table as that header says to') or do { diag($@); done_testing; exit };
    my @sizes = VidfrmConsumer::table();
    is_deeply([ @sizes[ 0, 1, 2, 4 ] ], [ 1, $size, 8 + 17 * $Config{ptrsize}, 32 ],
              'it asked for a table of seventeen members and a how of 32 bytes, and was given the table of twenty-five');
    ok(VidfrmConsumer::has_last(), 'in which it finds the last member it knows');
    my @wide = map { TestFrames::frame($_, 64, 48) } TestFrames::names();
    my @wrote = VidfrmConsumer::write_video(path('old.mp4'), \@wide, 64, 48, 60);
    is_deeply([ @wrote[ 0, 1, 3 ] ], [ 0, 0, scalar @wide ], 'it writes a video as it did');
    my ($code, $why, $width, $height, $upper, $lower, $count, @read) = VidfrmConsumer::read_video(path('old.mp4'));
    pop @read;
    my $wrong = 0;
    for my $n (0 .. $#wide) {
        my $want = coded($wide[$n], width => 64, height => 48, quality => 60);
        $wrong++ if ($read[$n] // '') ne $want->{y} . $want->{cb} . $want->{cr};
    }
    is_deeply([ $code, $width, $height, $count, $wrong ], [ 0, 64, 48, scalar(@wide), 0 ], 'and reads it back, every frame exactly coded() of what went in');
    is_deeply(meta(path('old.mp4')), {}, 'the file it wrote says nothing of itself, as a file of 0.04 does');
    my ($got_code, $got) = VidfrmConsumer::coded($wide[5], 64, 48, 60);
    my $want = coded($wide[5], width => 64, height => 48, quality => 60);
    is_deeply([ $got_code, $got ], [ 0, $want->{y} . $want->{cb} . $want->{cr} ], 'and coded through its shorter how is coded from Perl');
}

done_testing;
