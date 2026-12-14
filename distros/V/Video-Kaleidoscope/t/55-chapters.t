#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use File::Spec ();
use File::Temp ();
use Video::Frames qw(meta);
use Video::Kaleidoscope qw(kaleidoscope);

# Chapters: asked for, a video has one for each seed of a chain or each
# realm of a zoom, at the frame that seed or realm begins at.

eval { alarm 300 };

my $dir = File::Temp::tempdir(CLEANUP => 1);
sub path { File::Spec->catfile($dir, @_) }
sub bytes_of { my ($file) = @_; open my $in, '<:raw', $file or die "cannot read $file: $!"; local $/; return scalar <$in> }
sub said { my ($code) = @_; return '' if eval { $code->(); 1 }; my $words = $@; $words =~ s/ at \S+ line \d+\.\n\z//; return $words }
sub chapters_of { my ($file) = @_; return [ map { [ @$_{qw(frame title)} ] } @{ meta($file)->{chapters} // [] } ] }
sub begins { my ($k) = @_; return map { $_->{begins} } @{ $k->about->{parts} } }

my @colours = ('#ff0044', '#ffd400', '#0b3d91');
my %small = (colours => \@colours, size => 32, seconds => 1);

# A chain.
{
    my $k = kaleidoscope(%small, seeds => [ 'tulip', [ 'amber', 2 ], "caf\xC3\xA9" ], blend => 0);
    my @at = begins($k);
    is_deeply(\@at, [ 0, 30, 90 ], 'a chain of three seeds, each beginning where the one before it ends');
    $k->write(path('chain.mp4'), chapters => 1);
    is_deeply(chapters_of(path('chain.mp4')), [ [ 0, 'tulip' ], [ 30, 'amber' ], [ 90, "caf\x{E9}" ] ], 'has a chapter for each at the frame it begins, with the seed as its title');
    is_deeply([ sort keys %{ meta(path('chain.mp4')) } ], ['chapters'], 'and says nothing else of itself');
    $k->write(path('titled.mp4'), chapters => [ 'Opening', "Entr\x{E9}e", 'Return' ]);
    is_deeply(chapters_of(path('titled.mp4')), [ [ 0, 'Opening' ], [ 30, "Entr\x{E9}e" ], [ 90, 'Return' ] ], 'a list in place of a true value gives the titles');
    $k->write(path('again.mp4'), chapters => 'yes');
    ok(bytes_of(path('again.mp4')) eq bytes_of(path('chain.mp4')), 'written twice with its chapters, it is the same bytes');
    $k->write(path('plain.mp4'));
    $k->write(path('no.mp4'), chapters => 0);
    ok(bytes_of(path('no.mp4')) eq bytes_of(path('plain.mp4')), 'chapters that are not asked for are not written');

    my $blended = kaleidoscope(%small, seeds => [ 'tulip', 'amber', 'glass' ], seconds => 2, blend => 1);
    @at = begins($blended);
    $blended->write(path('blended.mp4'), chapters => 1);
    is_deeply([ map { $_->[0] } @{ chapters_of(path('blended.mp4')) } ], \@at, "where each seed blends into the next, a chapter begins where its seed begins to come in: frames @at");
    cmp_ok($at[1], '>', 0, 'which is after the first');
}

# Titles that a seed cannot be.
{
    my $long = 'a' x 256;
    my $k = kaleidoscope(%small, seeds => [ $long, "gl\xFFass", 'a' x 255, '', "nought\0inside", "\xC3\xA9", "\xE0\x80\x80", "\xED\xA0\x80", "\xF0\x8F\xBF\xBF", "\xF4\x90\x80\x80",
                                            "\xE2\x82", "\xE2\x82\xAC", "\xF0\x9F\x8C\xB7", "\xF0\x9F\x8C", "\xC1\xBF", "\xF5\x80\x80\x80", "\xE2\x28\xA1", "\xF0\x9F\x28\xB7", "\xF0\x9F\x8C\x28" ], blend => 0);
    $k->write(path('seeds.mp4'), chapters => 1);
    is_deeply([ map { $_->[1] } @{ chapters_of(path('seeds.mp4')) } ],
              [ 'Seed 1', 'Seed 2', 'a' x 255, 'Seed 4', 'Seed 5', "\x{E9}", 'Seed 7', 'Seed 8', 'Seed 9', 'Seed 10', 'Seed 11', "\x{20AC}", "\x{1F337}", 'Seed 14', 'Seed 15', 'Seed 16', 'Seed 17',
                'Seed 18', 'Seed 19' ],
              'a seed is the title where it is text of 1 to 255 bytes, and its number in the chain where it is longer, empty, or no text of Unicode');
}

# A zoom, and one seed.
{
    my $zoom = kaleidoscope(%small, seed => 'tulip', zoom => 1, realms => 4, ratio => 2);
    my @at = begins($zoom);
    $zoom->write(path('zoom.mp4'), chapters => 1);
    is_deeply(chapters_of(path('zoom.mp4')), [ map { [ $at[$_], 'Realm ' . ($_ + 1) ] } 0 .. 3 ], 'a zoom made from one seed has a chapter for each realm, named by its number');
    my $realms = kaleidoscope(%small, seeds => [ 'tulip', 'amber' ], zoom => 1);
    @at = begins($realms);
    $realms->write(path('realms.mp4'), chapters => 1);
    is_deeply(chapters_of(path('realms.mp4')), [ [ $at[0], 'tulip' ], [ $at[1], 'amber' ] ], 'and one whose realms are seeds has them as its titles');
    my $one = kaleidoscope(%small, seed => 'tulip');
    $one->write(path('one.mp4'), chapters => 1);
    is_deeply(chapters_of(path('one.mp4')), [ [ 0, 'tulip' ] ], 'a kaleidoscope of one seed has one chapter, at its first frame');
    $one->write(path('named.mp4'), chapters => ['All of it'], recipe => 1, meta => { title => 'Tulip' });
    my $read = meta(path('named.mp4'));
    is_deeply([ $read->{title}, $read->{keys}{'kaleidoscope.seed'}, chapters_of(path('named.mp4')) ], [ 'Tulip', 'tulip', [ [ 0, 'All of it' ] ] ], 'chapters, the recipe and a hash are all three written together');
}

# What is refused.
{
    my $k = kaleidoscope(%small, seeds => [ 'tulip', 'amber' ], blend => 0);
    like(said(sub { $k->write(path('x.mp4'), chapters => ['one'] ) }), qr/\Awrite: 1 titles were given for 2 chapters\z/, 'fewer titles than chapters');
    like(said(sub { $k->write(path('x.mp4'), chapters => [ 'a', 'b', 'c' ] ) }), qr/\Awrite: 3 titles were given for 2 chapters\z/, 'and more');
    like(said(sub { $k->write(path('x.mp4'), chapters => [] ) }), qr/\Awrite: 0 titles were given for 2 chapters\z/, 'and none');
    like(said(sub { $k->write(path('x.mp4'), chapters => { 1 => 'a' } ) }), qr/\Awrite: chapters are a true value or a list of titles\z/, 'chapters that are a hash');
    like(said(sub { $k->write(path('x.mp4'), chapters => sub { 1 } ) }), qr/\Awrite: chapters are a true value or a list of titles\z/, 'or code');
    like(said(sub { $k->write(path('x.mp4'), chapters => 1, meta => { chapters => [ { frame => 0, title => 'mine' } ] } ) }),
         qr/\Awrite: chapters are given in meta or made here, and both were asked for\z/, 'chapters asked for and chapters given');
    like(said(sub { $k->write(path('x.mp4'), chapters => [ 'a', [] ] ) }), qr/\Awrite: a chapter's title is text/, 'a title that is no text is refused in Video::Frames\' words');
    like(said(sub { $k->write(path('x.mp4'), chapters => [ 'a', 'b' x 256 ] ) }), qr/\Awrite: a chapter's title is text of at most 255 bytes\z/, 'and so is one that is too long');
    ok(!-e path('x.mp4'), 'and nothing is at the path of any of them');
    $k->write(path('theirs.mp4'), chapters => 0, meta => { chapters => [ { frame => 0, title => 'mine' } ] });
    is_deeply(chapters_of(path('theirs.mp4')), [ [ 0, 'mine' ] ], 'chapters given in the hash alone are written as they are given');
    $k->write(path('undef.mp4'), chapters => 1, meta => { chapters => undef });
    is_deeply(chapters_of(path('undef.mp4')), [ [ 0, 'tulip' ], [ 30, 'amber' ] ], 'and chapters that are undef in the hash are chapters not given there');
}

done_testing;
