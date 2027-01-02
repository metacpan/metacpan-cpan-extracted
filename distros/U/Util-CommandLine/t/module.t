use Test2::V0;
use Util::CommandLine;

ok( 1, '(We still live!)' );

{
    local @ARGV = qw( --verbose --verbose --no-color --output=report --item first second );
    is(
        Util::CommandLine::options('verbose+ color! output:s item|i=s{1,3}'),
        { verbose => 2, color => 0, output => 'report', item => [ 'first', 'second' ] },
        'Use primary option names as keys for modified options',
    );
}

{
    my $config = Getopt::Long::Configure('getopt_compat');
    local @ARGV = qw( --fruit plum --size 12 );
    is(
        Util::CommandLine::options(qw( +fruit=s +size=i )),
        { fruit => 'plum', size => 12 },
        'Keep distinct names when option specifications start with a plus',
    );
    Getopt::Long::Configure($config);
}

done_testing;
