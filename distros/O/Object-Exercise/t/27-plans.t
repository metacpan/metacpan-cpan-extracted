########################################################################
# plan handling: a YAML plan, stacked plans with nofinish and finish,
# and the refusals: no arguments, flags with no tests, no executable
# entry, an entry that is not an array.
########################################################################
use v5.40;
use lib 't/lib';

use Test2::V0;
use Test2::API      qw( intercept );

use Object::Exercise;

use Exercise::Summary   qw( summary plan_lines );
use Exercise::Toy;

my $toy     = Exercise::Toy->new;
my $entry   = [ [ 'fine' ], [ 1 ] ];

my $okz
= sub( @linez )
{
    [ grep { m{ \A (?: not [ ] )? ok [ ] }x } @linez ]
};

my $yaml    = <<'YAML';
---
- - - pair
  - - 1
    - 2
YAML

is $okz->( plan_lines $toy, $yaml ), [ 'ok pair' ],
'YAML: a plan given as one string is run';

my $yaml_regex  = <<'YAML';
---
- - regex
  - - echo
    - abc
  - b
YAML

is $okz->( plan_lines $toy, $yaml_regex ), [ 'ok echo' ],
'YAML: the regex flag takes a string as the expected value';

# finish runs done_testing: these call $exercise directly, with the
# settings reset by a fresh import

my $stacked
= sub( $finish )
{
    Object::Exercise->import;

    my @linez
    = summary intercept
    {
        $toy->$exercise( 'nofinish' );
        $toy->$exercise( $entry ) for 1 .. 2;
        $toy->$exercise( 'finish' ) if $finish;
    };

    [ grep { m{ \A plan [ ] }x } @linez ]
};

is $stacked->( false ), [], 'nofinish: stacked plans run no done_testing';
is $stacked->( true ), [ 'plan 2' ], 'finish: done_testing counts both';

Object::Exercise->import;

my @single  = summary intercept { $toy->$exercise( $entry ) };

is [ grep { m{ \A plan [ ] }x } @single ], [ 'plan 1' ],
'default finish: one plan runs done_testing';

like dies { $toy->$exercise() },
qr{ \A Bogus [ ] exercise: [ ] no [ ] tests [ ] on [ ] the [ ] stack }x,
'no arguments: croaks';

like dies { $toy->$exercise( 'verbose', 'benchmark' ) },
qr{ \A Bogus [ ] plan: [ ] no [ ] tests [ ] and [ ] finish [ ] is [ ] true }x,
'flags and no tests, under finish: croaks';

my @nothing = plan_lines $toy, [ 'verbose' ];

is scalar( grep { m{ \A bail [ ] Bogus [ ] exercise: }x } @nothing ), 1,
'no executable entry: bails out';

like dies { plan_lines $toy, $entry, { 1 => 1 } },
qr{ \A Bogus [ ] test: [ ] entry [ ] is [ ] not [ ] an [ ] array }x,
'an entry that is not an array: croaks';

done_testing;
