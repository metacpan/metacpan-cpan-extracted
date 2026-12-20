use strict;
use warnings;
use Test::More;
use File::Temp qw(tempdir);
use Data::Pool::Shared;

package Counted {
    sub TIESCALAR { my ($c, $v) = @_; bless { v => $v, n => 0 }, $c }
    sub FETCH { my $s = shift; $s->{n}++; $s->{v} }
    sub STORE { $_[0]{v} = $_[1] }
}

my $dir = tempdir(CLEANUP => 1);

for my $case (
    ['Data::Pool::Shared',      [8]],
    ['Data::Pool::Shared::I64', []],
    ['Data::Pool::Shared::I32', []],
    ['Data::Pool::Shared::F64', []],
    ['Data::Pool::Shared::Str', [8]],
) {
    my ($class, $width) = @$case;
    my $tag = (split /::/, $class)[-1];

    tie my $klass, 'Counted', $class;
    tie my $path, 'Counted', "$dir/$tag";
    my $new = $class->can('new');
    my $p = $new->($klass, $path, 2, @$width);
    isa_ok $p, $class;
    is tied($klass)->{n}, 1, "$class->new fetches a tied class once";
    is tied($path)->{n}, 1, "$class->new fetches a tied path once";

    tie my $mklass, 'Counted', $class;
    my $m = $class->can('new_memfd')->($mklass, 'tied', 2, @$width);
    isa_ok $m, $class;
    is tied($mklass)->{n}, 1, "$class->new_memfd fetches a tied class once";
}

done_testing;
