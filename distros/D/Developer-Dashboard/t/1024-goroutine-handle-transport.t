use strict;
use warnings;

# t/1024-goroutine-handle-transport.t
#
# The handle cargo path: a handle sent through a channel must
# arrive as the same open stream, in its true access mode,
# with its position synchronised. The sender derives the mode
# hint the registry token carries; the F_GETFL fault (the
# pack dying on Windows at the flag read, because the
# platform's Fcntl does not define that constant) is what
# these pins exist to hold shut. Each shape runs as a
# subprocess under a bound, so a death or a hang in the child
# fails as assertions here and never kills or wedges this
# file. t/1019 pins the channel-level type contract; these
# pins isolate the sender pack path so no earlier death on a
# shared leg can mask this fault again.

use Test::More;
use Config ();
plan skip_all => 'this perl is built without interpreter threads'
  if !$Config::Config{useithreads};
use File::Spec;
use File::Temp ();
use Capture::Tiny qw(capture);

my $timeout_bin = _find_command( qw(timeout gtimeout) );
plan skip_all => 'no GNU timeout binary on PATH to bound the pin children'
    if !$timeout_bin;

my $root = File::Spec->rel2abs( File::Spec->catdir( File::Spec->curdir ) );
if ( !-f File::Spec->catfile( $root, 'lib', 'Developer', 'Dashboard', 'GoRoutine.pm' ) ) {
    my @parts = File::Spec->splitdir($root);
    pop @parts while @parts && $parts[-1] ne 't';
    pop @parts;
    $root = File::Spec->catdir(@parts);
}
my $blib_lib  = File::Spec->catdir( $root, 'blib', 'lib' );
my $blib_arch = File::Spec->catdir( $root, 'blib', 'arch' );
my $inc_lib   = File::Spec->catdir( $root, 'lib' );

my %child;

# The children seed their files with binmode: the bytes on disk are
# the bytes the assertions name, on every platform. A text-mode seed
# writes CR LF line endings on Windows while the assertions below
# name LF values, and the file then passes or fails on whether the
# crossed handle happens to translate - the seed must not depend on
# the layer under test. The crossed handle's own layer contract is
# pinned by t/1019, not here.

$child{s1_read} = <<'PERL';
use strict; use warnings;
use File::Temp ();
use Developer::Dashboard::GoRoutine qw(go channel wait_all);
my $dir = File::Temp::tempdir( CLEANUP => 1 );
my $path = "$dir/data.txt";
open my $w, '>', $path or die "write seed: $!";
binmode $w;
print {$w} "line-one\nline-two\nline-three\n";
close $w;
Developer::Dashboard::GoRoutine::channel( slot => 'h-read', 1 );
go {
    open my $fh, '<', $path or die "open read: $!";
    channel( send => 'h-read', $fh );
};
wait_all();
my $fh = channel( receive => 'h-read' );
my @lines = <$fh>;
chomp @lines;
print "S1 COMPLETE lines=" . scalar(@lines)
    . " first=" . ( $lines[0] // 'NONE' )
    . " last=" . ( $lines[-1] // 'NONE' ) . "\n";
PERL

$child{s2_write} = <<'PERL';
use strict; use warnings;
use File::Temp ();
use Developer::Dashboard::GoRoutine qw(go channel wait_all);
my $dir = File::Temp::tempdir( CLEANUP => 1 );
my $path = "$dir/out.txt";
Developer::Dashboard::GoRoutine::channel( slot => 'h-write', 1 );
go {
    open my $fh, '>', $path or die "open write: $!";
    channel( send => 'h-write', $fh );
};
wait_all();
my $fh = channel( receive => 'h-write' );
print {$fh} "written-across\n";
close $fh;
open my $r, '<', $path or die "reopen: $!";
my $content = do { local $/; <$r> };
chomp $content;
print "S2 COMPLETE wrote=$content\n";
PERL

$child{s3_readwrite} = <<'PERL';
use strict; use warnings;
use File::Temp ();
use Developer::Dashboard::GoRoutine qw(go channel wait_all);
my $dir = File::Temp::tempdir( CLEANUP => 1 );
my $path = "$dir/rw.txt";
open my $w, '>', $path or die "write seed: $!";
binmode $w;
print {$w} "seed-line\n";
close $w;
Developer::Dashboard::GoRoutine::channel( slot => 'h-rw', 1 );
go {
    open my $fh, '+<', $path or die "open rw: $!";
    channel( send => 'h-rw', $fh );
};
wait_all();
my $fh = channel( receive => 'h-rw' );
my $seed = <$fh>;
chomp $seed;
seek( $fh, 0, 2 ) or die "seek end: $!";
print {$fh} "added-line\n";
seek( $fh, 0, 0 ) or die "seek start: $!";
my @all = <$fh>;
chomp @all;
print "S3 COMPLETE seed=$seed lines=" . scalar(@all)
    . " last=" . ( $all[-1] // 'NONE' ) . "\n";
PERL

$child{s4_position} = <<'PERL';
use strict; use warnings;
use File::Temp ();
use Developer::Dashboard::GoRoutine qw(go channel wait_all);
my $dir = File::Temp::tempdir( CLEANUP => 1 );
my $path = "$dir/pos.txt";
open my $w, '>', $path or die "write seed: $!";
binmode $w;
print {$w} "line-one\nline-two\nline-three\n";
close $w;
Developer::Dashboard::GoRoutine::channel( slot => 'h-pos', 1 );
go {
    open my $fh, '<', $path or die "open read: $!";
    my $first = <$fh>;
    channel( send => 'h-pos', $fh );
};
wait_all();
my $fh = channel( receive => 'h-pos' );
my $next = <$fh>;
chomp $next;
print "S4 COMPLETE next=$next\n";
PERL

my %expected = (
    s1_read      => 'S1 COMPLETE lines=3 first=line-one last=line-three',
    s2_write     => 'S2 COMPLETE wrote=written-across',
    s3_readwrite => 'S3 COMPLETE seed=seed-line lines=2 last=added-line',
    s4_position  => 'S4 COMPLETE next=line-two',
);

my $tmp = File::Temp::tempdir( CLEANUP => 1 );
for my $name ( sort keys %child ) {
    my $script = File::Spec->catfile( $tmp, "$name.pl" );
    open my $sfh, '>', $script or die "write $script: $!";
    print {$sfh} $child{$name};
    close $sfh;
    my ( $out, $err, $exit ) = capture {
        system( $timeout_bin, '120s', $^X,
            "-I$blib_lib", "-I$blib_arch", "-I$inc_lib", $script );
    };
    $exit = $exit >> 8;
    is( $exit, 0, "$name: child exits 0" );
    like( $out, qr/^\Q$expected{$name}\E$/m,
        "$name: child completes with $expected{$name}" );
    ok( $err !~ /Free to wrong pool/
            && $err !~ /Out of memory/
            && $err !~ /Segmentation fault/,
        "$name: no wrong-pool or crash signature in the child" );
}

done_testing();

sub _find_command {
    my (@names) = @_;
    my @dirs = File::Spec->path();
    if ( $^O eq 'MSWin32' ) {
        push @names, map { "$_.exe" } @names;
        push @dirs, 'C:\Program Files\Git\usr\bin', 'C:\Git\usr\bin';
    }
    for my $dir (@dirs) {
        for my $name (@names) {
            my $path = File::Spec->catfile( $dir, $name );
            next if $name =~ /\.exe\z/i && !_is_gnu_timeout($path);
            return $path if -f $path && -x $path;
        }
    }
    return;
}

sub _is_gnu_timeout {
    my ($path) = @_;
    return 0 if !-f $path;
    my $out = `$path --version 2>nul`;
    return $out =~ /GNU coreutils/ ? 1 : 0;
}

__END__

=head1 NAME

t/1024-goroutine-handle-transport.t - a handle crosses the channel transport in its true mode

=head1 PURPOSE

Pins the handle cargo path of the channel transport: when a
sender packs a handle, the receiver must materialise the same
open stream in its true access mode (read, write, or
read-write), with its position synchronised across the
sender's buffers. The pins cover a read handle read at the
far side, a write handle written through, a read-write handle
used in both directions, and the position a partially read
handle carries across.

=head1 WHY IT EXISTS

The handle diagnosis convicted the sender's pack on Windows:
deriving the mode hint read the handle's flags through the
Fcntl constant F_GETFL, which the Windows vendor layer does
not define, so the pack died before the handle could cross.
t/1019 already promised this crossing at the channel level,
but its Windows legs died earlier at the wrong pool and never
reached the pack; these pins isolate the pack path so no
earlier death can mask this fault again.

=head1 WHEN TO USE

Run whenever the transport's handle pack or unpack, the
handle registry, or the mode-hint derivation change.

=head1 HOW TO USE

    prove -v t/1024-goroutine-handle-transport.t

=head1 WHAT USES IT

Nothing calls this file directly. It guards the handle path
beneath the channel transport whose channel-level type
contract is pinned by t/1019 and whose registry ownership is
pinned by t/1023.

=head1 EXAMPLES

A broken head on Windows reports as: not ok - s1_read: child
exits 0, with the child's stderr carrying the F_GETFL error
from the pack.

=head1 EXPECTED STATE

Every child exits 0, prints its COMPLETE line with the
crossed stream behaving in its true mode, and carries no
wrong-pool or crash signature in its stderr.

=cut
