use strict;
use warnings;
use Test::More;
use lib 't/lib';
use Fixture;
use ExtUtils::Configure::Compiler ();

Fixture::compiler_or_skip();
my $dir = Fixture::dist();
my $compiler = ExtUtils::Configure::Compiler->new(log => "$dir/log", fresh => 1);

my $bad  = "int main(void) { return euc_no_such_name; }\n";
my $good = "int main(void) { return 0; }\n";

{
    my $answer = Fixture::probe({
        name  => 'sendfile',
        absent => 'NO_SENDFILE',
        first => [
            { code => $bad,  define => 'SENDFILE_ONE' },
            { code => $good, define => 'SENDFILE_TWO' },
            { code => $good, define => 'SENDFILE_THREE' },
        ],
    }, compiler => $compiler)->{answers}{sendfile};
    ok($answer->{found}, 'one of three builds');
    is($answer->{define}, 'SENDFILE_TWO', "the second's name is set");
    is($answer->{choice}, 2, 'and the answer says which');
    my @commands = Fixture::read_file("$dir/log") =~ /^command: /mg;
    is(scalar @commands, 2, 'the third is not tried');
}

{
    my $answer = Fixture::probe({
        name  => 'sendfile',
        absent => 'NO_SENDFILE',
        first => [ { code => $bad, define => 'A' }, { code => $bad, define => 'B' } ],
    }, compiler => $compiler)->{answers}{sendfile};
    ok(!$answer->{found}, 'none builds, no');
    is($answer->{define}, 'NO_SENDFILE', 'and the absent name of the whole is set');
}

{
    my $answer = Fixture::probe({
        name   => 'mtime',
        headers => [ 'sys/types.h', 'sys/stat.h' ],
        first  => [
            { member => [ 'struct stat', 'euc_no_such_member' ], define => 'MTIME_NONE' },
            { member => [ 'struct stat', 'st_size' ], define => 'MTIME_SIZE' },
        ],
    }, compiler => $compiler)->{answers}{mtime};
    is($answer->{define}, 'MTIME_SIZE', 'choices of another kind, with headers given once for all');
}

{
    my $answer = Fixture::probe({
        name  => 'depth',
        depth => 'compile',
        first => [ { code => "int euc_nowhere(void);\nint main(void) { return euc_nowhere(); }\n", define => 'COMPILES' } ],
    }, compiler => $compiler)->{answers}{depth};
    ok($answer->{found}, 'a depth given once is the depth of each choice');
}

done_testing;
