use strict;
use warnings;
use Test::More;
use Data::NDArray::Shared;
use File::Copy qw(copy);
use File::Temp qw(tempdir);
use FindBin qw($Bin);

my $tmp = tempdir(CLEANUP => 1);
for my $case (
    ['0.07-i16-2x3.nda', 'i16', [2, 3], [-300, -1, 0, 257, 1024, 32760]],
    ['0.07-u8-4.nda', 'u8', [4], [0, 17, 128, 255]],
) {
    my ($name, $dtype, $shape, $values) = @$case;
    my $path = "$tmp/$name";
    copy("$Bin/data/$name", $path) or die "copy $name: $!";
    my $a = Data::NDArray::Shared->new($path, 'u8', 1);
    is $a->dtype, $dtype, "$name keeps its stored dtype";
    is_deeply [$a->shape], $shape, "$name keeps its stored shape";
    is_deeply $a->to_list, $values, "$name keeps its stored data";
    is $a->generation, 0, "$name starts at generation zero";
    $a->set_flat($#$values, 31);
    is $a->get_flat($#$values), 31, "$name accepts a write";
    is $a->generation, 1, "$name publishes the write";
}

my $frozen_path = "$Bin/data/0.07-f64-frozen-2x2.nda";
my $ro = Data::NDArray::Shared->new_readonly($frozen_path);
ok $ro->frozen && $ro->readonly, 'the 0.07 frozen file opens read-only';
is $ro->dtype, 'f64', 'the frozen file keeps its stored dtype';
is_deeply [$ro->shape], [2, 2], 'the frozen file keeps its stored shape';
is_deeply $ro->to_list, [-3.5, 0.25, 6, 9.125], 'the frozen file keeps its stored data';
is $ro->generation, 0, 'the frozen file has generation zero';
is $ro->wait_for_change(0, 0), undef, 'the frozen file has no pending change';

done_testing;
