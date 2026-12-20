use strict;
use warnings;
use File::Temp qw(tempdir);
use POSIX ();
use Test::More;
use Data::KDTree::Shared;

sub put_bytes {
    my ($fh, $off, $bytes) = @_;
    defined sysseek($fh, $off, 0) or die "seek: $!";
    syswrite($fh, $bytes) == length($bytes) or die "write: $!";
}

my $dir = tempdir(CLEANUP => 1);
my $stride = 32;
my $nodes = 256 + 1024 * 16 + 128;
my $idx = $nodes + $stride * 4;
my $nil = 0xffffffff;

{
    my $path = "$dir/v2.kd";
    open my $fh, '>:raw', $path or die "open: $!";
    truncate $fh, $idx + 4 * 4 or die "truncate: $!";
    put_bytes($fh, 0, pack('L4 Q L2 Q5', 0x5254444b, 2, 2, 4, 1, 0, 0,
        $stride, $nodes, $idx, $idx + 4 * 4, 256));
    put_bytes($fh, $nodes, pack('d2 Q L2', 1, 2, 50, $nil, $nil));
    close $fh or die "close: $!";

    my $kd = Data::KDTree::Shared->new($path, 1, 1);
    is $kd->nearest([1, 2])->{id}, 50, 'version 2 tree with zero reserved bytes opens';
    ok $kd->move(50, [4, 5]), 'legacy point can be moved';
    is $kd->nearest([4, 5])->{dist}, 0, 'legacy point is found at the new position';
    ok $kd->remove(50), 'legacy point can be removed';
    is $kd->count, 0, 'legacy tree is empty after removal';
    is -s $path, $idx + 4 * 4, 'edit leaves the segment size intact';
}

for my $stage ('move', 'partial tail copy', 'after tail copy', 'after count') {
    my $path = "$dir/$stage.kd";
    my $kd = Data::KDTree::Shared->new($path, 2, 4);
    $kd->add([1, 1], 11);
    $kd->add([2, 2], 22);
    $kd->add([3, 3], 11);
    $kd->add([4, 4], 44);
    $kd->build;

    my $pid = fork();
    die "fork: $!" unless defined $pid;
    if (!$pid) {
        # Stage a dead writer at a deterministic journal boundary.
        open my $fh, '+<:raw', $path or die "open: $!";
        put_bytes($fh, 72, pack('L', 0x80000000 | $$));
        if ($stage eq 'move') {
            put_bytes($fh, 100, pack('L Q Q d2', 2, 0, 11, 9, 8));
            put_bytes($fh, $nodes + 2 * $stride, pack('d', 9));
        } else {
            my $step = (3 << 32) | 3;
            put_bytes($fh, 100, pack('L Q Q', 1, $step, 11));
            if ($stage eq 'partial tail copy') {
                put_bytes($fh, $nodes + 2 * $stride, pack('d', 4));
            } else {
                put_bytes($fh, $nodes + 2 * $stride, pack('d2 Q', 4, 4, 44));
                put_bytes($fh, 16, pack('Q', 3)) if $stage eq 'after count';
            }
        }
        close $fh or die "close: $!";
        POSIX::_exit(0);
    }
    waitpid($pid, 0);
    is $?, 0, "$stage interruption staged in a dead writer";
    local $SIG{ALRM} = sub { die "recovery hung ($stage)\n" };
    alarm 30;

    if ($stage eq 'move') {
        is $kd->count, 4, 'recovered move preserves the count';
        is_deeply [map { $_->{id} } $kd->radius([9, 8], 0)], [11, 11],
            'recovery finishes both the partial move and the untouched duplicate';
        is_deeply [$kd->range([1, 1], [3, 3])], [22], 'no old positions after recovery';
        ok $kd->remove(22), 'writer can remove after move recovery';
        is $kd->add([20, 20], 55), 3, 'writer can append after move recovery';
    } else {
        is $kd->count, 2, "recovery resumes the remove ($stage)";
        is_deeply [map { $_->{id} } $kd->knn([0, 0], 4)], [22, 44],
            "no lost or duplicated survivor ($stage)";
        is $kd->nearest([4, 4])->{dist}, 0, "tail coordinates recovered ($stage)";
        is $kd->add([20, 20], 55), 2, "writer can append after remove recovery ($stage)";
    }
    alarm 0;
}

done_testing;
