use strict;
use warnings;
use Test::More;

# Issue #4: attributes (dogs allowed, available at all times, ...) and
# travel bugs sitting in the cache.

{

    my $loaded = eval { require Geo::Cache::File; Geo::Cache->can('attributes') };
    ok( $loaded, 'Geo::Cache can attributes()' );

    my $m = Geo::Cache::File->new( input => 't/data/schema101.gpx' );
    my $a = $m->cache('GCRB001');

    is_deeply(
        [ $a->attributes ],
        [
            { id => 1,  name => 'Dogs',                   inc => 1 },
            { id => 13, name => 'Available at all times', inc => 1 },
            { id => 40, name => 'Stealth required',       inc => 0 },
        ],
        'attributes(), in file order'
    );
    is( $a->attribute('Dogs'),             1,     'attribute() yes' );
    is( $a->attribute('dogs'),             1,     'attribute() ignores case' );
    is( $a->attribute('Stealth required'), 0,     'attribute() no' );
    is( $a->attribute('Bicycles'),         undef, 'attribute() not said' );
    is( $a->attribute(13),                 1,     'attribute() by id' );
    is( $m->cache('GCRB002')->attribute('Dogs'), 0, 'no dogs at the werewolf' );
    is_deeply( [ $m->cache('GCRB003')->attributes ], [], 'empty <attributes /> is an empty list' );

    # The 2004 schema has no attributes at all
    my $pq = Geo::Cache::File->new( input => 't/sample.gpx' );
    is_deeply( [ $pq->cache('GCB003')->attributes ], [], 'schema 1.0: no attributes' );

    # Travel bugs
    is_deeply(
        [ $pq->cache('GCB003')->travelbugs ],
        [ { id => 23526, ref => 'TB5BE6', name => 'Kiki-Woo' } ],
        'travelbugs()'
    );
    my $bugs = 0;
    $bugs += scalar( $_->travelbugs ) for $pq->caches;
    is( $bugs, 6, '6 travel bugs in the 2004 query' );
    is_deeply(
        [ $a->travelbugs ],
        [ { id => 555, ref => 'TBRB01', name => 'Everything Sucks Bug' } ],
        'modern travel bug'
    );
    is_deeply( [ $m->cache('GCRB002')->travelbugs ], [], 'no travel bugs is an empty list' );
}

done_testing();
