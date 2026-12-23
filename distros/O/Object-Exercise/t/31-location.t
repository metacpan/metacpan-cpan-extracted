########################################################################
# a failing test is reported at the line that called $exercise, for
# each kind of assertion.  $exercise is called inside a sub, so a
# level that is wrong (or Test::More's fall back to the outermost
# frame) reports another line.
########################################################################
use v5.40;
use lib 't/lib';

use Test2::V0;

use Object::Exercise;

use Exercise::Toy;

my $call_line   = 0;

# run( $entry ): the events of one failing entry.

my $run
= sub( $entry )
{
    Object::Exercise->import( 'nofinish' );

    my $toy = Exercise::Toy->new;

    intercept
    {
        $call_line  = __LINE__ + 1;
        $toy->$exercise( $entry );
    }
};

my @casez
= (
    {
        name    => 'a list'
      , entry   => [ [ 'pair' ], [ 2, 1 ] ]
    }
  , {
        name    => 'a Test2 check'
      , entry   => [ [ 'pair' ], array { item 9; etc } ]
    }
  , {
        name    => 'a regex'
      , entry   => [ [ echo => 'abc' ], qr{ z }x ]
    }
  , {
        name    => 'a code reference'
      , entry   => [ [ 'fine' ], sub { 0 } ]
    }
  , {
        name    => 'undef, no error'
      , entry   => [ [ 'fine' ], undef ]
    }
  , {
        name    => 'an error string'
      , entry   => [ [ 'boom' ], { error => 'bang' } ]
    }
  , {
        name    => 'an error Test2 check'
      , entry   =>
        [
            [ 'object_die' ]
          , { error => object { prop blessed => 'Other::Error' } }
        ]
    }
  , {
        name    => 'an error, no error'
      , entry   => [ [ 'fine' ], { error => 'bang' } ]
    }
);

for my $case ( @casez )
{
    my ( $name, $entry ) = $case->@{ qw( name entry ) };

    my $events  = $run->( $entry );

    my ( $fail )
    = grep
    {
        my $assert  = $_->facet_data->{ assert };

        $assert && ! $assert->{ pass }
    }
    @$events;

    is [ $fail->trace->file, $fail->trace->line ], [ __FILE__, $call_line ],
    "$name: reported at the line of the \$exercise call";
}

done_testing;
