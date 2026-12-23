########################################################################
# the test helper Exercise::Summary: each kind of event becomes one
# line, results keeps only the assertions, plan_lines runs a plan.
# The later tests read their outcomes through it.
########################################################################
use v5.40;
use lib 't/lib';

use Test2::V0;
use Test::More      ();

use Exercise::Summary   qw( summary results plan_lines );
use Exercise::Toy;

my @casez
= (
    {
        name    => 'summary: a passing assertion is ok NAME'
      , block   => sub { Test::More::ok( 1, 'yes' ) }
      , expect  => [ 'ok yes' ]
    }
  , {
        name    => 'summary: a failing assertion is not ok NAME'
      , block   => sub { Test::More::ok( 0, 'no' ) }
      , expect  => [ 'not ok no', "diag   Failed test 'no'" ]
    }
  , {
        name    => 'summary: a note is note TEXT'
      , block   => sub { Test::More::note( 'hello' ) }
      , expect  => [ 'note hello' ]
    }
  , {
        name    => 'summary: a diag is diag TEXT'
      , block   => sub { Test::More::diag( 'alarm' ) }
      , expect  => [ 'diag alarm' ]
    }
  , {
        name    => 'summary: done_testing is plan N'
      , block   => sub { Test::More::done_testing( 0 ) }
      , expect  => [ 'plan 0' ]
    }
  , {
        name    => 'summary: BAIL_OUT is bail REASON'
      , block   => sub { Test::More::BAIL_OUT( 'stop' ) }
      , expect  => [ 'bail stop' ]
    }
);

for my $case ( @casez )
{
    my ( $name, $block, $expect ) = $case->@{ qw( name block expect ) };

    # a failing assertion's diag ends with the file and line: only
    # its first line is compared

    my @linez   = map { s{ \n .* }{}xsr } summary intercept { $block->() };

    is \@linez, $expect, $name;
}

my $mixed
= intercept
{
    Test::More::note( 'first' );
    Test::More::ok( 1, 'one' );
    Test::More::ok( 0, 'two' );
};

is [ results $mixed ], [ 'ok one', 'not ok two' ],
'results: only the assertions, in order';

is [ plan_lines Exercise::Toy->new, [ [ 'fine' ], [ 1 ] ] ], [ 'ok fine' ],
'plan_lines: the lines of one passing entry';

done_testing;
