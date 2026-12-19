use strict;
use warnings;
use Test::More;

# Issue #3: logs, as Geo::Cache::Log objects, plus the questions a
# cacher asks of them: when was it last found, and has anyone failed
# to find it since?

{

    my $loaded = eval { require Geo::Cache::File; require Geo::Cache::Log; 1 };
    ok( $loaded, 'Geo::Cache::Log loads' );

    my $pq = Geo::Cache::File->new( input => 't/sample.gpx' );
    my $total = 0;
    $total += scalar( $_->logs ) for $pq->caches;
    is( $total, 484, '484 logs in the 2004 query' );

    my @logs = $pq->cache('GCB003')->logs;
    is( scalar @logs, 5, 'GCB003 has 5 logs' );
    isa_ok( $logs[0], 'Geo::Cache::Log' );
    is( $logs[0]->id,        2999021,               'id' );
    is( $logs[0]->date,      '2004-02-22T08:00:00', 'date is the raw string' );
    is( $logs[0]->type,      'Found it',            'type' );
    is( $logs[0]->finder,    'ICQ Cache Crew',      'finder' );
    is( $logs[0]->finder_id, 165788,                'finder_id' );
    like( $logs[0]->text, qr/^19:50\n\nKept walking/, 'text keeps its line breaks' );
    ok( !$logs[0]->encoded, 'not encoded' );
    is( $logs[0]->lat, undef, 'no log coordinates' );
    is( $logs[2]->type, 'Write note', 'logs stay in file order' );

    # The 2004 file has one log with coordinates
    my ($with_wpt) = grep { defined $_->lat } $pq->cache('GC296B')->logs;
    is( $with_wpt && $with_wpt->lat, 38.7539,   'log_wpt lat' );
    is( $with_wpt && $with_wpt->lon, -88.073267, 'log_wpt lon' );

    # Dates as DateTime objects
  SKIP: {
        skip 'DateTime::Format::ISO8601 is not installed', 3
          unless eval { require DateTime::Format::ISO8601; 1 };
        my $dt = $logs[0]->datetime;
        isa_ok( $dt, 'DateTime', 'datetime()' );
        is( $dt && $dt->ymd, '2004-02-22', 'datetime() ymd' );
        my $m = Geo::Cache::File->new( input => 't/data/modern.gpx' );
        is( ( $m->cache('GCRB001')->logs )[0]->datetime->time_zone->name, 'UTC', 'a Z date is UTC' );
    }

    # Questions about the logs
    my $m = Geo::Cache::File->new( input => 't/data/modern.gpx' );
    my $a = $m->cache('GCRB001');
    my $found = $a->last_found;
    isa_ok( $found, 'Geo::Cache::Log', 'last_found()' );
    is( $found && $found->id, 900000001, 'last_found() skips the DNFs' );
    is( $a->recent_dnfs, 2, "two Didn't find it logs since the last find" );
    my ($encoded) = grep { $_->encoded } $a->logs;
    is( $encoded && $encoded->text, 'Purpxrq haqre gur ebpx.', 'encoded text is returned as written' );

    my $w = $m->cache('GCRB002');
    is( $w->last_found->finder, 'Werewolf Watcher', 'a note after the find does not hide it' );
    is( $w->recent_dnfs, 0, 'no DNFs since the last find' );

    my $f = $m->cache('GCRB003');
    is( $f->last_found,  undef, 'never found: last_found() is undef' );
    is( $f->recent_dnfs, 0,     'never found and no DNFs' );

    my $x = Geo::Cache::File->new( input => 't/data/gpx11.gpx' );
    is_deeply( [ $x->cache('GCRB004')->logs ], [], 'no logs is an empty list' );

    # These count as finds, too
    for my $type ( 'Found it', 'Attended', 'Webcam Photo Taken' ) {
        ok( Geo::Cache::Log->new( type => $type )->is_find, "$type is a find" );
    }
    ok( !Geo::Cache::Log->new( type => 'Write note' )->is_find, 'Write note is not a find' );
}

done_testing();
