use strict;
use warnings;
use Test::More;
use lib 't/lib';
use Fixture;

my $compiler = Fixture::compiler_or_skip();

sub found {
    my (@member) = @_;
    return Fixture::probe({ name => 'p', member => \@member, headers => [ 'sys/types.h', 'sys/stat.h', 'time.h' ] },
        compiler => $compiler)->{answers}{p}{found};
}

ok(found('struct tm', 'tm_year'), 'struct tm has tm_year');
ok(!found('struct tm', 'euc_no_such_member'), 'and no member of a made-up name');
ok(found('struct stat', 'st_size'), 'struct stat has st_size');
ok(!found('struct euc_no_such_struct', 'x'), 'a struct of a made-up name has nothing');

my $dir = Fixture::dist('euc_nested.h' => "struct euc_outer { struct { int deep; } inner; };\n");
sub nested {
    my ($member) = @_;
    return Fixture::probe({ name => 'p', member => [ 'struct euc_outer', $member ], headers => ['euc_nested.h'], cflags => qq{"-I$dir"} },
        compiler => $compiler)->{answers}{p}{found};
}
ok(nested('inner.deep'), 'a member of a member is asked for the same way');
ok(!nested('inner.shallow'), 'and is not found where the inner struct has none of that name');

done_testing;
