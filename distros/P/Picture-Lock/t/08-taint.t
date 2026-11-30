#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use Config;
use File::Spec;
use File::Temp ();
use Picture::Lock;

# A program run under -T marks what came from outside it, and a web
# application run that way hands this module little else: the picture that
# was sent, the clicks, the stored string out of its table. Before perl 5.18
# a marked scalar shows only the private flags of what it holds. A door that
# read the public ones took a marked byte string for one that had been
# changed under it, and a marked stored password for no stored password at
# all, so that nobody could log in. The mark is only made by a perl started
# with -T, so the calls are made in one, and its answers are held to the
# ones made here.

plan skip_all => 'this perl was built with no taint mode'
    if exists $Config{taint_support} && !$Config{taint_support};

my @perl = ($^X, '-T', map { '-I' . File::Spec->rel2abs($_) } grep { !ref && -d } @INC);
my $dir  = File::Temp::tempdir(CLEANUP => 1);
my $null = File::Spec->devnull;

my $png    = "\x89PNG\r\n\x1a\n" . pack('N a4 N N', 13, 'IHDR', 1920, 1080) . 'and the rest';
my @clicks = ([ 412, 96 ], [ 1310, 540 ], [ 88, 901 ], [ 960, 333 ], [ 1702, 77 ]);
my $data   = 'the data ' x 40;
my $holds  = Picture::Lock::_container_supported() && $^O ne 'MSWin32';

sub written {
    my ($path, $bytes) = @_;
    open my $out, '>:raw', $path or die "cannot write $path: $!";
    print {$out} $bytes;
    close $out or die "cannot write $path: $!";
    return $path;
}

written("$dir/harbour.png", $png);
mkdir "$dir/in" or die "cannot make $dir/in: $!";
written("$dir/in/note", "kept\n");

written("$dir/marked.pl", <<'SCRIPT');
use strict;
use warnings;
use Scalar::Util ();
use overload ();
use Picture::Lock;
$| = 1;
{
    no warnings 'once';
    $Picture::Lock::MEMORY          = 8192;
    $Picture::Lock::PASSES          = 1;
    $Picture::Lock::PASSWORD_MEMORY = 1024;
    $Picture::Lock::PASSWORD_PASSES = 1;
}

# Nothing at all, and marked: the name this perl was started by came from
# outside, and so does any part of it. So did the directory it was told of.
my ($dir)   = @ARGV;
my $outside = substr($^X, 0, 0);
my $png     = "\x89PNG\r\n\x1a\n" . pack('N a4 N N', 13, 'IHDR', 1920, 1080) . 'and the rest' . $outside;
my $text    = '412,96 1310,540 88,901 960,333 1702,77' . $outside;
my $wrong   = '900,900 1310,540 88,901 960,333 1702,77' . $outside;
my @pairs   = map { [ map { 0 + ($_ . $outside) } @$_ ] } [ 412, 96 ], [ 1310, 540 ], [ 88, 901 ], [ 960, 333 ], [ 1702, 77 ];
my $radius  = 0 + ('13' . $outside);
my $data    = ('the data ' x 40) . $outside;

# Two that carry something else of perl's beside the mark, hung on in each
# order: these are copied as any scalar that is fetched is.
my $marked_last = 'the data ' x 40;
pos($marked_last) = 2;
$marked_last .= $outside;
my $marked_first = ('the data ' x 40) . $outside;
pos($marked_first) = 2;

# Two that have to be copied before they can be read as bytes: marked text
# held in its longer form, and an object that gives marked text when it is
# asked for its own. The copy is marked as its source was.
my $longer = ("caf\xe9 " x 40) . $outside;
utf8::upgrade($longer);
overload::OVERLOAD('Marked::Text', '""' => sub { $_[0]{text} }, fallback => 1);
my $object = bless { text => ('the data ' x 40) . $outside }, 'Marked::Text';

sub marks { return join ' ', map { Scalar::Util::tainted($_) ? 1 : 0 } @_ }

print 'marked: ', marks($png, $text, $pairs[0][0], $radius, $data, $dir, $marked_last, $marked_first), "\n";
print unpack('H*', Picture::Lock::compress($_)), "\n" for $data, $marked_last, $marked_first, $longer, $object;

my %read = Picture::Lock::picture(image => "$dir/harbour.png");
print "picture: $read{format} $read{width} $read{height}\n";

my $stored = Picture::Lock::generate_password(image_bytes => $png, clicks => \@pairs, radius => $radius);
print "stored: $stored\n";
my $kept = $stored . $outside;
print 'validates: ', join(' ', map { Picture::Lock::validate_password($kept, image_bytes => $png, clicks => $_) ? 1 : 0 } $text, \@pairs, $wrong), "\n";
print 'needs a rehash: ', (Picture::Lock::needs_rehash($kept) ? 1 : 0), "\n";

my $locked = Picture::Lock->lock(data => $data, image_bytes => $png, clicks => \@pairs) . $outside;
print 'bytes: ', unpack('H*', Picture::Lock->unlock(locked => $locked, image_bytes => $png, clicks => $text)), "\n";

if (Picture::Lock::_container_supported() && $^O ne 'MSWin32') {
    Picture::Lock->lock(directory => "$dir/in", to => "$dir/in.plock", image => "$dir/harbour.png", clicks => \@pairs);
    Picture::Lock->unlock(from => "$dir/in.plock", to => "$dir/out", image => "$dir/harbour.png", clicks => $text);
    open my $note, '<', "$dir/out/note" or die "cannot read $dir/out/note: $!";
    print 'directory: ', scalar <$note>;
} else {
    print "directory: not here\n";
}
print 'still marked: ', marks($png, $text, $pairs[0][0], $radius, $data, $dir, $kept, $locked, $longer, "$object"), "\n";
SCRIPT

# The child is started with no shell between, and what it says and what it
# complains of go to a file each. Its three streams are this test's own for
# as long as it runs, which needs nothing that perl 5.10 does not have.
open my $in_was,  '<&', \*STDIN  or die "cannot keep standard input: $!";
open my $out_was, '>&', \*STDOUT or die "cannot keep standard output: $!";
open my $err_was, '>&', \*STDERR or die "cannot keep standard error: $!";
open STDIN,  '<', $null             or die "cannot read $null: $!";
open STDOUT, '>', "$dir/said"       or die "cannot write $dir/said: $!";
open STDERR, '>', "$dir/complained" or die "cannot write $dir/complained: $!";
my $ran  = system { $perl[0] } @perl, "$dir/marked.pl", $dir;
my $wait = $?;
my $why  = $!;
open STDIN,  '<&', $in_was  or die "cannot give standard input back: $!";
open STDOUT, '>&', $out_was or die "cannot give standard output back: $!";
open STDERR, '>&', $err_was or die "cannot give standard error back: $!";
close $_ for $in_was, $out_was, $err_was;
my $status = $ran == -1 ? "not started: $why" : $wait & 127 ? 'signal ' . ($wait & 127) : $wait >> 8;
my (@said, @complained);
for my $pair ([ said => \@said ], [ complained => \@complained ]) {
    open my $read, '<', "$dir/$pair->[0]" or die "cannot read $dir/$pair->[0]: $!";
    @{ $pair->[1] } = map { (my $line = $_) =~ s/\s+\z//; $line } <$read>;
    close $read;
}
$said[$_] //= '' for 0 .. 13;

is("$status|@complained", '0|', 'a perl started with -T makes every call and complains of nothing') or diag join "\n", @said;
is($said[0], 'marked: 1 1 1 1 1 1 1 1', 'and every argument it gives them is marked as from outside');

my $packed = unpack('H*', Picture::Lock::compress($data));
is($said[1], $packed, 'marked bytes are read as the bytes they are');
is($said[2], $packed, 'so is a scalar that was marked after something else was hung on it');
is($said[3], $packed, 'and one that was marked before');
is($said[4], unpack('H*', Picture::Lock::compress("caf\xe9 " x 40)), 'marked text held in its longer form is read as the bytes it is');
is($said[5], $packed, 'and so is the marked text an object gives for itself');
is($said[6], 'picture: png 1920 1080', 'a picture at a marked path is read');

my ($stored) = $said[7] =~ /\Astored: (\S+)\z/;
ok(defined $stored && Picture::Lock::validate_password($stored, image_bytes => $png, clicks => \@clicks),
    'a marked picture, marked clicks and a marked radius make a stored string that validates here');
is($said[8], 'validates: 1 1 0', 'a marked stored string validates there for the clicks as marked text and as marked numbers, and not for others');
is($said[9], 'needs a rehash: 0', 'and is read for what it asks');
is($said[10], 'bytes: ' . unpack('H*', $data), 'marked bytes are locked, and the marked locked bytes unlock to them');
is($said[11], $holds ? 'directory: kept' : 'directory: not here',
    $holds ? 'a directory at a marked path is locked to a marked path and unlocked to another' : 'this build locks no directory');
is($said[12], 'still marked: 1 1 1 1 1 1 1 1 1 1', 'none of them has lost its mark by being read');

done_testing;
