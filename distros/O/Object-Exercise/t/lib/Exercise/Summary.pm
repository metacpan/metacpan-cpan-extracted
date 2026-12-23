########################################################################
# housekeeping
########################################################################

package Exercise::Summary   v0.1.0;
use v5.40;

use Exporter        qw( import      );
use Test2::API      qw( intercept   );

use Object::Exercise;

our @EXPORT_OK  = qw( summary results plan_lines );

########################################################################
# the events of an intercepted block as text, one line per event:
#
#   ok NAME         a passing assertion
#   not ok NAME     a failing assertion
#   note TEXT       a note
#   diag TEXT       a diag
#   plan N          the plan (done_testing)
#   bail REASON     a BAIL_OUT
########################################################################

my $line_of
= sub( $facetz )
{
    if( my $assert = $facetz->{ assert } )
    {
        my $verdict
        = $assert->{ pass }
        ? 'ok'
        : 'not ok'
        ;

        return "$verdict $assert->{ details }"
    }

    if( my $plan = $facetz->{ plan } )
    {
        return "plan $plan->{ count }"
    }

    my $control = $facetz->{ control } // {};

    if( $control->{ halt } )
    {
        return "bail $control->{ details }"
    }

    my $info    = $facetz->{ info }[0]
    // return 'other';

    lc( $info->{ tag } ) . " $info->{ details }"
};

# summary( $events ): the lines of the events intercept returned.

sub summary( $events )
{
    map { $_->facet_data->$line_of } @$events
}

# results( $events ): only the ok and not ok lines.

sub results( $events )
{
    grep { m{ \A (?: not [ ] )? ok [ ] }x } summary( $events )
}

# plan_lines( $obj, @plan ): the lines of $obj->$exercise( @plan ),
# with the settings reset to the defaults and "nofinish", so that one
# plan's flags do not leak into the next and no done_testing is run.

sub plan_lines( $obj, @plan )
{
    Object::Exercise->import( 'nofinish' );

    summary intercept { $obj->$exercise( @plan ) }
}

1
__END__
