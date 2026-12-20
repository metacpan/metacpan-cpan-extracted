use strict;
use warnings;
use Test::More;
use File::Temp qw(tempdir);
use POSIX qw(_exit);
use Data::SpatialHash::Shared;

sub coords { pack 'd*', map { @$_ } @_ }

sub query_bytes {
    my ($s, $points, $radii) = @_;
    my (@counts, @ids);
    for my $i (0 .. $#$points) {
        my @hits = $s->query_radius(@{$points->[$i]}, $radii->[$i]);
        push @counts, scalar @hits;
        push @ids, @hits;
    }
    return [pack('Q*', @counts), pack('q*', @ids)];
}

sub exception {
    my ($code) = @_;
    local $@;
    eval { $code->(); 1 };
    return $@;
}

srand 1847;
for my $dims (2, 3) {
    my $s = Data::SpatialHash::Shared->new(undef, 256, 0, 4);
    my $ref = Data::SpatialHash::Shared->new(undef, 256, 0, 4);
    my @dims = $dims == 3 ? (3) : ();
    my @ids = (0, -9_223_372_036_854_775_808, 9_223_372_036_854_775_807,
        map { $_ % 2 ? 2**40 + $_ : -2**40 - $_ } 4 .. 200);
    my @points = map { [map { rand(36) - 18 } 1 .. $dims] } @ids;
    my @radii = map { rand(4) } @ids;
    my @want_handles;
    for my $i (0 .. $#ids) {
        my ($x, $y, $z) = @{$points[$i]};
        push @want_handles, $ref->insert($x, $y, $z // 0, $ids[$i], $radii[$i]);
    }
    my $handles = $s->insert_packed(pack('q*', @ids), coords(@points), pack('d*', @radii), @dims);
    is $handles, pack('L*', @want_handles), "${dims}D handles match insert";
    is_deeply [map { $s->value($_) } @want_handles], \@ids, "${dims}D signed values match";
    is_deeply [map { $s->get_radius($_) } @want_handles], \@radii, "${dims}D interaction radii match";
    is_deeply [map { [$s->position($_)] } @want_handles],
        [map { [$ref->position($_)] } @want_handles], "${dims}D inserted positions match";

    my $removed = $want_handles[4];
    $s->remove($removed);
    $ref->remove($removed);
    my @move_handles = (@want_handles, 0xffffffff, 0, 0);
    my @moved_to = map { [map { rand(36) - 18 } 1 .. $dims] } @move_handles;
    my @ok = map { $ref->move($move_handles[$_], @{$moved_to[$_]}) ? 1 : 0 } 0 .. $#move_handles;
    is $s->move_packed(pack('L*', @move_handles), coords(@moved_to), @dims),
        pack('C*', @ok), "${dims}D status bytes match move";
    my @live = grep { $_ != $removed } @want_handles;
    is_deeply [map { [$s->position($_)] } @live],
        [map { [$ref->position($_)] } @live], "${dims}D moved positions match";

    my @queries = ($moved_to[-1], [(100) x $dims], @moved_to[0 .. 40]);
    is_deeply [$s->query_radius_packed(coords(@queries), 5, @dims)],
        query_bytes($ref, \@queries, [(5) x @queries]), "${dims}D fixed radius matches query_radius";
    my @search_radii = (0, 1, map { rand(8) } 2 .. $#queries);
    is_deeply [$s->query_radius_packed_radii(coords(@queries), pack('d*', @search_radii), @dims)],
        query_bytes($ref, \@queries, \@search_radii), "${dims}D variable radii match query_radius";
}

{
    my $s = Data::SpatialHash::Shared->new(undef, 2, 0, 1);
    is $s->insert_packed('', ''), '', 'empty insert';
    is $s->move_packed('', ''), '', 'empty move';
    is_deeply [$s->query_radius_packed('', 0)], ['', ''], 'empty fixed-radius query';
    is_deeply [$s->query_radius_packed_radii('', '')], ['', ''], 'empty variable-radius query';
    is $s->count, 0, 'empty operations leave the map empty';

    my $id = pack 'q', 42;
    my $p = pack 'd*', 1, 2;
    my $h = pack 'L', 0;
    my $r = pack 'd', 1;
    like exception(sub { $s->insert_packed('x', $p) }), qr/ids length/, 'partial id';
    like exception(sub { $s->insert_packed($id, $p . 'x') }), qr/coords length/, 'partial insert point';
    like exception(sub { $s->insert_packed($id, $p x 2) }), qr/counts must match/, 'wrong id count';
    like exception(sub { $s->insert_packed($id, $p, 'x') }), qr/radii length/, 'partial interaction radius';
    like exception(sub { $s->insert_packed($id, $p, '') }), qr/counts must match/, 'wrong interaction radius count';
    like exception(sub { $s->move_packed('x', $p) }), qr/handles length/, 'partial handle';
    like exception(sub { $s->move_packed($h, $p . $r) }), qr/coords length/, 'partial move point';
    like exception(sub { $s->move_packed('', $p) }), qr/counts must match/, 'wrong handle count';
    like exception(sub { $s->query_radius_packed($p . 'x', 1) }), qr/coords length/, 'partial query point';
    like exception(sub { $s->query_radius_packed($p, 1, 2.5) }), qr/dimensions/, 'invalid dimension';
    like exception(sub { $s->query_radius_packed_radii($p, 'x') }), qr/radii length/, 'partial search radius';
    like exception(sub { $s->query_radius_packed_radii($p, $r x 2) }), qr/counts must match/, 'wrong search radius count';
    like exception(sub { $s->query_radius_packed($p, -1) }), qr/finite number/, 'invalid common radius';
    is $s->count, 0, 'length errors occur before mutation';

    my $radii = pack 'd*', -1, 'Inf' + 0, 0.75, 0, 0;
    is_deeply [unpack 'L*', $s->insert_packed($id x 5, $p x 5, $radii)],
        [0xffffffff, 0xffffffff, 0, 1, 0xffffffff], 'bad insert radii and pool exhaustion preserve row slots';
    is $s->get_radius(0), 0.75, 'valid radius after invalid rows';
    is_deeply [$s->query_radius_packed_radii($p x 3, pack('d*', -1, 'NaN' + 0, 0))],
        [pack('Q*', 0, 0, 2), $id x 2], 'bad search radii yield zero counts';
    like exception(sub { $s->query_radius_packed_radii($p x 2, pack('d*', 1, 1e9)) }),
        qr/cells/, 'oversized query after a matching query croaks';
    is $s->move_packed($h, coords([8, 9])), "\1", 'write lock usable after oversized query';
}

{
    package PackedFetch;
    sub TIESCALAR { bless [$_[1]], $_[0] }
    sub FETCH { $_[0][0]->() }
}

{
    my $s = Data::SpatialHash::Shared->new(undef, 4, 0, 1);
    my $ids = pack 'q*', 23, 42;
    my $points = coords([1, 1], [2, 2]);
    tie my $radii, 'PackedFetch', sub { $ids = $points = ''; pack 'd*', 1, 2 };
    is $s->insert_packed($ids, $points, $radii), pack('L*', 0, 1), 'later magic can replace both input PVs';
    is_deeply [$s->position(1)], [2, 2, 0], 'insert uses original coords after magic';
    is $s->value(1), 42, 'insert uses original ids after magic';
    $points = coords([1, 1], [2, 2]);
    tie my $search, 'PackedFetch', sub { $points = ''; pack 'd*', 0, 0 };
    is_deeply [$s->query_radius_packed_radii($points, $search)],
        [pack('Q*', 1, 1), pack('q*', 23, 42)], 'packed query keeps coords across radii magic';
    tie my $destroy, 'PackedFetch', sub { $s->DESTROY; coords([3, 3]) };
    like exception(sub { $s->move_packed(pack('L', 0), $destroy) }), qr/destroyed during the call/,
        'destroying the map during coercion croaks';
}

{
    my $dir = tempdir(CLEANUP => 1);
    my $path = "$dir/packed.sph";
    my $s = Data::SpatialHash::Shared->new($path, 16, 0, 1, wrap => [10, 10, 10]);
    my $peer = Data::SpatialHash::Shared->new($path, 16, 0, 1);
    $peer->insert(0.25, 0.25, 0.25, 99);
    $s->query_radius_packed(coords([0, 0, 0]), 0);
    my $pid = fork // die "fork: $!";
    if ($pid == 0) {
        my $ok = eval {
            my $handles = $s->insert_packed(pack('q*', 41, -42), coords([0, 0, 0], [5, 5, 5]));
            die 'bad handles' unless $handles eq pack 'L*', 1, 2;
            die 'bad move' unless $s->move_packed(pack('L', 1), coords([9.75, 9.75, 9.75])) eq "\1";
            my ($counts, $ids) = $s->query_radius_packed(coords([5, 5, 5], [0.25, 0.25, 0.25]), 0);
            die 'bad query' unless $counts eq pack('Q*', 1, 1) && $ids eq pack('q*', -42, 99);
            1;
        };
        warn $@ unless $ok;
        _exit($ok ? 0 : 1);
    }
    my $waited = waitpid($pid, 0);
    my $status = $?;
    is $waited, $pid, 'worker exited';
    is $status, 0, 'inherited handle ran packed insert, move and query in worker';
    my @queries = ([0, 0, 0], [5, 5, 5]);
    my $p = coords(@queries);
    my $expected = query_bytes($peer, \@queries, [1, 1]);
    is_deeply [unpack 'Q*', $expected->[0]], [2, 1], 'worker move is visible across the wrap seam';
    is_deeply [$peer->query_radius_packed($p, 1)], $expected, 'peer sees packed worker updates';

    open my $file, '+<:raw', $path or die "open: $!";
    sysseek($file, 16, 0) == 16 or die "sysseek: $!";
    syswrite($file, pack('d', 1e-9)) == 8 or die "syswrite: $!";
    is_deeply [$peer->query_radius_packed($p, 1)], $expected, 'attached query uses cached cell size';
    sysseek($file, 16, 0) == 16 or die "sysseek: $!";
    syswrite($file, pack('d', 1)) == 8 or die "syswrite: $!";
    close $file or die "close: $!";

    $s->freeze;
    my $ro = Data::SpatialHash::Shared->new_readonly($path);
    is_deeply [$ro->query_radius_packed($p, 1)], $expected, 'packed query works on PROT_READ mapping';
    is_deeply [$ro->query_radius_packed_radii($p, pack('d*', 1, 1))], $expected, 'packed radii work on PROT_READ mapping';
    for my $view ($s, $peer, $ro) {
        like exception(sub { $view->insert_packed('', '') }), qr/frozen \(read-only\)/, 'frozen insert rejected';
        like exception(sub { $view->move_packed('', '') }), qr/frozen \(read-only\)/, 'frozen move rejected';
    }
}

done_testing;
