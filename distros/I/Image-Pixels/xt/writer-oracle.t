#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use File::Spec ();
use File::Temp ();
use Image::Pixels ();

# What this module writes, read by programs that are no part of it.
#
# tools/writer-oracle.pl, which is kept beside the source and is not in the
# tarball, writes every drawn picture of the two lists in each of the five
# kinds and puts each file before every reader from outside that this
# machine has. Its own head says which reader is held to what. Here it is
# run, and each reading it makes is a test.
#
# A reader that is not installed is skipped, and the skip says which. On
# the day this was written pngcheck and gifsicle were on no machine it ran
# on: a PNG had ImageMagick, libpng's pngfix, zlib and Apple's reader
# instead, and a GIF had ImageMagick, giflib through gif2webp, and Apple's.
#
# Then the control. The tool is run again with its first picture spoiled,
# and every reading must find that one file wrong and no other. A reading
# that could not fail would pass the first run for ever.
#
# And the list of what encode writes, t/data/written/manifest.txt, which
# t/77-written.t holds every install to: the tool must write it again byte
# for byte, and it must say it was written by this version.

my $script = 'tools/writer-oracle.pl';
my $kept   = 't/data/written/manifest.txt';
plan skip_all => "$script is not here" unless -f $script;

sub slurp {
    my ($path) = @_;
    open my $in, '<:raw', $path or die "cannot read $path: $!";
    local $/;
    my $bytes = <$in>;
    close $in;
    return $bytes // '';
}

# What the tool prints, each line as its fields, after what it ended with.
# It is run with the module this test was run with, wherever that was found,
# and by no shell: a shell of the system's own drops what a run that watches
# memory puts in the environment, and the tool would then not load.
my @found = map { ('-I', $_) } grep { !ref } @INC;
sub oracle {
    my (@with) = @_;
    my $pid = open my $from, '-|';
    die "cannot run $script: $!" unless defined $pid;
    if (!$pid) {
        open STDERR, '>&', \*STDOUT or exit 127;
        exec { $^X } $^X, @found, $script, @with or exit 127;
    }
    local $/;
    my $said = <$from> // '';
    close $from;
    return ($? >> 8, map { [ split /\t/ ] } split /\n/, $said);
}

my @KINDS = qw(png bmp jpeg gif webp);

# Every reading there is, and the programs it cannot be made without.
my @readings = (
    [ png  => 'magick',   'magick' ],
    [ png  => 'zlib' ],
    [ png  => 'pngfix',   'pngfix' ],
    [ png  => 'pngcheck', 'pngcheck' ],
    [ bmp  => 'magick',   'magick' ],
    [ jpeg => 'djpeg',    'djpeg' ],
    [ jpeg => 'cjpeg',    'cjpeg' ],
    [ gif  => 'magick',   'magick' ],
    [ gif  => 'gif2webp', 'gif2webp', 'dwebp' ],
    [ gif  => 'gifsicle', 'gifsicle' ],
    [ webp => 'dwebp',    'dwebp' ],
    [ webp => 'webpinfo', 'webpinfo' ],
    (map { [ $_ => 'sips', 'sips' ] } @KINDS),
    (map { [ $_ => 'sips+zlib', 'sips' ] } qw(png bmp gif webp)),
);

# ---- every picture, every kind, every reader that is here -------------------------

my ($ended, @lines) = oracle();
my %tool  = map { $_->[1] => $_->[2] // '' } grep { $_->[0] eq 'tool' } @lines;
my @read  = grep { $_->[0] eq 'read' } @lines;
my @wrong = grep { $_->[0] eq 'wrong' } @lines;
ok(scalar(@read), 'the tool runs and makes its readings') or BAIL_OUT(join "\n", 'it said:', map { join ' ', @$_ } @lines);
note(join ', ', map { "$_ $tool{$_}" } grep { $tool{$_} ne 'not here' } sort keys %tool);
note($_->[1]) for grep { $_->[0] eq 'note' } @lines;

my %made;
for my $reading (@read) {
    my (undef, $kind, $reader, $tried, $right, $held) = @$reading;
    $made{"$kind $reader"} = $reading;
    is($right, $tried, "$kind, by $reader: $tried files, and each is read as $held")
        or diag(map { "$_->[3]: $_->[4]\n" } grep { $_->[1] eq $kind && $_->[2] eq $reader } @wrong);
    cmp_ok($tried, '>=', 380, 'which is every drawn picture of the two lists') if $kind eq 'png' && $reader eq 'zlib';
}

# A reading whose programs are here must have been made. One whose program
# is not here is skipped, and the skip says which program that is.
for my $reading (@readings) {
    my ($kind, $reader, @needs) = @$reading;
  SKIP: {
        my @absent = grep { ($tool{$_} // 'not here') eq 'not here' } @needs;
        skip "@absent is not here, so no $kind is put before $reader", 1 if @absent;
        skip 'the cjpeg that is here does not say it is libjpeg-turbo, whose bytes the JPEG writer aims at', 1
            if $reader eq 'cjpeg' && $tool{cjpeg} !~ /\Alibjpeg-turbo/;
        ok($made{"$kind $reader"}, "$reader is here, and every $kind was put before it");
    }
}
is($ended, 0, 'the tool found nothing wrong, and ends saying so');

# ---- the control --------------------------------------------------------------------

{
    my ($spoiled_ended, @spoiled) = oracle('--spoiled');
    my @readings_made = grep { $_->[0] eq 'read' } @spoiled;
    my @unseen = map { "$_->[1] by $_->[2]: $_->[4] of $_->[3] right" } grep { $_->[4] != $_->[3] - 1 } @readings_made;
    is(scalar @readings_made, scalar @read, 'with its first picture spoiled the tool makes the same readings');
    is_deeply(\@unseen, [], 'and every one of them finds one file wrong and no more');
    my %named = map { $_->[3] => 1 } grep { $_->[0] eq 'wrong' } @spoiled;
    is(scalar(keys %named), 1, 'which is the same picture each time: ' . join ' ', sort keys %named);
    is($spoiled_ended, 1, 'and the tool ends with 1');
}

# ---- the list of what encode writes ---------------------------------------------------

SKIP: {
    skip "$kept is not here yet", 3 unless -f $kept;
    my $made_in = File::Temp::tempdir(CLEANUP => 1);
    my ($written_ended) = oracle('--written', $made_in);
    is($written_ended, 0, 'the tool writes the list of what encode writes');
    my $again = -f "$made_in/manifest.txt" ? slurp("$made_in/manifest.txt") : '';
    is($again, slurp($kept), 'and it is the list that ships, byte for byte');
    like(slurp($kept), qr/ with Image::Pixels \Q$Image::Pixels::VERSION\E\. /, "which says it was written by version $Image::Pixels::VERSION, the one that is here");
}

done_testing;
