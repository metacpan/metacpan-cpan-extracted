use strict;
use warnings;
use File::Temp qw(tempdir);
use POSIX ();
use Test::More;
use Data::KDTree::Shared;

sub point { [map { rand(120) - 60 } 1 .. 3] }

sub check_distances {
    my ($bytes, $expected, $label) = @_;
    my @got = unpack 'd*', $bytes;
    is scalar(@got), scalar(@$expected), "$label distance count";
    my @bad = grep { !defined($got[$_]) || !(abs($got[$_] - $expected->[$_]) <= 1e-10) } 0 .. $#$expected;
    is scalar(@bad), 0, "$label distances";
}

sub check_batch {
    my ($kd, $model, $queries, $k, $radius, $label) = @_;
    my (@knn, @knn_dist, @ball, @ball_dist, @counts);
    for my $q (@$queries) {
        my %dist;
        while (my ($id, $point) = each %$model) {
            my $sum = 0;
            $sum += ($point->[$_] - $q->[$_]) ** 2 for 0 .. $#$q;
            $dist{$id} = sqrt($sum);
        }
        my @order = sort { $dist{$a} <=> $dist{$b} || $a <=> $b } keys %dist;
        my @close = grep { $dist{$_} <= $radius } @order;
        push @counts, scalar @close;
        push @ball, @close;
        push @ball_dist, @dist{@close};
        splice @order, $k if @order > $k;
        push @knn, @order;
        push @knn_dist, @dist{@order};
    }
    my $coords = pack 'd*', map { @$_ } @$queries;
    my ($ids, $dist) = $kd->knn_packed($coords, $k);
    is_deeply [unpack 'Q*', $ids], \@knn, "$label knn ids in query order";
    check_distances($dist, \@knn_dist, "$label knn");
    ($ids, $dist, my $counts) = $kd->radius_packed($coords, $radius);
    is_deeply [unpack 'L*', $counts], \@counts, "$label radius counts";
    is_deeply [unpack 'Q*', $ids], \@ball, "$label radius ids in query order";
    check_distances($dist, \@ball_dist, "$label radius");
}

{
    package Local::PackedCoords;
    sub TIESCALAR { bless [$_[1], $_[2]], $_[0] }
    sub FETCH {
        ${ $_[0][0] } = '';
        return $_[0][1];
    }
}

{
    my $kd = Data::KDTree::Shared->new(undef, 1, 2);
    my $ids = pack 'Q', 11;
    tie my $coords, 'Local::PackedCoords', \$ids, pack('d', 5);
    is $kd->add_packed($ids, $coords), 1, 'packed ids survive coordinate magic';
    is $ids, '', 'coordinate fetch modified the id argument';
    is_deeply [$kd->knn_packed($coords, 1)], [pack('Q', 11), pack('d', 0)], 'packed query handles tied coordinates';
}

{
    my $kd = Data::KDTree::Shared->new(undef, 2, 3);
    $kd->add([8, 9], 99);
    my $ids = pack 'Q*', 1, 2;
    my $coords = pack 'd*', 1, 2, 3, 4;
    my @invalid = (
        [sub { $kd->add_packed(substr($ids, 1), $coords) }, qr/packed ids length/],
        [sub { $kd->add_packed($ids, substr($coords, 0, -1)) }, qr/packed coordinates length/],
        [sub { $kd->add_packed($ids, pack('d*', 1, 2)) }, qr/different point counts/],
        [sub { $kd->add_packed($ids, pack('d*', 1, 2, 3, POSIX::HUGE_VAL())) }, qr/not finite/],
        [sub { $kd->add_packed($ids . pack('Q', 3), $coords . pack('d*', 5, 6)) }, qr/does not fit/],
        [sub { $kd->knn_packed(substr($coords, 1), 3) }, qr/packed coordinates length/],
        [sub { $kd->radius_packed(substr($coords, 1), 1) }, qr/packed coordinates length/],
        [sub { $kd->knn_packed(pack('d*', 0, POSIX::HUGE_VAL()), 2) }, qr/not finite/],
        [sub { $kd->radius_packed(pack('d*', 0, POSIX::HUGE_VAL()), 1) }, qr/not finite/],
        [sub { $kd->radius_packed($coords, -1) }, qr/radius must be >= 0/],
    );
    for my $case (@invalid) {
        eval { $case->[0]->() };
        like $@, $case->[1], 'invalid packed argument croaks';
        is $kd->count, 1, 'invalid packed call publishes no points';
    }
    is $kd->nearest([0, 0])->{id}, 99, 'failed batches preserve existing data';
    my $ops = $kd->stats->{ops};
    is $kd->add_packed($ids, $coords), 2, 'add_packed appends both points to an existing tree';
    is $kd->stats->{ops}, $ops + 1, 'the batch is recorded as one operation';
    is $kd->add_packed('', ''), 0, 'empty batch succeeds at capacity';
    is_deeply [$kd->knn_packed('', 4)], ['', ''], 'zero query points for knn';
    is_deeply [$kd->radius_packed('', 10)], ['', '', ''], 'zero query points for radius';
    is_deeply [$kd->knn_packed($coords, 0)], ['', ''], 'zero neighbours for two queries';
    my ($got_ids, $got_dist, $counts) = $kd->radius_packed($coords, 0);
    is_deeply [unpack('Q*', $got_ids), unpack('d*', $got_dist), unpack('L*', $counts)],
        [1, 2, 0, 0, 1, 1], 'zero radius at exact coordinates';
    $kd->clear;
    is_deeply [$kd->knn_packed($coords, 5)], ['', ''], 'knn on empty tree';
    is_deeply [$kd->radius_packed($coords, 5)], ['', '', pack('L*', 0, 0)], 'radius on empty tree';
}

srand(14425);
my $dir = tempdir(CLEANUP => 1);
my $path = "$dir/packed.kd";
my $kd = Data::KDTree::Shared->new($path, 3, 75);
my @ids = ((map { 100 + $_ } 1 .. 71), unpack('Q', "\xff" x 8));
my @points = map { point() } @ids;
my %model;
@model{@ids} = @points;
my @queries = ([1000, 1000, 1000], $points[-1], map { point() } 1 .. 13);
my $id_bytes = pack 'Q*', @ids;
my $coords = pack 'd*', map { @$_ } @points;

pipe(my $ready, my $done) or die "pipe: $!";
my $pid = fork();
die "fork: $!" unless defined $pid;
if (!$pid) {
    close $ready;
    eval {
        my $writer = Data::KDTree::Shared->new($path, 1, 1);
        $writer->add_packed($id_bytes, $coords) == @ids or die 'short packed write';
        $writer->remove($ids[3]) or die 'remove failed';
        $writer->move($ids[12], [5, 10, 15]) or die 'move failed';
        syswrite($done, 'x') == 1 or die 'could not signal reader';
    };
    warn $@ if $@;
    POSIX::_exit($@ ? 1 : 0);
}
close $done;
{
    local $SIG{ALRM} = sub { die 'timed out waiting on packed writer' };
    alarm 10;
    my $ready_bytes = sysread($ready, my $token, 1);
    waitpid($pid, 0);
    is $?, 0, 'packed writer finished in another process';
    is $ready_bytes, 1, 'packed writer published and signalled the reader';
    alarm 0;
}
delete $model{$ids[3]};
$model{$ids[12]} = [5, 10, 15];
push @queries, $model{$ids[12]};
check_batch($kd, \%model, \@queries, 9, 50, 'fork reader');
check_batch($kd, \%model, \@queries, 90, 4, 'oversized k and mostly empty balls');
is $kd->nearest($points[-1])->{id}, $ids[-1], 'packed add preserves a full-width id';

$kd->freeze;
my $ro = Data::KDTree::Shared->new_readonly($path);
check_batch($ro, \%model, \@queries, 4, 19, 'frozen read-only');
eval { $ro->add_packed($id_bytes, $coords) };
like $@, qr/read-only/, 'packed add on a read-only mapping croaks';

SKIP: {
    skip 'PDL is optional', 3 unless eval { require PDL::Core; 1 };
    my $tree = Data::KDTree::Shared->new(undef, 2, 5);
    my $pdl = PDL->pdl([[1.5, 2.5], [3.5, 4.5]])->double;
    is $tree->add_packed(pack('Q*', 10, 20), ${ $pdl->get_dataref }), 2, 'add from PDL bytes';
    my ($ids, $dists) = $tree->knn_packed(${ $pdl->get_dataref }, 1);
    is_deeply [unpack('Q*', $ids), unpack('d*', $dists)], [10, 20, 0, 0], 'knn from PDL bytes';
    ($ids, $dists, my $counts) = $tree->radius_packed(${ $pdl->get_dataref }, 0);
    is_deeply [unpack('Q*', $ids), unpack('d*', $dists), unpack('L*', $counts)],
        [10, 20, 0, 0, 1, 1], 'radius from PDL bytes';
}

done_testing;
