use strict;
use warnings;
use Test::More;
use lib 't/lib';
use Fixture;

my $compiler = Fixture::compiler_or_skip();

my $dir = Fixture::dist('inc/euc_decl.h' => "int euc_declared_only(int);\n");

sub found {
    my (%probe) = @_;
    return Fixture::probe({ name => 'p', %probe }, compiler => $compiler)->{answers}{p}{found};
}

ok(found(function => 'strlen', headers => ['string.h']), 'strlen links under string.h');
ok(found(function => 'strlen', headers => ['string.h'], args => '"abc"'), 'and when it is called');
ok(!found(function => 'euc_no_such_function', headers => ['string.h']),
    'a made-up function that nothing declares does not');

my %declared = (function => 'euc_declared_only', headers => ['euc_decl.h'], cflags => "-I$dir/inc");
ok(found(%declared, depth => 'compile'), 'a function that is declared and defined nowhere compiles');
ok(!found(%declared), 'and does not link, which is the depth a function probe has');
ok(found(%declared, depth => 'compile', args => '1'), 'the same when it is called: it compiles');
ok(!found(%declared, args => '1'), 'and does not link');

done_testing;
