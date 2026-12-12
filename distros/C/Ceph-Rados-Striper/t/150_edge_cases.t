use strict;
use warnings;

use Test::More tests => 59;
use Test::Exception;
use Errno qw/ENOENT/;
use File::Temp qw/tempfile/;
use IO::File;
use POSIX qw/WNOHANG/;
use Scalar::Util qw/weaken/;
use Storable qw/dclone/;
use Symbol qw/gensym/;
use Ceph::Rados;
use Ceph::Rados::Striper;

{ package FakeHandle; sub new { bless { buf => '' } } sub write { $_[0]{buf} .= $_[1] } }
{ package Stringy; use overload '""' => sub { 'stringy' }; }
{
    package TiedHandle;
    sub TIEHANDLE { bless { data => $_[1] // '', pos => 0 }, $_[0] }
    sub READ {
        my $self = shift;
        my (undef, $len, $off) = @_;
        my $part = substr $self->{data}, $self->{pos}, $len > 300 ? 300 : $len;
        $self->{pos} += length $part;
        $_[0] //= '';
        substr($_[0], $off // 0) = $part;
        return length $part;
    }
    sub PRINT { my $self = shift; $self->{data} .= join '', @_; 1 }
}
{
    package NoOffsetHandle;
    our @ISA = 'TiedHandle';
    sub READ { die "OFFSET is unsupported\n" if $_[3]; goto &TiedHandle::READ }
}
{
    package CountedStriper;
    our @ISA = 'Ceph::Rados::Striper';
    our $chunks = 0;
    sub _write_chunk { $chunks++; shift->SUPER::_write_chunk(@_) }
}

my @rnd = ('a'..'z',0..9);
my $pool = $ENV{CEPH_POOL} || 'test_' . join '', map { $rnd[rand @rnd] } 0..9;
my $client = $ENV{CEPH_CLIENT} || 'admin';
my $soid = "test_edge.$$";
my $chunk = 1024 * 1024;

sub connect_cluster {
    my $cluster = Ceph::Rados->new($client);
    $cluster->set_config_file;
    $cluster->set_config_option(keyring => "/etc/ceph/ceph.client.$client.keyring");
    $cluster->connect;
    return $cluster;
}

my $pool_created_p = system "ceph osd pool create $pool 1"
    unless $ENV{CEPH_POOL};
SKIP: {
    skip "Can't create $pool pool", 59 if $pool_created_p;

    my $cluster = connect_cluster();
    my $io = $cluster->io($pool);
    my $striper = Ceph::Rados::Striper->new($io);

    ok( $striper->write("$soid.empty", ''), "Write empty scalar" );
    is( $striper->size("$soid.empty"), 0, "Empty scalar stored as empty object" );
    $striper->remove("$soid.empty");

    my ($fh, $fn) = tempfile(UNLINK => 1);
    ok( $striper->write("$soid.emptyfh", $fh), "Write empty handle" );
    is( $striper->size("$soid.emptyfh"), 0, "Empty handle stored as empty object" );
    $striper->remove("$soid.emptyfh");

    my $data = ('a' x $chunk) . ('b' x $chunk);
    ok( $striper->write($soid, $data), "Write two exact chunks" );
    is( $striper->size($soid), 2 * $chunk, "Stored size matches" );

    my $handle = FakeHandle->new;
    is( $striper->read_handle($soid, $handle, 0, $chunk), $chunk,
        "read_handle_perl with len 0 reads from offset to end" );
    is( $handle->{buf}, 'b' x $chunk, "Remainder content correct" );

    my ($out, $out_fn) = tempfile(UNLINK => 1);
    is( $striper->read_handle($soid, $out, 0, 3 * $chunk), 0,
        "read_to_fh past end reads 0 bytes" );

    is( length $striper->read($soid, $chunk, 2 * $chunk - 10), 10,
        "read truncates at end of object" );

    my ($src, $src_fn) = tempfile(UNLINK => 1);
    print $src 'x' x 1000;
    close $src;
    open $src, '<', $src_fn or die "Cannot open $src_fn: $!";
    seek $src, 400, 0;
    {
        my @warnings;
        local $SIG{__WARN__} = sub { push @warnings, @_ };
        $striper->write("$soid.tail", $src);
        is_deeply( \@warnings, [], "Handle read from its position without warnings" );
    }
    close $src;
    is( $striper->read("$soid.tail"), 'x' x 600,
        "Write from handle stores only bytes read" );
    $striper->remove("$soid.tail");
    open my $pipe, '-|', $^X, '-e', 'print "x" x 200_000'
        or die "Cannot open pipe: $!";
    $striper->write("$soid.pipe", $pipe);
    close $pipe;
    ok( $striper->read("$soid.pipe") eq 'x' x 200_000, "Pipe read to end of file" );
    $striper->remove("$soid.pipe");
    {
        open my $slow, '-|', $^X, '-e', '$| = 1; print "x" x 1000 for 1 .. 200'
            or die "Cannot open pipe: $!";
        my $counted = CountedStriper->new($io);
        $counted->write_handle_perl("$soid.slow", $slow);
        close $slow;
        is( $CountedStriper::chunks, 1, "Short reads gathered into one chunk" );
        ok( $striper->read("$soid.slow") eq 'x' x 200_000, "Short reads stored in full" );
        $striper->remove("$soid.slow");
    }
    my $tied_data = join '', map { chr(97 + $_ % 26) } 1 .. 1000;
    tie *TIED, 'TiedHandle', $tied_data;
    ok( $striper->write("$soid.tied", \*TIED), "Write from tied handle" );
    is( $striper->read("$soid.tied"), $tied_data, "Tied handle stored" );
    tie *TIED, 'TiedHandle';
    is( $striper->read_handle("$soid.tied", \*TIED), 1000,
        "read_handle to tied handle returns bytes read" );
    is( (tied *TIED)->{data}, $tied_data, "Tied handle receives object" );
    tie *TIED, 'NoOffsetHandle', $tied_data;
    lives_ok { $striper->write("$soid.nooffset", \*TIED) }
        "Write from tied handle without OFFSET support";
    is( eval { $striper->read("$soid.nooffset") }, $tied_data,
        "Tied handle without OFFSET support stored" );
    untie *TIED;
    eval { $striper->remove("$soid.nooffset") };
    $striper->remove("$soid.tied");
    open $src, '>>', $src_fn or die "Cannot open $src_fn: $!";
    throws_ok { $striper->write("$soid.unreadable", $src) }
        qr/cannot read from filehandle/, "Read error on source handle reported";
    throws_ok {
        local $SIG{__WARN__} = sub {};
        $striper->write_handle_perl("$soid.unreadable", $src);
    } qr/Could not read from filehandle/, "Failed sysread reported";
    close $src;
    throws_ok { $striper->write("$soid.closed", $src) }
        qr/neither data nor an open handle/, "Closed handle refused";
    throws_ok { $striper->write("$soid.glob", *{gensym()}) }
        qr/neither data nor an open handle/, "Unopened glob refused";
    throws_ok { $striper->write("$soid.ref", [1]) }
        qr/neither data nor an open handle/, "Plain reference refused";
    throws_ok { $striper->append("$soid.ref", [1]) } qr/reference as data/,
        "Plain reference refused by append";
    throws_ok { $striper->write_data("$soid.ref", \*STDIN) } qr/reference as data/,
        "Handle refused by write_data";
    ok( $striper->write("$soid.stringy", bless {}, 'Stringy'), "Write overloaded object" );
    is( $striper->read("$soid.stringy"), 'stringy', "Overloaded object stored as its string" );
    $striper->remove("$soid.stringy");

    $striper->write("$soid.shrink", 'x' x 100);
    $striper->write("$soid.shrink", 'y' x 10);
    is( $striper->read("$soid.shrink"), 'y' x 10, "Shorter scalar replaces object" );
    open my $short, '<', \'zzzzz' or die "Cannot open in-memory handle: $!";
    $striper->write("$soid.shrink", $short);
    is( $striper->read("$soid.shrink"), 'zzzzz', "Shorter handle replaces object" );
    $striper->write("$soid.shrink", 'x' x 2000);
    open $src, '<', $src_fn or die "Cannot open $src_fn: $!";
    $striper->write_handle_perl("$soid.shrink", $src);
    close $src;
    is( $striper->read("$soid.shrink"), 'x' x 1000, "write_handle_perl replaces object" );
    $striper->write("$soid.shrink", 'a' x (2 * $chunk + 5));
    $striper->write("$soid.shrink", 'b' x ($chunk + 3));
    ok( $striper->read("$soid.shrink") eq 'b' x ($chunk + 3),
        "Shorter multi-chunk scalar replaces object" );
    $striper->write("$soid.shrink", '');
    is( $striper->size("$soid.shrink"), 0, "Empty scalar truncates object" );
    $striper->write("$soid.shrink", 'x' x 100);
    $striper->write("$soid.shrink", $fh);
    is( $striper->size("$soid.shrink"), 0, "Empty handle truncates object" );
    $striper->remove("$soid.shrink");

    my $latin = "caf\x{e9} " x 100;
    utf8::upgrade($latin);
    ok( $striper->write("$soid.latin", $latin), "Write upgraded string" );
    is( $striper->read("$soid.latin"), $latin, "Upgraded string stored as bytes" );
    $striper->append("$soid.latin", $latin);
    is( $striper->size("$soid.latin"), 1000, "Upgraded string appended as bytes" );
    $striper->remove("$soid.latin");
    throws_ok { $striper->write("$soid.wide", "\x{263a}") } qr/Wide character/,
        "Wide characters refused";
    $striper->write("$soid.wide", 'old');
    throws_ok { $striper->write("$soid.wide", ('a' x $chunk) . "\x{263a}") }
        qr/Wide character/, "Wide character in a later chunk refused";
    is( $striper->read("$soid.wide"), 'old', "Refused write leaves object untouched" );
    $striper->remove("$soid.wide");
    throws_ok { $striper->write("$soid.nul\0tail", 'x') } qr/soid contains a NUL byte/,
        "Object name with NUL refused";

    my $closed = IO::File->new($src_fn, 'r') or die "Cannot open $src_fn: $!";
    $closed->close;
    throws_ok { $striper->read_handle($soid, $closed) } qr/closed handle/,
        "Closed IO::File refused by read_handle";

    throws_ok { $striper->sizee($soid) }
        qr/^Can't locate object method "sizee" via package "Ceph::Rados::Striper"/,
        "Unknown method reported as such";

    dclone($striper);
    is( $striper->size($soid), 2 * $chunk, "Striper usable after a copy is freed" );

    my $pid = fork;
    die "Fork failed: $!" unless defined $pid;
    unless ($pid) {
        Test::More->builder->no_ending(1);
        undef $striper;
        exit 0;
    }
    my $tries = 0;
    select undef, undef, undef, 0.1
        until waitpid($pid, WNOHANG) or ++$tries > 300;
    if ($tries > 300) {
        kill KILL => $pid;
        waitpid $pid, 0;
    }
    is( $?, 0, "Forked child exits without destroying parent striper" );
    is( $striper->size($soid), 2 * $chunk, "Parent striper usable after child exit" );

    $striper->remove($soid);

    lives_ok {
        my $s = Ceph::Rados::Striper->new($io);
        $s->destroy;
    } "destroy then scope exit";
    throws_ok {
        my $s = Ceph::Rados::Striper->new($io);
        $s->destroy;
        $s->stat($soid);
    } qr/already destroyed/, "method after destroy croaks";
    throws_ok {
        my $io2 = $cluster->io($pool);
        $io2->destroy;
        Ceph::Rados::Striper->new($io2);
    } qr/io context already destroyed/, "Destroyed io context refused";
    {
        my $s = Ceph::Rados::Striper->new($io);
        $! = ENOENT;
    }
    is( $! + 0, ENOENT, "errno kept across destruction" );

    $striper->write("$soid.kept", 'data');
    my $io2 = $cluster->io($pool);
    my $striper2 = Ceph::Rados::Striper->new($io2);
    weaken(my $weak = $io2);
    undef $io2;
    ok( defined $weak, "Striper keeps its io context alive" );
    $weak->destroy;
    is( $striper2->size("$soid.kept"), 4, "Striper usable once its io context is destroyed" );
    undef $striper2;
    ok( !defined $weak, "io context freed with its striper" );
    $striper->remove("$soid.kept");

    my $cluster2 = connect_cluster();
    $io2 = $cluster2->io($pool);
    $striper2 = Ceph::Rados::Striper->new($io2);
    $cluster2->shutdown;
    throws_ok { $striper2->size($soid) } qr/already shut down/,
        "Striper refused after cluster shutdown";
    throws_ok { Ceph::Rados::Striper->new($io2) } qr/already shut down/,
        "io context refused after cluster shutdown";
    lives_ok { $striper2->destroy } "destroy after cluster shutdown";
    throws_ok { $striper2->size($soid) } qr/already destroyed/,
        "Striper destroyed after cluster shutdown stays destroyed";

    system "ceph osd pool delete $pool $pool --yes-i-really-really-mean-it"
        unless $ENV{CEPH_POOL};
}
