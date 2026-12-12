use strict;
use warnings;

use Test::More tests => 82;
use Test::Exception;
use Errno qw/EBADF ENOENT/;
use File::Temp qw/tempfile/;
use IO::File;
use POSIX qw/WNOHANG/;
use Scalar::Util qw/weaken/;
use Storable qw/dclone/;
use Symbol qw/gensym/;
use Ceph::Rados;

{
    package FakeHandle;
    sub new { bless { buf => '', writes => 0 } }
    sub write { $_[0]{writes}++; $_[0]{buf} .= $_[1] }
}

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
    package Stringy;
    use overload '""' => sub { 'stringy' };
}

our @released;
{
    package LoggedCluster;
    our @ISA = 'Ceph::Rados';
    sub shutdown { push @main::released, 'cluster'; $_[0]->SUPER::shutdown }
}
{
    package LoggedIO;
    our @ISA = 'Ceph::Rados::IO';
    sub destroy { push @main::released, 'io'; $_[0]->SUPER::destroy }
}
{
    package CountedIO;
    our @ISA = 'Ceph::Rados::IO';
    our $chunks = 0;
    sub _write_chunk { $chunks++; shift->SUPER::_write_chunk(@_) }
}

my @rnd = ('a'..'z',0..9);
my $pool = $ENV{CEPH_POOL} || 'test_' . join '', map { $rnd[rand @rnd] } 0..9;
my $client = $ENV{CEPH_CLIENT} || 'admin';
my $oid = "test_edge.$$";

sub connect_cluster {
    my $class = shift // 'Ceph::Rados';
    my $cluster = $class->new($client);
    $cluster->set_config_file;
    $cluster->set_config_option(keyring => "/etc/ceph/ceph.client.$client.keyring");
    $cluster->connect;
    return $cluster;
}

my $pool_created_p = system "ceph osd pool create $pool 1"
    unless $ENV{CEPH_POOL};
SKIP: {
    skip "Can't create $pool pool", 82 if $pool_created_p;

    my $cluster = connect_cluster();
    my $io = $cluster->io($pool);

    ok( $io->write("$oid.empty", ''), "Write empty scalar" );
    is( $io->size("$oid.empty"), 0, "Empty scalar stored as empty object" );
    is( $io->read("$oid.empty"), '', "Read of empty object returns empty string" );
    $io->remove("$oid.empty");

    my ($fh, $fn) = tempfile(UNLINK => 1);
    ok( $io->write("$oid.emptyfh", $fh), "Write empty handle" );
    is( $io->size("$oid.emptyfh"), 0, "Empty handle stored as empty object" );
    $io->remove("$oid.emptyfh");
    ok( $io->write_handle_perl("$oid.emptyfh", $fh), "write_handle_perl with empty handle" );
    is( $io->size("$oid.emptyfh"), 0, "Empty object from write_handle_perl" );
    $io->remove("$oid.emptyfh");

    my $chunk = 1024 * 1024;
    my $whole = ('a' x $chunk) . ('b' x $chunk);
    ok( $io->write("$oid.whole", $whole), "Write two exact chunks" );
    ok( $io->read("$oid.whole") eq $whole, "Two exact chunks read back" );
    $io->remove("$oid.whole");

    my $data = join '', map { chr(32 + $_ % 95) } 1..1000;
    ok( $io->write($oid, $data), "Write $oid" );
    is( $io->read($oid, 100, 1000), '', "Read at end of object returns empty string" );
    is( $io->read($oid, 100, 990), substr($data, 990),
        "Read truncates at end of object" );
    is( $io->read($oid, 0), '', "Zero-length read returns empty string" );
    throws_ok { $io->read("$oid.missing", 0) } qr/cannot read object/,
        "Zero-length read of missing object croaks";

    my ($out, $out_fn) = tempfile(UNLINK => 1);
    is( $io->read_handle($oid, $out, 0, 3000), 0,
        "read_handle past end reads 0 bytes" );
    is( $io->read_handle($oid, $out, 5000), 1000,
        "read_handle returns bytes read when len exceeds object" );
    close $out;
    is( -s $out_fn, 1000, "read_handle stops at end of object" );

    my ($src, $src_fn) = tempfile(UNLINK => 1);
    print $src $data;
    close $src;
    open $src, '<', $src_fn or die "Cannot open $src_fn: $!";
    seek $src, 400, 0;
    $io->write("$oid.tail", $src);
    close $src;
    is( $io->read("$oid.tail"), substr($data, 400),
        "Write from handle stores only bytes read" );
    $io->remove("$oid.tail");
    open my $pipe, '-|', $^X, '-e', 'print "x" x 200_000'
        or die "Cannot open pipe: $!";
    $io->write("$oid.pipe", $pipe);
    close $pipe;
    ok( $io->read("$oid.pipe") eq 'x' x 200_000, "Pipe read to end of file" );
    $io->remove("$oid.pipe");
    {
        open my $slow, '-|', $^X, '-e', '$| = 1; print "x" x 1000 for 1 .. 200'
            or die "Cannot open pipe: $!";
        my $counted = CountedIO->new($cluster, $pool);
        $counted->write_handle_perl("$oid.slow", $slow);
        close $slow;
        is( $CountedIO::chunks, 1, "Short reads gathered into one chunk" );
        ok( $io->read("$oid.slow") eq 'x' x 200_000, "Short reads stored in full" );
        $io->remove("$oid.slow");
    }
    open my $mem, '<', \$data or die "Cannot open in-memory handle: $!";
    $io->write("$oid.mem", $mem);
    is( $io->read("$oid.mem"), $data, "In-memory handle stored" );
    $io->remove("$oid.mem");
    tie *TIED, 'TiedHandle', $data;
    ok( $io->write("$oid.tied", \*TIED), "Write from tied handle" );
    is( $io->read("$oid.tied"), $data, "Tied handle stored" );
    tie *TIED, 'TiedHandle';
    is( $io->read_handle("$oid.tied", \*TIED), 1000,
        "read_handle to tied handle returns bytes read" );
    is( (tied *TIED)->{data}, $data, "Tied handle receives object" );
    tie *TIED, 'NoOffsetHandle', $data;
    lives_ok { $io->write("$oid.nooffset", \*TIED) }
        "Write from tied handle without OFFSET support";
    is( eval { $io->read("$oid.nooffset") }, $data,
        "Tied handle without OFFSET support stored" );
    untie *TIED;
    eval { $io->remove("$oid.nooffset") };
    $io->remove("$oid.tied");
    open $src, '>>', $src_fn or die "Cannot open $src_fn: $!";
    throws_ok { $io->write("$oid.unreadable", $src) }
        qr/cannot read from filehandle/, "Read error on source handle reported";
    throws_ok {
        local $SIG{__WARN__} = sub {};
        $io->write_handle_perl("$oid.unreadable", $src);
    } qr/Could not read from filehandle/, "Failed sysread reported";
    close $src;
    throws_ok { $io->write("$oid.closed", $src) }
        qr/neither data nor an open handle/, "Closed handle refused";
    throws_ok { $io->write("$oid.glob", *{gensym()}) }
        qr/neither data nor an open handle/, "Unopened glob refused";
    throws_ok { $io->write("$oid.ref", [1]) }
        qr/neither data nor an open handle/, "Plain reference refused";
    throws_ok { $io->append("$oid.ref", [1]) } qr/reference as data/,
        "Plain reference refused by append";
    throws_ok { $io->write_data("$oid.ref", \*STDIN) } qr/reference as data/,
        "Handle refused by write_data";
    ok( $io->write("$oid.stringy", bless {}, 'Stringy'), "Write overloaded object" );
    is( $io->read("$oid.stringy"), 'stringy', "Overloaded object stored as its string" );
    $io->remove("$oid.stringy");

    $io->write("$oid.shrink", 'x' x 100);
    $io->write("$oid.shrink", 'y' x 10);
    is( $io->read("$oid.shrink"), 'y' x 10, "Shorter scalar replaces object" );
    open my $short, '<', \'zzzzz' or die "Cannot open in-memory handle: $!";
    $io->write("$oid.shrink", $short);
    is( $io->read("$oid.shrink"), 'zzzzz', "Shorter handle replaces object" );
    $io->write("$oid.shrink", 'x' x 2000);
    open $src, '<', $src_fn or die "Cannot open $src_fn: $!";
    $io->write_handle_perl("$oid.shrink", $src);
    close $src;
    is( $io->read("$oid.shrink"), $data, "write_handle_perl replaces object" );
    $io->write("$oid.shrink", 'a' x (2 * $chunk + 5));
    $io->write("$oid.shrink", 'b' x ($chunk + 3));
    ok( $io->read("$oid.shrink") eq 'b' x ($chunk + 3),
        "Shorter multi-chunk scalar replaces object" );
    $io->write("$oid.shrink", '');
    is( $io->size("$oid.shrink"), 0, "Empty scalar truncates object" );
    $io->write("$oid.shrink", 'x' x 100);
    $io->write("$oid.shrink", $fh);
    is( $io->size("$oid.shrink"), 0, "Empty handle truncates object" );
    $io->remove("$oid.shrink");

    my $handle = FakeHandle->new;
    is( $io->read_handle($oid, $handle, 0, 400), 600,
        "read_handle_perl with len 0 reads from offset to end" );
    is( $handle->{buf}, substr($data, 400), "Remainder content correct" );
    $handle = FakeHandle->new;
    is( $io->read_handle($oid, $handle, 0, 3000), 0,
        "read_handle_perl past end reads 0 bytes" );
    is( $handle->{writes}, 0, "No write for a read past the end" );
    throws_ok { $io->read_handle_perl($oid, bless {}, 'NoWrite') }
        qr/neither an open filehandle/, "Object without write method refused";

    my $latin = "caf\x{e9} " x 100;
    utf8::upgrade($latin);
    ok( $io->write("$oid.latin", $latin), "Write upgraded string" );
    is( $io->read("$oid.latin"), $latin, "Upgraded string stored as bytes" );
    $io->append("$oid.latin", $latin);
    is( $io->size("$oid.latin"), 1000, "Upgraded string appended as bytes" );
    $io->remove("$oid.latin");
    throws_ok { $io->write("$oid.wide", "\x{263a}") } qr/Wide character/,
        "Wide characters refused";
    $io->write("$oid.wide", 'old');
    throws_ok { $io->write("$oid.wide", ('a' x $chunk) . "\x{263a}") }
        qr/Wide character/, "Wide character in a later chunk refused";
    is( $io->read("$oid.wide"), 'old', "Refused write leaves object untouched" );
    $io->remove("$oid.wide");
    throws_ok { $io->read($oid, 2**31) } qr/cannot read 2147483648 bytes/,
        "Read longer than INT_MAX refused";
    throws_ok { $io->write("$oid.nul\0tail", 'x') } qr/oid contains a NUL byte/,
        "Object name with NUL refused";

    my ($ro, $ro_fn) = tempfile(UNLINK => 1);
    close $ro;
    open $ro, '<', $ro_fn or die "Cannot open $ro_fn: $!";
    my $ebadf = do { local $! = EBADF; "$!" };
    throws_ok { $io->read_handle($oid, $ro) } qr/\Q$ebadf\E/,
        "Write to read-only handle reports errno";
    close $ro;
    $ro = IO::File->new($ro_fn, 'r') or die "Cannot open $ro_fn: $!";
    throws_ok {
        local $SIG{__WARN__} = sub {};
        $io->read_handle($oid, $ro);
    } qr/Could not write to filehandle/, "Failed syswrite reported";
    close $ro;
    $ro = IO::File->new($ro_fn, 'w') or die "Cannot open $ro_fn: $!";
    $ro->close;
    throws_ok { $io->read_handle($oid, $ro) } qr/closed handle/,
        "Closed IO::File refused by read_handle";

    lives_ok {
        my $list = $io->list;
        $list->close;
    } "close then scope exit";
    throws_ok {
        my $list = $io->list;
        $list->close;
        $list->next;
    } qr/already closed/, "method after close croaks";
    lives_ok {
        my $io2 = $cluster->io($pool);
        $io2->destroy;
    } "destroy then scope exit";
    throws_ok {
        my $io2 = $cluster->io($pool);
        $io2->destroy;
        $io2->size($oid);
    } qr/already destroyed/, "method after destroy croaks";
    lives_ok {
        my $cluster2 = Ceph::Rados->new($client);
        $cluster2->shutdown;
    } "shutdown then scope exit";
    throws_ok {
        my $cluster2 = Ceph::Rados->new($client);
        $cluster2->shutdown;
        $cluster2->connect;
    } qr/already shut down/, "method after shutdown croaks";
    throws_ok { $cluster->conect }
        qr/^Can't locate object method "conect" via package "Ceph::Rados"/,
        "Unknown method reported as such";
    {
        my @warnings;
        local $SIG{__WARN__} = sub { push @warnings, @_ };
        Ceph::Rados->new;
        is_deeply( \@warnings, [], "new without id uses the default client" );
    }

    my $io2 = $cluster->io($pool);
    my $list = $io2->list;
    weaken(my $weak = $io2);
    undef $io2;
    ok( defined $weak, "List keeps its io context alive" );
    undef $list;
    ok( !defined $weak, "io context freed with its last list" );

    my $cluster2 = connect_cluster();
    $io2 = $cluster2->io($pool);
    weaken($weak = $cluster2);
    undef $cluster2;
    ok( defined $weak, "io context keeps its cluster alive" );
    is( $io2->size($oid), 1000, "io context usable once its cluster is out of scope" );
    undef $io2;
    ok( !defined $weak, "Cluster freed with its last io context" );

    {
        my $cluster3 = connect_cluster('LoggedCluster');
        my $io3 = LoggedIO->new($cluster3, $pool);
        undef $cluster3;
        is_deeply( \@released, [], "Nothing released while io context in scope" );
    }
    is_deeply( \@released, [qw/io cluster/],
        "io context then cluster released on scope exit" );

    $cluster2 = connect_cluster();
    $list = $cluster2->io($pool)->list;
    undef $cluster2;
    $! = ENOENT;
    undef $list;
    is( $! + 0, ENOENT, "errno kept across destruction" );

    $cluster2 = connect_cluster();
    $io2 = $cluster2->io($pool);
    $list = $io2->list;
    $cluster2->shutdown;
    throws_ok { $io2->size($oid) } qr/already shut down/,
        "io context refused after cluster shutdown";
    throws_ok { $list->next } qr/already shut down/,
        "List refused after cluster shutdown";

    $io2 = $cluster->io($pool);
    $list = $io2->list;
    dclone($list);
    ok( defined $list->next, "List usable after a copy is freed" );
    dclone($io2);
    is( $io2->size($oid), 1000, "io context usable after a copy is freed" );
    dclone($cluster);
    is( $io->size($oid), 1000, "Cluster usable after a copy is freed" );
    undef $list;
    undef $io2;

    $list = $io->list;
    our $held = $cluster;
    my $pid = fork;
    die "Fork failed: $!" unless defined $pid;
    unless ($pid) {
        Test::More->builder->no_ending(1);
        exit 0;
    }
    my $tries = 0;
    select undef, undef, undef, 0.1
        until waitpid($pid, WNOHANG) or ++$tries > 300;
    if ($tries > 300) {
        kill KILL => $pid;
        waitpid $pid, 0;
    }
    is( $?, 0, "Forked child exits without releasing parent handles" );
    is( $io->size($oid), 1000, "Parent io context usable after child exit" );

    $io->remove($oid);

    system "ceph osd pool delete $pool $pool --yes-i-really-really-mean-it"
        unless $ENV{CEPH_POOL};
}
