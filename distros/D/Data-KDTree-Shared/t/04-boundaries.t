use strict;
use warnings;
use Test::More;
use File::Temp qw(tempdir);
use Data::KDTree::Shared;

my $dir = tempdir(CLEANUP => 1);
for my $dims (1, 2, 16) {
    for my $sign (-1, 1) {
        my $path = "$dir/$dims-$sign.kd";
        my $kd = Data::KDTree::Shared->new($path, $dims, 3);
        my @point = ($sign * 0.3, (0) x ($dims - 1));
        my @query = ($sign, (0) x ($dims - 1));
        $kd->add(\@point, $_) for 1 .. 3;
        for my $readonly (0, 1) {
            if ($readonly) {
                $kd->freeze;
                $kd = Data::KDTree::Shared->new_readonly($path);
            }
            is_deeply [map { $_->{id} } $kd->radius(\@query, 0.7)], [1, 2, 3],
                "decimal boundary: dims=$dims sign=$sign readonly=$readonly";
            is_deeply [map { $_->{id} } $kd->radius(\@point, 0)], [1, 2, 3],
                'zero radius includes every duplicate';
            is_deeply [$kd->radius(\@query, 0.6999)], [],
                'points beyond the radius remain excluded';
        }
    }
}

{
    my $kd = Data::KDTree::Shared->new(undef, 2, 10);
    $kd->add([0, 0], 42);
    my @hole;
    $hole[1] = 1;
    for my $point (\@hole, [undef, 1]) {
        my @calls = (
            ['add',     sub { $kd->add($point) }],
            ['nearest', sub { $kd->nearest($point) }],
            ['knn',     sub { $kd->knn($point, 2) }],
            ['range lo',sub { $kd->range($point, [1, 1]) }],
            ['range hi',sub { $kd->range([0, 0], $point) }],
            ['radius',  sub { $kd->radius($point, 1) }],
        );
        for my $call (@calls) {
            eval { $call->[1]->() };
            like $@, qr/coordinate 0 is missing/, "$call->[0] rejects a missing coordinate";
        }
        is $kd->count, 1, 'failed calls leave the tree unchanged';
        is $kd->nearest([0, 0])->{id}, 42, 'valid query still works after errors';
    }
}

{
    package Local::Coordinate;
    sub TIESCALAR { bless { value => $_[1], fetches => 0 }, $_[0] }
    sub FETCH { ++$_[0]{fetches}; $_[0]{value} }
}
{
    my $kd = Data::KDTree::Shared->new(undef, 1, 2);
    my @point = (0);
    my $tied = tie $point[0], 'Local::Coordinate', 0.3;
    $kd->add(\@point, 7);
    is $tied->{fetches}, 1, 'coordinate magic is fetched once';
    is $kd->nearest([0.3])->{id}, 7, 'a tied coordinate is read correctly';
    $tied->{value} = undef;
    eval { $kd->add(\@point) };
    like $@, qr/coordinate 0 is missing/, 'undefined tied coordinate is rejected';
    is $kd->count, 1, 'undefined tied coordinate does not append';
}

{
    my $path = "$dir/tied.kd";
    my $tp = tie my $tied_path, 'Local::Coordinate', $path;
    my $tm = tie my $tied_mode, 'Local::Coordinate', 0600;
    my $kd = Data::KDTree::Shared->new($tied_path, 1, 2, $tied_mode);
    is $tp->{fetches}, 1, 'new fetches a tied path once';
    is $tm->{fetches}, 1, 'new fetches a tied mode once';
    $kd->add([1], 1);
    $kd->freeze;
    $tp->{fetches} = 0;
    my $ro = Data::KDTree::Shared->new_readonly($tied_path);
    is $tp->{fetches}, 1, 'new_readonly fetches a tied path once';
    undef $ro;
    undef $kd;
    $tp->{fetches} = 0;
    Data::KDTree::Shared->unlink($tied_path);
    is $tp->{fetches}, 1, 'class unlink fetches a tied path once';
    ok !-e $path, 'class unlink removes the tied path';

    my $tn = tie my $tied_name, 'Local::Coordinate', 'tied';
    Data::KDTree::Shared->new_memfd($tied_name, 1, 2);
    is $tn->{fetches}, 1, 'new_memfd fetches a tied name once';
}

{
    package Local::Points;
    sub TIEARRAY { bless { size => $_[1], sizes => 0 }, $_[0] }
    sub FETCHSIZE { ++$_[0]{sizes}; $_[0]{size} }
    sub FETCH { 0 }
}
{
    my $kd = Data::KDTree::Shared->new(undef, 2, 2);
    my $t = tie my @point, 'Local::Points', 3;
    eval { $kd->add(\@point, 1) };
    like $@, qr/expected 2 coordinates, got 3/, 'tied array of the wrong length is rejected';
    is $t->{sizes}, 1, 'a rejected tied array is sized once';
}

{
    my $kd = Data::KDTree::Shared->new(undef, 1, 2);
    $kd->add([0], 1);
    my $nan = 'NaN' + 0;
    eval { $kd->radius([0], $nan) };
    like $@, qr/radius must be >= 0/, 'radius rejects a NaN radius';
    eval { $kd->radius_packed(pack('d', 0), $nan) };
    like $@, qr/radius must be >= 0/, 'radius_packed rejects a NaN radius';
}

done_testing;
