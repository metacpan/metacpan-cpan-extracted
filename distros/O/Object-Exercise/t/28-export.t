########################################################################
# export=NAME installs the handler under another name; the handler is
# called on an object, on a class name, or as a plain function.
########################################################################
use v5.40;
use lib 't/lib';

use Test2::V0;
use Test2::API      qw( intercept );

use Exercise::Summary   qw( results );
use Exercise::Toy;

package Exercise::Renamed
{
    use Object::Exercise    qw( export=check nofinish );
}

package main;

use Object::Exercise    qw( nofinish );

my $entry   = [ [ 'context' ], [ 'list' ] ];
my $toy     = Exercise::Toy->new;

is ref $Exercise::Renamed::check, 'CODE',
'export=check: installs $check';

is [ results intercept { $toy->$Exercise::Renamed::check( $entry ) } ],
[ 'ok context' ],
'export=check: $check runs a plan';

is [ results intercept { $toy->$exercise( $entry ) } ], [ 'ok context' ],
'called on an object';

is [ results intercept { Exercise::Toy->$exercise( $entry ) } ],
[ 'ok context' ],
'called on a class name';

is [ results intercept { $exercise->( $toy, $entry ) } ], [ 'ok context' ],
'called as a function';

done_testing;
