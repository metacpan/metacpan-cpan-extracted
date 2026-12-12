use strict;
use warnings;

# t/1023-goroutine-transport-owner.t
#
# Pins for the transport-allocator discipline (the fix that
# follows the codec diagnosis verdict: the rungs jointly
# convicted the engine's raw transport - bytes reach main in
# storage its pool does not own, and the receive dies with
# "Free to wrong pool").
#
# The specification the pins enforce: every allocation and
# free in the channel transport's registry is performed
# under one recorded interpreter context, the engine's
# owner, so no allocation crosses interpreters; and the
# context-value stored buffer carries the same discipline.
#
# Each shape below is one of the shapes that died on the
# box ladder (E4, D5, the G6 scale shape, the other receive
# door from D4) plus the context-value crossing. Each runs
# as a subprocess under a bound, so on the broken build the
# child dies with the wrong-pool signature and this file
# fails as assertions - it never dies with the child.

use Test::More;
use Config ();
plan skip_all => 'this perl is built without interpreter threads'
  if !$Config::Config{useithreads};
use FindBin ();
use File::Temp ();
use File::Spec ();
use Capture::Tiny qw(capture);

my $root = File::Spec->rel2abs( File::Spec->catdir( $FindBin::Bin, '..' ) );

# A GNU timeout binary bounds every child, the same
# discipline as t/1021: a wedged or crashing child must
# fail assertions here, not hang or kill this file. The
# finder mirrors t/1021's, including the Windows .exe
# handling and the GNU check.
my $timeout_bin = _find_command( qw(timeout gtimeout) );
plan skip_all => 'no GNU timeout binary on PATH to bound the pin children'
    if !$timeout_bin;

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

my @inc = (
    "-I$root/lib", "-I$root/blib/lib", "-I$root/blib/arch",
);

my $work = File::Temp->newdir( 't1023-XXXXXX', TMPDIR => 1, CLEANUP => 1 );

my %child;

$child{s1_e4_shape} = <<'PERL';
use strict; use warnings;
use Developer::Dashboard::GoRoutine qw(go channel wait_all);
Developer::Dashboard::GoRoutine::channel( slot => 'own-e4', 64 );
for my $i ( 1 .. 50 ) {
    my $v = "scalar-$i";
    go { channel( send => 'own-e4', $v ) };
}
wait_all();
my $raw = 0;
for my $i ( 1 .. 50 ) {
    my ( $rc, $bytes )
        = Developer::Dashboard::GoRoutine::_eng_chan_try_receive('own-e4');
    $raw++ if $rc == 0 && defined $bytes;
}
Developer::Dashboard::GoRoutine::channel( slot => 'own-e4b', 64 );
for my $i ( 1 .. 50 ) {
    my $v = "scalar-$i";
    go { channel( send => 'own-e4b', $v ) };
}
wait_all();
my $unpacked = 0;
for my $i ( 1 .. 50 ) {
    my $v = channel( receive => 'own-e4b' );
    $unpacked++ if defined $v && $v =~ /^scalar-\d+$/;
}
print "S1 COMPLETE raw=$raw unpacked=$unpacked\n";
PERL

$child{s2_single} = <<'PERL';
use strict; use warnings;
use Developer::Dashboard::GoRoutine qw(go channel wait_all);
# The minimal crossing, repeated on fresh channels: one
# worker, one value, one receive per crossing, nothing
# else. Repetition gives an intermittent fault its chances
# to bite while each crossing stays the D5 shape.
# The minimal crossing per worker - one worker, one
# scalar, one receive - with the workers concurrent: the
# box probes showed one worker sending fifty values stays
# clean while thirty workers sending one value each dies
# in the crash family, so the hazard axis is the number of
# cloned interpreters holding registry blocks at once, and
# this shape sits on it at the smallest per-worker size.
Developer::Dashboard::GoRoutine::channel( slot => 'own-one', 64 );
for my $i ( 1 .. 30 ) {
    go { channel( send => 'own-one', 'only' ) };
}
wait_all();
my $ok = 0;
for my $i ( 1 .. 30 ) {
    my $v = channel( receive => 'own-one' );
    $ok++ if defined $v && $v eq 'only';
}
print "S2 COMPLETE singles=$ok\n";
PERL

$child{s3_scale} = <<'PERL';
use strict; use warnings;
use Developer::Dashboard::GoRoutine qw(go channel wait_all);
Developer::Dashboard::GoRoutine::channel( slot => 'own-tally', 256 );
for my $i ( 1 .. 200 ) {
    go { channel( send => 'own-tally', 1 ) };
}
my $sum = 0;
for my $i ( 1 .. 200 ) {
    my $v = channel( receive => 'own-tally' );
    $sum += $v if defined $v;
}
wait_all();
print "S3 COMPLETE sum=$sum\n";
PERL

$child{s4_blocking_door} = <<'PERL';
use strict; use warnings;
use Developer::Dashboard::GoRoutine qw(go channel wait_all);
Developer::Dashboard::GoRoutine::channel( slot => 'own-door', 64 );
for my $i ( 0 .. 49 ) {
    my $v = $i;
    go { channel( send => 'own-door', $v ) };
}
my $sum = 0;
for my $i ( 1 .. 50 ) {
    my $v = channel( receive => 'own-door' );
    $sum += $v if defined $v;
}
wait_all();
print "S4 COMPLETE sum=$sum\n";
PERL

$child{s5_context_value} = <<'PERL';
use strict; use warnings;
use Developer::Dashboard::GoRoutine qw(go channel context wait_all);
context( background => 'ownctx' );
context( set => 'ownctx', payload => { n => 41, tag => 'ctx' } );
Developer::Dashboard::GoRoutine::channel( slot => 'own-ctx', 1 );
go {
    my $v = context( get => 'ownctx', 'payload' );
    channel( send => 'own-ctx', ( $v && $v->{n} ? $v->{n} + 1 : -1 ) );
};
my $got = channel( receive => 'own-ctx' );
wait_all();
my $stored = context( get => 'ownctx', 'payload' );
print "S5 COMPLETE got=" . ( defined $got ? $got : 'UNDEF' )
    . " stored="
    . ( $stored && defined $stored->{n} ? $stored->{n} : 'UNDEF' ) . "\n";
PERL

my %expected = (
    s1_e4_shape     => 'S1 COMPLETE raw=50 unpacked=50',
    s2_single       => 'S2 COMPLETE singles=30',
    s3_scale        => 'S3 COMPLETE sum=200',
    s4_blocking_door => 'S4 COMPLETE sum=1225',
    s5_context_value => 'S5 COMPLETE got=42 stored=41',
);

plan tests => 3 * scalar( keys %child );

for my $name ( sort keys %child ) {
    my $script = File::Spec->catfile( $work, "$name.pl" );
    open my $fh, '>', $script or die "write $script: $!";
    print {$fh} $child{$name};
    close $fh;
    my ( $out, $err ) = capture {
        system( $timeout_bin, '120s', $^X, @inc, $script );
    };
    my $status = $?;
    $out = defined $out ? $out : '';
    $err = defined $err ? $err : '';
    is( $status, 0, "$name: child exits 0" );
    ok( index( $out, $expected{$name} ) >= 0,
        "$name: child completes with $expected{$name}" );
    ok( $err !~ /Free to wrong pool/
            && $err !~ /Out of memory/
            && $err !~ /Segmentation fault/,
        "$name: no wrong-pool or crash signature in the child" );
}

done_testing();

__END__

=head1 NAME

t/1023-goroutine-transport-owner.t - the channel transport's registry lives under one owner interpreter

=head1 PURPOSE

Pins the owner-context discipline the transport fix is ruled
to carry: every allocation and free in the channel
transport's registry happens under the one interpreter
context recorded when the engine starts, so no block a
cloned worker allocates is ever freed in another
interpreter's pool. The pins cover the shapes that died on
the broken head - workers packing through the public API
with main receiving raw, the minimal crossing per worker at
concurrency, the two-hundred-routine tally, the blocking
receive door, and a context value crossing into a routine -
plus the context-value stored buffer, which carries the
same discipline in the same fix.

=head1 WHY IT EXISTS

The diagnosis rungs convicted the engine's raw transport:
bytes reached main in storage its pool did not own, before
any serialiser ran, and the module's own codec stood
exonerated. These pins hold the fix to the conviction - each
shape runs as a subprocess under a bound, so on the broken
head the file fails as assertions and completes, and on the
fixed head every shape must arrive whole.

=head1 WHEN TO USE

Run whenever the channel transport's registry, the engine's
interpreter contexts or the context-value store change.

=head1 HOW TO USE

    prove -v t/1023-goroutine-transport-owner.t

=head1 WHAT USES IT

Nothing calls this file directly. It guards the transport
beneath the channel machinery whose codec contract is
pinned by t/1022 and whose channel-level types are pinned
by t/1019.

=head1 EXAMPLES

A broken head reports as: not ok - s4_blocking_door: no
wrong-pool or crash signature in the child, with the child's
stderr carrying the wrong-pool line.

=head1 EXPECTED STATE

Every child exits 0, prints its COMPLETE line with every
value accounted for, and carries no wrong-pool or crash
signature in its stderr.

=cut
