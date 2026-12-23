########################################################################
# what a code reference is given (the entry, the return, the error),
# exceptions as values, and the context of the call.
########################################################################
use v5.40;
use lib 't/lib';

use Test2::V0;

use Exercise::Summary   qw( plan_lines );
use Exercise::Toy;

# seen( $call ): the three arguments the code reference was given.

my $seen
= sub( $call )
{
    my @argz    = ();
    my $keep    = sub( @given ) { @argz = @given; 1 };

    plan_lines Exercise::Toy->new, [ $call, $keep ];

    @argz
};

my ( $test, $found, $error ) = $seen->( [ echo => 'a' ] );

is $test,   [ echo => 'a' ],    'code: given the entry as called';
is $found,  [ 'a' ],            'code: given the return as a list';
is $error,  '',                 'code: given an empty error on success';

( undef, undef, $error ) = $seen->( [ 'boom' ] );

is $error,  'boom!',            'code: given the error text, chomped';

( undef, undef, $error ) = $seen->( [ 'object_die' ] );

isa_ok $error, [ 'Exercise::Toy::Error' ],
'code: given an exception object as the object';

my @casez
= (
    {
        name    => 'a false exception object: counts as an error'
      , entry   => [ [ 'false_die' ], undef ]
      , expect  => [ q{ok Expected error: 'FALSE_ERROR'} ]
    }
  , {
        name    => 'error code: given the exception object'
      , entry   =>
        [
            [ 'object_die' ]
          , { error => sub( $err ) { $err isa Exercise::Toy::Error } }
        ]
      , expect  => [ 'ok object_die (TOY_ERROR)' ]
    }
  , {
        name    => 'error: a false exception object is still an error'
      , entry   => [ [ 'false_die' ], { error => 'FALSE_ERROR' } ]
      , expect  => [ 'ok false_die (FALSE_ERROR)' ]
    }
  , {
        name    => 'list: "1.0" is not 1, as with is_deeply'
      , entry   => [ [ echo => '1.0' ], [ 1 ] ]
      , expect  => [ 'not ok echo' ]
    }
  , {
        name    => q{list: undef is not '', as with is_deeply}
      , entry   => [ [ echo => undef ], [ '' ] ]
      , expect  => [ 'not ok echo' ]
    }
  , {
        name    => 'list: a blessed hash equals a plain one, as is_deeply'
      , entry   => [ [ echo => bless { a => 1 }, 'X' ], [ { a => 1 } ] ]
      , expect  => [ 'ok echo' ]
    }
  , {
        name    => 'list: nested lists compare deeply'
      , entry   => [ [ echo => [ 1, [ 2 ] ] ], [ [ 1, [ 2 ] ] ] ]
      , expect  => [ 'ok echo' ]
    }
  , {
        name    => 'the method is called in list context'
      , entry   => [ [ 'context' ], [ 'list' ] ]
      , expect  => [ 'ok context' ]
    }
);

for my $case ( @casez )
{
    my ( $name, $entry, $expect ) = $case->@{ qw( name entry expect ) };

    my @okz
    = grep
    {
        m{ \A (?: not [ ] )? ok [ ] }x
    }
    plan_lines Exercise::Toy->new, $entry;

    is \@okz, $expect, $name;
}

done_testing;
