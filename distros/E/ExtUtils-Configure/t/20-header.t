use strict;
use warnings;
use Test::More;
use lib 't/lib';
use Fixture;

my $compiler = Fixture::compiler_or_skip();

sub found {
    my (%probe) = @_;
    return Fixture::probe({ name => 'p', %probe }, compiler => $compiler)->{answers}{p}{found};
}

ok(found(header => 'stdio.h'), 'stdio.h is there');
ok(!found(header => 'euc/no_such_header.h'), 'a header of a made-up name is not');
ok(found(header => [ 'sys/types.h', 'stdio.h' ]), 'a list of two that are there');
ok(!found(header => [ 'stdio.h', 'euc/no_such_header.h' ]), 'a list with one that is not');

my $dir = Fixture::dist('inc/euc_own.h' => "#define EUC_OWN 1\n");
ok(!found(header => 'euc_own.h'), "a header of the test's own is not on the path");
ok(found(header => 'euc_own.h', cflags => "-I$dir/inc"), 'and is with cflags that put it there');

done_testing;
