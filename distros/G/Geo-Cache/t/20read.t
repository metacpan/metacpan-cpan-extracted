use strict;
use warnings;
use Test::More;

# Issue #2: read a Pocket Query file into Geo::Cache objects.
#
# t/sample.gpx is a real Pocket Query from 2004 (GPX 1.0, Groundspeak
# cache schema 1.0). t/data/modern.gpx is made up, in today's layout
# (Groundspeak schema 1.0.1). t/data/gpx11.gpx is made up, in GPX 1.1
# with the cache inside <extensions>.

sub slurp {
    my $file = shift;
    open my $fh, '<', $file or die "$file: $!";
    local $/;
    return <$fh>;
}

{

    my $loaded = eval { require Geo::Cache::File; 1 };
    ok( $loaded, 'Geo::Cache::File loads' );

    # The 2004 Pocket Query
    my $pq = eval { Geo::Cache::File->new( input => 't/sample.gpx' ) };
    isa_ok( $pq, 'Geo::Cache::File', 'new( input => $path )' );
    is( $pq->count, 100, '100 caches in the 2004 query' );
    is( $pq->gpx_version,         '1.0', 'GPX version 1.0' );
    is( $pq->groundspeak_version, '1.0', 'Groundspeak schema 1.0' );

    my @caches = $pq->caches;
    is( scalar @caches, 100, 'caches() returns all of them' );
    isa_ok( $caches[0], 'Geo::Cache', 'each cache' );
    is( $caches[0]->code, 'GCB003', 'caches come back in file order' );

    my %type;
    $type{ $_->type }++ for @caches;
    is_deeply(
        \%type,
        { 'Traditional Cache' => 88, 'Multi-Cache' => 7, 'Virtual Cache' => 4, 'Event Cache' => 1 },
        'cache types'
    );
    is( scalar( grep { $_->available } @caches ), 87, '87 caches available' );
    is( scalar( grep { $_->archived } @caches ),  0,  'none archived' );

    my $c = $pq->cache('GCB003');
    isa_ok( $c, 'Geo::Cache', 'cache($code)' );
    is( $c->code,       'GCB003',             'code' );
    is( $c->id,         45059,                'id' );
    is( $c->name,       "Fairfield's First",  'name' );
    is( $c->lat,        38.382917,            'lat' );
    is( $c->lon,        -88.35565,            'lon' );
    is( $c->placed,     '2002-12-01T00:00:00.0000000-08:00', 'placed is the raw <time>' );
    is( $c->placed_by,  'mike_anderson1492 & sidewinder', 'placed_by, with &amp; decoded' );
    is( $c->owner,      'mike_anderson1492',  'owner' );
    is( $c->owner_id,   71775,                'owner_id' );
    is( $c->type,       'Traditional Cache',  'type' );
    is( $c->container,  'Regular',            'container' );
    is( $c->difficulty, 1,                    'difficulty' );
    is( $c->terrain,    1,                    'terrain' );
    is( $c->country,    'United States',      'country' );
    is( $c->state,      'Illinois',           'state' );
    is( $c->hint,       '',                   'a blank hint is the empty string' );
    is( $c->short_description, '',            'a blank short description is the empty string' );
    like( $c->long_description, qr/^This cache contains:  Log book & pencil/, 'long description' );
    ok( !$c->long_description_html, 'long description is not HTML' );
    like( $c->url, qr{^http://www\.geocaching\.com/seek/cache_details\.aspx\?guid=f216f903}, 'url' );
    ok( $c->available, 'available' );
    ok( !$c->archived, 'not archived' );
    is( $pq->cache('GCNOPE'), undef, 'cache() returns undef for an unknown code' );

    # Today's layout (checked against a real Pocket Query, December 2026)
    my $m = eval { Geo::Cache::File->new( input => 't/data/modern.gpx' ) };
    is( $m->count, 3, '3 caches in modern.gpx' );
    is( $m->groundspeak_version, '1.0', 'still Groundspeak schema 1.0' );
    my $a = $m->cache('GCRB001');
    is( $a->name,       'Asparagus Patch', 'modern: name' );
    is( $a->difficulty, 1.5,               'modern: half-star difficulty' );
    is( $a->terrain,    2,                 'modern: "2.0" comes back as the number 2' );
    is( $a->url, 'https://coord.info/GCRB001', 'modern: coord.info url' );
    is( $a->hint, 'Under the big rock & behind the tree', 'modern: hint' );
    is( $a->long_description, '<p>Bring a pen & a snack.</p>', 'modern: HTML description is decoded once' );
    ok( $a->long_description_html, 'modern: long description is HTML' );
    ok( $a->found, 'modern: <sym>Geocache Found</sym> means you found it' );
    ok( !$m->cache('GCRB002')->found, 'modern: <sym>Geocache</sym> means you have not' );
    is( $m->cache('GCRB002')->type, 'Multi-cache', 'modern: Multi-cache spelling kept' );
    is( $m->cache('GCRB003')->type, 'Unknown (Mystery) Cache', 'modern: mystery cache type' );
    my $f = $m->cache('GCRB003');
    ok( $f->archived && !$f->available, 'modern: archived and not available' );

    # Schema 1.0.1, which adds attributes
    my $s101 = eval { Geo::Cache::File->new( input => 't/data/schema101.gpx' ) };
    is( $s101 && $s101->groundspeak_version, '1.0.1', 'Groundspeak schema 1.0.1' );
    is( $s101 && $s101->count, 3, '3 caches in schema101.gpx' );

    # GPX 1.1 with <extensions>
    my $x = eval { Geo::Cache::File->new( input => 't/data/gpx11.gpx' ) };
    is( $x->count,       1,     'gpx11: 1 cache' );
    is( $x->gpx_version, '1.1', 'gpx11: GPX version 1.1' );
    my $s = $x->cache('GCRB004');
    is( $s->name, 'Sunday Letter', 'gpx11: name from inside <extensions>' );
    is( $s->hint, 'Magnetic',      'gpx11: hint' );
    is( $s->url,  'https://www.geocaching.com/geocache/GCRB004', 'gpx11: url from <link href>' );

    # From a string
    my $str = eval { Geo::Cache::File->new( xml => slurp('t/data/modern.gpx') ) };
    is( $str && $str->count, 3, 'new( xml => $string )' );

    # Errors
    eval { Geo::Cache::File->new( input => 't/data/no-such-file.gpx' ) };
    like( $@, qr/^Geo::Cache::File: can't read t\/data\/no-such-file\.gpx/, 'missing file croaks' );
    eval { Geo::Cache::File->new( xml => '<html><body>nope</body></html>' ) };
    like( $@, qr/^Geo::Cache::File: not a GPX file/, 'non-GPX croaks' );
    eval { Geo::Cache::File->new( xml => '<gpx><wpt' ) };
    like( $@, qr/^Geo::Cache::File: bad XML/, 'broken XML croaks' );
    eval { Geo::Cache::File->new() };
    like( $@, qr/^Geo::Cache::File: need input or xml/, 'no arguments croaks' );

    # A plain GPX file with no caches is fine, just empty
    my $plain = eval {
        Geo::Cache::File->new( xml => '<gpx version="1.1" xmlns="http://www.topografix.com/GPX/1/1">'
              . '<wpt lat="38" lon="-84"><name>HOME</name></wpt></gpx>' );
    };
    is( $plain && $plain->count, 0, 'waypoints without cache data are not caches' );
}

# Building a cache by hand still works
{
    my $c = eval {
        require Geo::Cache;
        Geo::Cache->new( code => 'GCRB999', name => 'Hand made', lat => 38, lon => -84, difficulty => 2 );
    };
    is( $c && eval { $c->code }, 'GCRB999', 'new( code => ... )' );
    is( $c && eval { $c->name }, 'Hand made', 'new( name => ... )' );
    is( $c && eval { $c->terrain }, undef, 'unset fields are undef' );
    eval { Geo::Cache->new( code => 'GCRB999', nonsense => 1 ) };
    like( $@, qr/^Geo::Cache: unknown field 'nonsense'/, 'unknown fields croak' );
}

done_testing();
