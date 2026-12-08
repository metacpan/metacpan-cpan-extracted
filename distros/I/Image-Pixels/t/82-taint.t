#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use Config;
use File::Spec;
use File::Temp ();
use Image::Pixels qw(decode decode_file encode metadata exif exif_turned);

# A program run under -T marks what came from outside it. A scalar that
# carries that mark and nothing else is read where it stands, without the
# copy that a scalar whose value is fetched is given: a copy of every input
# would double them all, and a picture is a large input. The mark is only
# made by a perl started with -T, so the calls are made in one, and its
# answers are held to the ones made here.
#
# Before perl 5.18 a marked scalar does not say in its flags what it holds,
# and is copied with the mark taken off the copy. A perl that old run under
# -T refused every marked argument until that was done, so this file is the
# test of it on such a perl as well.

plan skip_all => 'this perl was built with no taint mode'
    if exists $Config{taint_support} && !$Config{taint_support};

my @perl = ($^X, '-T', map { '-I' . File::Spec->rel2abs($_) } grep { !ref && -d } @INC);
my $dir  = File::Temp::tempdir(CLEANUP => 1);
my $null = File::Spec->devnull;
my $png  = File::Spec->rel2abs('t/data/smoke/smoke.png');
my $all  = File::Spec->rel2abs('t/data/meta/png-all.png');

open my $script, '>', "$dir/marked.pl" or die "cannot write $dir/marked.pl: $!";
print {$script} <<'SCRIPT';
use strict;
use warnings;
use Scalar::Util ();
use overload ();
use Image::Pixels;
$| = 1;

my $at = shift;
open my $in, '<:raw', $at or die "cannot read $at: $!";
my $read = do { local $/; <$in> };
close $in;

# Nothing at all, and marked: the name this perl was started by came from
# outside, and so does any part of it. What is read from a file is marked
# already.
my $outside = substr($^X, 0, 0);
my $bytes   = $read;
my $path    = $at . $outside;
my $most    = 0 + ('1000' . $outside);
my $few     = 0 + ('3' . $outside);

# Two that carry something else of perl's beside the mark, hung on in each
# order: these are copied as any scalar that is fetched is.
my $marked_last = "$read";
pos($marked_last) = 2;
$marked_last .= $outside;
my $marked_first = $read . $outside;
pos($marked_first) = 2;

# Two that have to be copied before they can be read as bytes: marked bytes
# held in their longer form, and an object that gives marked bytes when it
# is asked for its text. The copy is marked as its source was, until the
# mark is taken off it.
my $longer = $read . $outside;
utf8::upgrade($longer);
overload::OVERLOAD('Marked::Text', '""' => sub { $_[0]{text} }, fallback => 1);
my $object = bless { text => $read . $outside }, 'Marked::Text';

my $shown = sub { my ($p) = @_; return $p ? "$p->{format} $p->{width} by $p->{height} " . unpack('H*', $p->{rgba}) : 'refused' };
my $tried = sub { my ($code) = @_; my $got = eval { $code->() }; return $got if defined $got; (my $why = "died: $@") =~ s/\s+\z//; return $why };

print 'marked: ', join(' ', map { Scalar::Util::tainted($_) ? 1 : 0 } $bytes, $path, $most, $few, $marked_last, $marked_first, $longer, "$object"), "\n";
print $tried->(sub { $shown->(Image::Pixels::decode($bytes)) }), "\n";
print $tried->(sub { $shown->(Image::Pixels::decode_file($path)) }), "\n";
print $tried->(sub { $shown->(Image::Pixels::decode($bytes, most => $most)) }), "\n";
print $tried->(sub { $shown->(Image::Pixels::decode($bytes, most => $few)) }), "\n";
print $tried->(sub { $shown->(Image::Pixels::decode($marked_last)) }), "\n";
print $tried->(sub { $shown->(Image::Pixels::decode($marked_first)) }), "\n";
print $tried->(sub { $shown->(Image::Pixels::decode($longer)) }), "\n";
print $tried->(sub { $shown->(Image::Pixels::decode($object)) }), "\n";

# A picture whose every part is marked, written as each kind in turn, and
# the kind named by a marked name.
my $picture = Image::Pixels::decode($bytes);
my %marked  = (width => $picture->{width} + length($outside), height => $picture->{height} + length($outside), rgba => $picture->{rgba} . $outside);
print 'a marked picture: ', join(' ', map { Scalar::Util::tainted($_) ? 1 : 0 } @marked{qw(width height rgba)}), "\n";
for my $kind (qw(png bmp jpeg gif webp)) {
    print $tried->(sub { unpack 'H*', Image::Pixels::encode(\%marked, format => $kind . $outside) }), "\n";
}
print 'still marked: ', join(' ', map { Scalar::Util::tainted($_) ? 1 : 0 } $bytes, $path, $most, $few, $marked_last, $marked_first, $longer, "$object", @marked{qw(width height rgba)}), "\n";

# What a file says beside its pixels, read from marked bytes and from a file
# at a marked path. Then each thing it says, marked, asked about and written.
my $beside = shift;
open $in, '<:raw', $beside or die "cannot read $beside: $!";
my $speaks = do { local $/; <$in> };
close $in;
my $flat;
$flat = sub {
    my ($thing) = @_;
    return 'undef' unless defined $thing;
    return '[' . join(',', map { $flat->($_) } @$thing) . ']' if ref $thing eq 'ARRAY';
    return '{' . join(',', map { "$_=" . $flat->($thing->{$_}) } sort keys %$thing) . '}' if ref $thing eq 'HASH';
    return unpack 'H*', $thing;
};
print $tried->(sub { $flat->(Image::Pixels::metadata($speaks)) }), "\n";
print $tried->(sub { $flat->(Image::Pixels::metadata_file($beside . $outside)) }), "\n";
my $found = Image::Pixels::metadata($speaks);
my %said  = (exif => $found->{exif} . $outside, icc => $found->{icc} . $outside, xmp => $found->{xmp} . $outside,
             text => [ { keyword => 'Comment' . $outside, text => 'said by a marked hand' . $outside, language => 'en' . $outside } ]);
print 'marked things said: ', join(' ', map { Scalar::Util::tainted($_) ? 1 : 0 } @said{qw(exif icc xmp)}, @{ $said{text}[0] }{qw(keyword text language)}), "\n";
print $tried->(sub { $flat->(Image::Pixels::exif($said{exif})) }), "\n";
print $tried->(sub { unpack 'H*', Image::Pixels::exif_turned($said{exif}, 0 + ('3' . $outside)) }), "\n";
print $tried->(sub { unpack 'H*', Image::Pixels::encode(\%marked, format => 'png', meta => \%said) }), "\n";
print $tried->(sub { unpack 'H*', Image::Pixels::encode({ %marked, meta => \%said }, format => 'jpeg' . $outside) }), "\n";
print 'things still marked: ', join(' ', map { Scalar::Util::tainted($_) ? 1 : 0 } @said{qw(exif icc xmp)}, @{ $said{text}[0] }{qw(keyword text language)}), "\n";
SCRIPT
close $script or die "cannot write $dir/marked.pl: $!";

# The child is started with no shell between, and what it says and what it
# complains of go to a file each. Its three streams are this test's own for
# as long as it runs, which needs nothing that perl 5.10 does not have.
open my $kept_in,  '<&', \*STDIN  or die "cannot keep STDIN: $!";
open my $kept_out, '>&', \*STDOUT or die "cannot keep STDOUT: $!";
open my $kept_err, '>&', \*STDERR or die "cannot keep STDERR: $!";
open STDIN,  '<', $null             or die "cannot read $null: $!";
open STDOUT, '>', "$dir/said"       or die "cannot write $dir/said: $!";
open STDERR, '>', "$dir/complained" or die "cannot write $dir/complained: $!";
my $ran = system { $perl[0] } @perl, "$dir/marked.pl", $png, $all;
my $status = $ran == -1 ? "not started: $!" : $? & 127 ? 'signal ' . ($? & 127) : $? >> 8;
open STDIN,  '<&', $kept_in  or die "cannot put STDIN back: $!";
open STDOUT, '>&', $kept_out or die "cannot put STDOUT back: $!";
open STDERR, '>&', $kept_err or die "cannot put STDERR back: $!";
close $_ for $kept_in, $kept_out, $kept_err;
my (@said, @complained);
for my $pair ([ said => \@said ], [ complained => \@complained ]) {
    open my $read, '<', "$dir/$pair->[0]" or die "cannot read $dir/$pair->[0]: $!";
    @{ $pair->[1] } = map { (my $line = $_) =~ s/\s+\z//; $line } <$read>;
    close $read;
}

my $read = do { open my $in, '<:raw', $png or die "cannot read $png: $!"; local $/; <$in> };
my $here = decode($read) or die 'the small picture is not drawn';
my $want = "$here->{format} $here->{width} by $here->{height} " . unpack 'H*', $here->{rgba};

is($status, 0, 'a perl started with -T makes the calls') or diag join "\n", @said, @complained;
is_deeply(\@complained, [], 'and has nothing to complain of');
is($said[0], 'marked: 1 1 1 1 1 1 1 1', 'every argument it gives them is marked as from outside');
is($said[1], $want, 'marked bytes are drawn as the picture that unmarked ones are');
is($said[2], $want, 'a file at a marked path is read and drawn');
is($said[3], $want, 'a marked number of pixels is the number');
like($said[4] // '', qr/\Adied: more pixels than were allowed/, 'and a marked number that is too few is too few');
is($said[5], $want, 'bytes that were marked after something else was hung on them are read as they are');
is($said[6], $want, 'and so are bytes that were marked before');
is($said[7], $want, 'marked bytes held in their longer form are read as the bytes they are');
is($said[8], $want, 'and so are the marked bytes an object gives for itself');
is($said[9], 'a marked picture: 1 1 1', 'a picture whose width, height and pixels are each marked');
for my $n (0 .. 4) {
    my $kind = (qw(png bmp jpeg gif webp))[$n];
    is($said[ 10 + $n ], unpack('H*', encode($here, format => $kind)), "is written as a $kind, named by a marked name, in the bytes an unmarked one is");
}
is($said[15], 'still marked: 1 1 1 1 1 1 1 1 1 1 1', 'and none of them has lost its mark by being read');

# What a file says beside its pixels, and each thing it says.
sub flat {
    my ($thing) = @_;
    return 'undef' unless defined $thing;
    return '[' . join(',', map { flat($_) } @$thing) . ']' if ref $thing eq 'ARRAY';
    return '{' . join(',', map { "$_=" . flat($thing->{$_}) } sort keys %$thing) . '}' if ref $thing eq 'HASH';
    return unpack 'H*', $thing;
}
my $speaks = do { open my $in, '<:raw', $all or die "cannot read $all: $!"; local $/; <$in> };
my $found  = metadata($speaks) or die 'the picture that says all four is not read';
my %things = (%$found, text => [ { keyword => 'Comment', text => 'said by a marked hand', language => 'en' } ]);
is($said[16], flat($found), 'what marked bytes say beside their pixels is read as it is from unmarked ones');
is($said[17], flat($found), 'and from a file at a marked path');
is($said[18], 'marked things said: 1 1 1 1 1 1', 'an Exif block, a profile, a packet and a piece of text, each of them marked');
is($said[19], flat(exif($found->{exif})), 'a marked Exif block is asked about as an unmarked one is');
is($said[20], unpack('H*', exif_turned($found->{exif}, 3)), 'and is turned, by a marked number, as an unmarked one is');
is($said[21], unpack('H*', encode($here, format => 'png', meta => \%things)), 'marked things, named, are written with marked pixels in the bytes unmarked ones are');
is($said[22], unpack('H*', encode({ %$here, meta => \%things }, format => 'jpeg')), 'and so they are riding along in the picture');
is($said[23], 'things still marked: 1 1 1 1 1 1', 'and none of them has lost its mark by being read');

done_testing;
