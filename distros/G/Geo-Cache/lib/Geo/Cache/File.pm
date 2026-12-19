package Geo::Cache::File;
use strict;
use warnings;
use Carp qw(croak);
use XML::LibXML;
use Geo::Cache;
use Geo::Cache::Log;

our $VERSION = '0.28';

my %GPX_NS = (
    'http://www.topografix.com/GPX/1/0' => '1.0',
    'http://www.topografix.com/GPX/1/1' => '1.1',
);
my $GS_NS = qr{^https?://www\.groundspeak\.com/cache/(\d+(?:/\d+)*)/?$};

sub new {
    my ( $class, %args ) = @_;

    # Pocket Queries come from outside: no network, no external entities
    my %safe = ( no_network => 1, expand_entities => 0, load_ext_dtd => 0 );
    my $doc;
    if ( defined $args{input} ) {
        croak "Geo::Cache::File: can't read $args{input}" unless -f $args{input} && -r _;
        $doc = eval { XML::LibXML->load_xml( location => $args{input}, %safe ) }
          or croak "Geo::Cache::File: bad XML in $args{input}: " . _first_line($@);
    }
    elsif ( defined $args{xml} ) {
        $doc = eval { XML::LibXML->load_xml( string => $args{xml}, %safe ) }
          or croak 'Geo::Cache::File: bad XML: ' . _first_line($@);
    }
    else {
        croak 'Geo::Cache::File: need input or xml';
    }

    my $root = $doc->documentElement;
    croak 'Geo::Cache::File: not a GPX file' unless $root->localname eq 'gpx';

    my $self = bless {
        gpx_version => $root->getAttribute('version') // $GPX_NS{ $root->namespaceURI // '' },
        caches      => [],
        by_code     => {},
    }, ref($class) || $class;

    for my $wpt ( _kids( $root, 'wpt' ) ) {
        my $cache = $self->_cache_from_wpt($wpt) or next;
        push @{ $self->{caches} }, $cache;
        $self->{by_code}{ $cache->code } = $cache if defined $cache->code;
    }
    return $self;
}

sub gpx_version         { $_[0]{gpx_version} }
sub groundspeak_version { $_[0]{groundspeak_version} }
sub caches              { @{ $_[0]{caches} } }
sub count               { scalar @{ $_[0]{caches} } }
sub cache               { $_[0]{by_code}{ $_[1] } }

sub _cache_from_wpt {
    my ( $self, $wpt ) = @_;

    # <groundspeak:cache> sits in the <wpt> (GPX 1.0) or in <extensions> (1.1)
    my ($gs) = grep { ( $_->namespaceURI // '' ) =~ $GS_NS }
      _kids( $wpt, 'cache' ), map { _kids( $_, 'cache' ) } _kids( $wpt, 'extensions' );
    return unless $gs;

    if ( !defined $self->{groundspeak_version} ) {
        ( $self->{groundspeak_version} = ( $gs->namespaceURI =~ $GS_NS )[0] ) =~ tr{/}{.};
    }

    my ($link) = _kids( $wpt, 'link' );
    my %f = (
        code      => _text( $wpt, 'name' ),
        lat       => $wpt->getAttribute('lat'),
        lon       => $wpt->getAttribute('lon'),
        placed    => _text( $wpt, 'time' ),
        sym       => _text( $wpt, 'sym' ),
        url       => _text( $wpt, 'url' ) // ( $link ? $link->getAttribute('href') : undef ),
        id        => $gs->getAttribute('id'),
        available => _bool( $gs->getAttribute('available') ),
        archived  => _bool( $gs->getAttribute('archived') ),
        hint      => _text( $gs, 'encoded_hints' ),
    );
    $f{$_} = _text( $gs, $_ ) for qw(name placed_by owner type container difficulty terrain country state);
    if ( my ($owner) = _kids( $gs, 'owner' ) ) {
        $f{owner_id} = $owner->getAttribute('id');
    }
    for my $d (qw(short_description long_description)) {
        my ($el) = _kids( $gs, $d ) or next;
        $f{$d} = _text( $gs, $d );
        $f{"${d}_html"} = _bool( $el->getAttribute('html') );
    }
    delete $f{$_} for grep { !defined $f{$_} } keys %f;
    $f{logs} = [ map { _log($_) } map { _kids( $_, 'log' ) } _kids( $gs, 'logs' ) ];
    $f{attributes} = [
        map { +{ id => $_->getAttribute('id') + 0, inc => ( $_->getAttribute('inc') // 1 ) + 0, name => _trim( $_->textContent ) } }
        map { _kids( $_, 'attribute' ) } _kids( $gs, 'attributes' )
    ];
    $f{travelbugs} = [
        map { +{ id => $_->getAttribute('id') + 0, ref => $_->getAttribute('ref'), name => _text( $_, 'name' ) } }
        map { _kids( $_, 'travelbug' ) } _kids( $gs, 'travelbugs' )
    ];
    return Geo::Cache->new(%f);
}

sub _log {
    my $el = shift;
    my %f  = (
        id   => $el->getAttribute('id'),
        date => _text( $el, 'date' ),
        type => _text( $el, 'type' ),
    );
    if ( my ($finder) = _kids( $el, 'finder' ) ) {
        $f{finder}    = _text( $el, 'finder' );
        $f{finder_id} = $finder->getAttribute('id');
    }
    if ( my ($text) = _kids( $el, 'text' ) ) {
        $f{text}    = _text( $el, 'text' );
        $f{encoded} = _bool( $text->getAttribute('encoded') );
    }
    if ( my ($wpt) = _kids( $el, 'log_wpt' ) ) {
        $f{lat} = $wpt->getAttribute('lat');
        $f{lon} = $wpt->getAttribute('lon');
    }
    delete $f{$_} for grep { !defined $f{$_} } keys %f;
    return Geo::Cache::Log->new(%f);
}

# Child elements by local name, ignoring namespaces
sub _kids {
    my ( $el, $name ) = @_;
    return grep { $_->nodeType == XML_ELEMENT_NODE && $_->localname eq $name } $el->childNodes;
}

# Trimmed text of the first child element called $name; undef if there is none
sub _text {
    my ( $el, $name ) = @_;
    my ($kid) = _kids( $el, $name ) or return;
    return _trim( $kid->textContent );
}

sub _trim { ( my $t = shift ) =~ s/^\s+|\s+$//g; return $t }

sub _bool { defined $_[0] && lc $_[0] eq 'true' ? 1 : 0 }

sub _first_line { ( my $e = shift // '' ) =~ s/\n.*//s; return $e }

1;

__END__

=head1 NAME

Geo::Cache::File - Read a geocaching.com Pocket Query file

=head1 SYNOPSIS

    use Geo::Cache::File;
    my $pq = Geo::Cache::File->new( input => 'pocket-query.gpx' );
    printf "%d caches\n", $pq->count;
    for my $cache ( $pq->caches ) {
        printf "%s %s (%s/%s)\n", $cache->code, $cache->name,
            $cache->difficulty, $cache->terrain;
    }
    my $c = $pq->cache('GCB003');

=head1 DESCRIPTION

Reads the GPX files geocaching.com sends as Pocket Queries (GPX 1.0,
with C<< <groundspeak:cache> >> inside each C<< <wpt> >>), and GPX 1.1
files from apps such as c:geo and GSAK that put the same data inside
C<< <extensions> >>. Groundspeak cache schemas 1.0 and 1.0.1 both work.

Waypoints that have no cache data are skipped.

=head1 METHODS

=head2 new( input => $path ) or new( xml => $string )

Reads the file or string. Croaks with a message starting
C<Geo::Cache::File:> if the file can't be read, the XML is broken, or
it isn't GPX. The parser never touches the network or loads external
entities.

=head2 caches

All caches as L<Geo::Cache> objects, in file order.

=head2 count

How many caches there are.

=head2 cache( $code )

The cache with that GC code, or undef.

=head2 gpx_version

C<'1.0'> or C<'1.1'>.

=head2 groundspeak_version

The cache schema version, such as C<'1.0'> or C<'1.0.1'>. Undef when the
file has no caches.

=head1 SEE ALSO

L<Geo::Cache>, L<Geo::Gpx>

=head1 AUTHOR

Rich Bowen (rbowen@rcbowen.com)

=head1 LICENSE

Copyright 2004-2026 Rich Bowen. Licensed under the Apache License,
Version 2.0. See the LICENSE file.

=cut
