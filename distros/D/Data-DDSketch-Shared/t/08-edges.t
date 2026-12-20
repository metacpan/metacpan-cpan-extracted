use strict;
use warnings;
use Test::More;
use File::Temp qw(tempdir);
use POSIX qw(_exit);
use Data::DDSketch::Shared;

my $class = 'Data::DDSketch::Shared';
my $dir = tempdir(CLEANUP => 1);

package Counted {
    sub TIESCALAR { my ($c, @values) = @_; bless { values => \@values, fetches => 0 }, $c }
    sub FETCH {
        my $self = shift;
        my $i = $self->{fetches}++;
        $i = $#{ $self->{values} } if $i > $#{ $self->{values} };
        return $self->{values}[$i];
    }
    sub STORE {}
}

sub fetches { tied(${ $_[0] })->{fetches} }

{
    my $dd = $class->new(undef, 0.5);
    $dd->add(1e308);
    my $q = $dd->quantile(1);
    ok defined $q && $q > 0 && $q < 9**9**9 && abs($q - 1e308) <= 0.5 * 1e308,
        'representative of a finite value near the top of the range is finite'
        or diag $q;
}

{
    my $dd = $class->new(undef, 0.01, 64);
    $dd->add(1.5);
    $dd->merge($dd) for 1 .. 53;
    $dd->add(1.5);
    is $dd->count, (1 << 53) + 1, 'count past 2**53';
    my $q = $dd->quantile(1);
    ok defined $q && abs($q - 1.5) <= 0.015, 'quantile(1) is defined past 2**53' or diag $q // 'undef';
}

{
    my $path = "$dir/tied.dd";
    tie my $p, 'Counted', $path, "$dir/other.dd";
    my $dd = Data::DDSketch::Shared::new($class, $p, 0.01, 64);
    is fetches(\$p), 1, 'new fetches the path once';
    is $dd->path, $path, 'new uses the fetched path';
    ok !-e "$dir/other.dd", 'no second path is opened';

    tie my $c, 'Counted', $class, 'Other::Class';
    my $obj = Data::DDSketch::Shared::new($c, undef, 0.01, 64);
    is fetches(\$c), 1, 'new fetches the class once';
    is ref $obj, $class, 'new blesses into the fetched class';

    tie my $n, 'Counted', 'first', 'second';
    $class->new_memfd($n, 0.01, 64);
    is fetches(\$n), 1, 'new_memfd fetches the name once';

    $dd->freeze;
    tie my $r, 'Counted', $path, "$dir/missing.dd";
    my $ro = eval { $class->new_readonly($r) };
    ok $ro && fetches(\$r) == 1, 'new_readonly fetches the path once' or diag $@;

    ok -e $path, 'backing file exists before class unlink';
    tie my $u, 'Counted', $path, "$dir/missing.dd";
    $class->unlink($u);
    is fetches(\$u), 1, 'class unlink fetches the path once';
    ok !-e $path, 'class unlink removes the fetched path';
}

{
    my $dd = $class->new(undef, 0.01, 64);
    $dd->add(2);
    tie my $t, 'Counted', $dd, $class;
    is Data::DDSketch::Shared::count($t), 1, 'tied invocant resolves to the object';
    is fetches(\$t), 1, 'invocant is fetched once';

    my $src = $class->new(undef, 0.01, 64);
    $src->add(4);
    my $pid = fork // die "fork: $!";
    if (!$pid) {
        tie my $other, 'Counted', $src, $class;
        my $ok = eval { $dd->merge($other); 1 };
        _exit($ok && tied($other)->{fetches} == 1 ? 0 : 1);
    }
    waitpid $pid, 0;
    is $?, 0, 'merge fetches its source once and uses that object';
}

done_testing;
