##----------------------------------------------------------------------------
## HTML Object - ~/lib/HTML/Lite.pm
## Version v0.1.1
## Copyright(c) 2026 DEGUEST Pte. Ltd.
## Author: Jacques Deguest <jack@deguest.jp>
## Created 2026/12/23
## Modified 2026/12/23
## All rights reserved
##
## This program is free software; you can redistribute  it  and/or  modify  it
## under the same terms as Perl itself.
##----------------------------------------------------------------------------
package HTML::Lite;
BEGIN
{
    use v5.16.0;
    use strict;
    use warnings;
    use warnings::register;
    use parent qw( Module::Generic );
    use Digest::SHA ();
    use Encode ();
    use HTML::Parser 3.87;
    use HTML::Entities ();
    use Scalar::Util qw( blessed reftype );
    # Node records contain the tag, start, end of opening tag, start of closing
    # tag, end of closing tag, parent index and attribute token positions.
    use constant
    {
        TAG         => 0,
        START       => 1,
        OPEN_END    => 2,
        CLOSE_START => 3,
        NODE_END    => 4,
        PARENT      => 5,
        TOKENS      => 6,
    };
    our $VERSION = 'v0.1.1';
};

my %void = map { $_ => 1 } qw( area base br col embed hr img input link meta param source track wbr );
my %raw  = map { $_ => 1 } qw( script style xmp iframe noembed noframes plaintext );

sub new
{
    my( $class, $template ) = @_;
    if( defined( $template ) )
    {
        unless( blessed( $template ) && $template->isa( 'HTML::Lite::Template' ) && reftype( $template ) eq 'HASH' &&
            defined( $template->{source} ) && ref( $template->{nodes} ) eq 'ARRAY' &&
            ref( $template->{texts} ) eq 'ARRAY' && ref( $template->{tags} ) eq 'HASH' )
        {
            return( $class->error( "Expected an HTML::Lite::Template." ) );
        }
    }
    return( bless( { template => $template, attrs => {}, text => {}, removed => {}, before => {}, generation => 0 } => ( ref( $class ) || $class ) ) );
}

sub as_string
{
    my $self = shift( @_ );
    $self->clear_error if( $self->{error} );
    return( $self->_render );
}

sub checksum
{
    my( $class, $html ) = @_;
    $class->clear_error if( ref( $class ) && $class->{error} );
    my $source = $class->_encode( $html );
    return( $class->pass_error ) if( !defined( $source ) );
    return( Digest::SHA::sha256_hex( $source ) );
}

sub compile
{
    my( $class, $html, $opts ) = @_;
    $class->clear_error if( ref( $class ) && $class->{error} );
    my $allow_unmatched_html_end = 0;
    if( defined( $opts ) )
    {
        return( $class->error( "Expected a hash reference for compile options." ) ) if( ref( $opts ) ne 'HASH' );
        foreach my $name ( keys( %$opts ) )
        {
            return( $class->error( "Unsupported compile option: $name" ) ) if( $name ne 'allow_unmatched_html_end' );
        }
        if( exists( $opts->{allow_unmatched_html_end} ) )
        {
            my $value = $opts->{allow_unmatched_html_end};
            if( !defined( $value ) || ref( $value ) || $value !~ /\A[01]\z/ )
            {
                return( $class->error( "allow_unmatched_html_end must be 0 or 1." ) );
            }
            $allow_unmatched_html_end = $value;
        }
    }
    my $source = $class->_encode( $html );
    return( $class->pass_error ) if( !defined( $source ) );
    my @events;
    # Array handlers accumulate only the requested fields in XS. They avoid
    # invoking a Perl subroutine for each token and do not decode attributes.
    my $p = HTML::Parser->new(
        api_version => 3,
        empty_element_tags => 1,
        start_h => [ \@events, 'event,tagname,offset,offset_end,tokenpos' ],
        end_h => [ \@events, 'event,tagname,offset,offset_end,undef' ],
        text_h => [ \@events, 'event,is_cdata,offset,offset_end,undef' ],
    );
    $p->parse( $source );
    $p->eof;
    my( @nodes, @stack, @texts, %tags );
    my $last = 0;
    foreach my $event ( @events )
    {
        my( $type, $tag, $start, $end, $tokens ) = @$event;
        if( $start < $last || $end < $start || $end > length( $source ) )
        {
            return( $class->error( "Invalid or overlapping parser offsets at byte $start." ) );
        }
        $last = $end;
        if( $type eq 'text' )
        {
            push( @texts, [ $stack[-1], $start, $end, $tag ] ) if( @stack && $end > $start );
            next;
        }
        if( $type eq 'start' )
        {
            return( $class->error( "Unsupported tag name at byte $start." ) ) if( $tag !~ /\A[a-z][a-z0-9:-]*\z/ );
            return( $class->error( "Foreign content is not supported: <$tag>." ) ) if( $tag eq 'svg' || $tag eq 'math' );
            return( $class->error( "Plaintext is not supported." ) ) if( $tag eq 'plaintext' );
            if( !$tokens || @$tokens < 2 || ( @$tokens - 2 ) % 4 || substr( $source, $end - 1, 1 ) ne '>' )
            {
                return( $class->error( "Invalid opening tag at byte $start." ) );
            }
            my $self_closed = substr( $source, $end - 2, 2 ) eq '/>';
            if( $self_closed && @$tokens > 2 )
            {
                my( $pos, $len ) = @$tokens[ -2, -1 ];
                # In HTML, a slash immediately after an unquoted value belongs
                # to that value. The parser's XML-style option would strip it.
                if( $pos && $pos + $len == $end - $start - 2 && ( !$len || substr( $source, $start + $pos, 1 ) !~ /['"]/ ) )
                {
                    return( $class->error( "Ambiguous unquoted value before /> at byte $start." ) );
                }
            }
            return( $class->error( "Non-void element <$tag/> is not supported." ) ) if( $self_closed && !$void{ $tag } );
            my $id = scalar( @nodes );
            push( @nodes, [ $tag, $start, $end, $end, $end, $stack[-1], $tokens ] );
            push( @{ $tags{ $tag } }, $id );
            push( @stack, $id ) if( !$void{$tag} );
        }
        elsif( $type eq 'end' )
        {
            # A synthetic end event for an explicitly self-closing void tag
            # has zero width. No other synthetic closure is accepted.
            if( $start == $end )
            {
                my $n = $nodes[-1];
                if( $n && $void{ $tag } && $n->[TAG] eq $tag && $n->[OPEN_END] == $start && substr( $source, $start - 2, 2 ) eq '/>' )
                {
                    next;
                }
                return( $class->error( "Unexpected synthetic closing tag </$tag> at byte $start." ) );
            }
            # A source fragment may receive its opening html tag from an SSI
            # include. Only an explicitly authorised terminal closing html
            # tag without an indexed opening html tag is permitted.
            if( $allow_unmatched_html_end && !@stack && $tag eq 'html' && !exists( $tags{html} ) )
            {
                if( substr( $source, $start, $end - $start ) =~ m{\A</html[ \t\r\n\f]*>\z}i &&
                    substr( $source, $end ) =~ /\A[ \t\r\n\f]*\z/ )
                {
                    next;
                }
            }
            if( !@stack || $nodes[ $stack[-1] ]->[ TAG ] ne $tag )
            {
                return( $class->error( "Unexpected closing tag </$tag> at byte $start." ) );
            }
            my $n = $nodes[ pop( @stack ) ];
            $n->[CLOSE_START] = $start;
            $n->[NODE_END] = $end;
        }
    }
    if( @stack )
    {
        my $tag = $nodes[ $stack[-1] ]->[TAG];
        return( $class->error( "Unclosed element <$tag>." ) );
    }
    return( bless( { source => $source, nodes => \@nodes, texts => \@texts, tags => \%tags } => 'HTML::Lite::Template' ) );
}

sub getElementById
{
    my( $self, $value ) = @_;
    $self->clear_error if( $self->{error} );
    return( $self->error( "An id is required." ) ) if( !defined( $value ) || ref( $value ) );
    my $found = $self->_query( [ undef, [ [ id => $value ] ] ], 1 ) || return( $self->pass_error );
    return( $found->[0] );
}

sub parse_data
{
    my( $self, $html, $opts ) = @_;
    $self->clear_error if( $self->{error} );
    my $template = $self->compile( $html, $opts ) || return( $self->pass_error );
    $self->{template} = $template;
    $self->{attrs} = {};
    $self->{text} = {};
    $self->{removed} = {};
    $self->{before} = {};
    $self->{generation}++;
    return( $self );
}

sub parse_file
{
    my( $self, $file, $opts ) = @_;
    $self->clear_error if( $self->{error} );
    if( !defined( $file ) || ref( $file ) || !length( $file ) )
    {
        return( $self->error( "A file name is required." ) );
    }
    open( my $fh, '<:raw', $file ) || return( $self->error( "Unable to open $file: $!" ) );
    my $bytes = '';
    while(1)
    {
        my $n = read( $fh, my $chunk, 65536 );
        if( !defined( $n ) )
        {
            my $err = "$!";
            close( $fh );
            return( $self->error( "Unable to read $file: $err" ) );
        }
        last if( !$n );
        $bytes .= $chunk;
    }
    close( $fh ) || return( $self->error( "Unable to close $file: $!" ) );
    my $html = $self->_decode( $bytes );
    return( $self->pass_error ) if( !defined( $html ) );
    return( $self->parse_data( $html, $opts ) );
}

sub querySelector
{
    my( $self, $selector ) = @_;
    $self->clear_error if( $self->{error} );
    my $spec = $self->_selector( $selector ) || return( $self->pass_error );
    my $found = $self->_query( $spec, 1 ) || return( $self->pass_error );
    return( $found->[0] );
}

sub querySelectorAll
{
    my( $self, $selector ) = @_;
    $self->clear_error if( $self->{error} );
    my $spec = $self->_selector( $selector ) || return( $self->pass_error );
    return( $self->_query( $spec, 0 ) );
}

sub _apply
{
    my( $self, $source, $patches, $from, $to ) = @_;
    $from //= 0;
    $to //= length( $source );
    my @parts;
    my $pos = $from;
    foreach my $patch ( sort { $a->[0] <=> $b->[0] || $a->[1] <=> $b->[1] } @$patches )
    {
        my( $start, $end, $replacement ) = @$patch;
        if( $start < $pos || $end < $start || $end > $to )
        {
            return( $self->error( "Invalid or overlapping HTML modification." ) );
        }
        push( @parts, substr( $source, $pos, $start - $pos ), $replacement );
        $pos = $end;
    }
    push( @parts, substr( $source, $pos, $to - $pos ) );
    return( join( '', @parts ) );
}

sub _attr_records
{
    my( $template, $id, $name ) = @_;
    my $n = $template->{nodes}->[$id];
    my $tokens = $n->[TOKENS];
    my $source = $template->{source};
    my $start = $n->[START];
    my @records;
    for( my $i = 2; $i < @$tokens; $i += 4 )
    {
        my( $p, $len, $v, $vlen ) = @$tokens[ $i .. $i + 3 ];
        next if( lc( substr( $source, $start + $p, $len ) ) ne $name );
        push( @records, [ $p, $len, $v, $vlen ] );
    }
    return( \@records );
}

sub _base_attr
{
    my( $self, $template, $id, $name ) = @_;
    my $r = _attr_records( $template, $id, $name )->[0] || return( 1, undef );
    return( 1, '' ) if( !$r->[2] || !$r->[3] );
    my $n = $template->{nodes}->[$id];
    my $value = substr( $template->{source}, $n->[START] + $r->[2], $r->[3] );
    $value = substr( $value, 1, length( $value ) - 2 ) if( $value =~ /\A['"]/ );
    $value = $self->_decode( $value );
    return( $self->pass_error ) if( !defined( $value ) );
    return( 1, scalar( HTML::Entities::decode_entities( $value ) ) );
}

sub _decode
{
    my( $self, $bytes ) = @_;
    # FB_QUIET leaves the unprocessed octets in the local copy.
    # This makes a malformed UTF-8 sequence detectable without an exception.
    my $value = Encode::decode( 'UTF-8', $bytes, Encode::FB_QUIET() );
    return( $self->error( "Invalid UTF-8 byte sequence." ) ) if( length( $bytes ) );
    return( $value );
}

sub _encode
{
    my( $self, $value ) = @_;
    return( $self->error( "Expected a decoded character string." ) ) if( !defined( $value ) || ref( $value ) );
    return( $self->error( "NUL is not supported in HTML source or replacement text." ) ) if( index( $value, "\0" ) >= 0 );
    # FB_QUIET leaves any invalid Unicode characters in the local copy.
    my $bytes = Encode::encode( 'UTF-8', $value, Encode::FB_QUIET() );
    return( $self->error( "Invalid Unicode character in HTML source or replacement text." ) ) if( length( $value ) );
    return( $bytes );
}

sub _get_attr
{
    my( $self, $id, $name ) = @_;
    if( exists( $self->{attrs}->{$id} ) && exists( $self->{attrs}->{$id}->{$name} ) )
    {
        return( 1, $self->{attrs}->{$id}->{$name} );
    }
    return( $self->_base_attr( $self->{template}, $id, $name ) );
}

sub _name
{
    my( $self, $name ) = @_;
    if( !defined( $name ) || ref( $name ) || $name !~ /\A[A-Za-z_:][A-Za-z0-9_.:-]*\z/ )
    {
        return( $self->error( "Unsupported attribute name." ) );
    }
    return( lc( $name ) );
}

sub _node
{
    my( $self, $id ) = @_;
    # Element handles need a hash to retain their Module::Generic error state.
    # The compact index records themselves remain ordinary arrays.
    return( bless( { document => $self, id => $id, generation => $self->{generation} } => 'HTML::Lite::Element' ) );
}

sub _opening_tag
{
    my( $self, $id ) = @_;
    my $template = $self->{template};
    my $n = $template->{nodes}->[$id];
    my $open = substr( $template->{source}, $n->[START], $n->[OPEN_END] - $n->[START] );
    my( @patches, @add );
    foreach my $name ( sort keys %{ $self->{attrs}->{$id} } )
    {
        my $value = $self->{attrs}->{$id}->{$name};
        my $encoded;
        if( defined( $value ) )
        {
            $encoded = $self->_encode( HTML::Entities::encode_entities( $value, '<>&"' ) );
            return( $self->pass_error ) if( !defined( $encoded ) );
        }
        my $records = _attr_records( $template, $id, $name );
        if( !@$records )
        {
            push( @add, qq{ $name="$encoded"} ) if( defined( $encoded ) );
            next;
        }
        foreach my $r ( @$records )
        {
            my( $p, $len, $v, $vlen ) = @$r;
            my $replacement = defined( $encoded ) ? substr( $open, $p, $len ) . qq{="$encoded"} : '';
            push( @patches, [ $p, $v ? $v + $vlen : $p + $len, $replacement ] );
            # An HTML parser uses the first occurrence of a duplicate
            # attribute. Remove the others when editing that attribute.
            $encoded = undef;
        }
    }
    if( @add )
    {
        my $pos = length( $open ) - ( substr( $open, -2 ) eq '/>' ? 2 : 1 );
        push( @patches, [ $pos, $pos, join( '', @add ) ] );
    }
    return( $self->_apply( $open, \@patches ) );
}

sub _query
{
    my( $self, $selector, $first, $scope ) = @_;
    my $template = $self->_template || return( $self->pass_error );
    my( $tag, $conditions ) = @$selector;
    my $nodes = $template->{nodes};
    # Nodes are indexed in source order, so the scope is a contiguous range.
    my $limit = defined( $scope ) ? $nodes->[$scope]->[NODE_END] : undef;
    my $ids;
    # Cache the immutable id index only when id-based lookup is requested.
    my( $id_condition ) = grep { $_->[0] eq 'id' && defined( $_->[1] ) } @$conditions;
    if( $id_condition )
    {
        unless( exists( $template->{ids} ) )
        {
            my %ids;
            for( my $i = 0; $i < @$nodes; $i++ )
            {
                my( $ok, $value ) = $self->_base_attr( $template, $i, 'id' );
                return( $self->pass_error ) if( !$ok );
                push( @{ $ids{$value} }, $i ) if( defined( $value ) );
            }
            $template->{ids} = \%ids;
        }
        my %candidates = map { $_ => 1 } @{ $template->{ids}->{$id_condition->[1]} || [] };
        foreach my $i ( keys %{ $self->{attrs} } )
        {
            $candidates{$i} = 1 if( exists( $self->{attrs}->{$i}->{id} ) );
        }
        $ids = [ sort { $a <=> $b } keys( %candidates ) ];
    }
    elsif( defined( $tag ) )
    {
        $ids = $template->{tags}->{$tag} || [];
    }
    elsif( defined( $scope ) )
    {
        $ids = [];
        for( my $i = $scope + 1; $i < @$nodes && $nodes->[$i]->[START] < $limit; $i++ )
        {
            push( @$ids, $i );
        }
    }
    else
    {
        $ids = [ 0 .. $#$nodes ];
    }
    my @found;
    NODE: foreach my $id ( @$ids )
    {
        if( defined( $scope ) )
        {
            next if( $id <= $scope );
            last if( $nodes->[$id]->[START] >= $limit );
        }
        next if( defined( $tag ) && $nodes->[$id]->[TAG] ne $tag );
        next if( !$self->_visible( $id ) );
        foreach my $condition ( @$conditions )
        {
            my( $name, $value, $word ) = @$condition;
            my( $ok, $attr ) = $self->_get_attr( $id, $name );
            return( $self->pass_error ) if( !$ok );
            next NODE if( !defined( $attr ) );
            if( defined( $value ) )
            {
                if( $word )
                {
                    next NODE if( !grep { $_ eq $value } split( /[\x09\x0A\x0C\x0D\x20]+/, $attr ) );
                }
                elsif( $attr ne $value )
                {
                    next NODE;
                }
            }
        }
        push( @found, $self->_node( $id ) );
        last if( $first );
    }
    return( \@found );
}

sub _render
{
    my( $self, $scope ) = @_;
    my $template = $self->_template || return( $self->pass_error );
    my $nodes = $template->{nodes};
    my( $from, $to ) = defined( $scope )
        ? @{ $nodes->[$scope] }[ START, NODE_END ]
        : ( 0, length( $template->{source} ) );
    my @patches;
    my %changed = map { $_ => 1 } ( keys( %{ $self->{attrs} } ), keys( %{ $self->{text} } ),
        keys( %{ $self->{removed} } ), keys( %{ $self->{before} } ) );
    foreach my $id ( keys( %changed ) )
    {
        my $n = $nodes->[$id];
        if( defined( $scope ) && ( $id < $scope || $n->[START] >= $to ) )
        {
            next;
        }
        # An insertion before a removed element is its sibling, not its child.
        # Both removal and insertion patches are suppressed by ancestor edits.
        next if( !$self->_visible( $id, 1 ) );
        if( exists( $self->{before}->{$id} ) && ( !defined( $scope ) || $id != $scope ) )
        {
            push( @patches, [ $n->[START], $n->[START], $self->{before}->{$id} ] );
        }
        if( exists( $self->{removed}->{$id} ) )
        {
            push( @patches, [ $n->[START], $n->[NODE_END], '' ] );
            next;
        }
        if( exists( $self->{attrs}->{$id} ) )
        {
            my $open = $self->_opening_tag( $id );
            return( $self->pass_error ) if( !defined( $open ) );
            push( @patches, [ $n->[START], $n->[OPEN_END], $open ] );
        }
        if( exists( $self->{text}->{$id} ) )
        {
            my $bytes = $self->_encode( HTML::Entities::encode_entities( $self->{text}->{$id}, '<>&' ) );
            return( $self->pass_error ) if( !defined( $bytes ) );
            push( @patches, [ $n->[OPEN_END], $n->[CLOSE_START], $bytes ] );
        }
    }
    my $source = $self->_apply( $template->{source}, \@patches, $from, $to );
    return( $self->pass_error ) if( !defined( $source ) );
    return( $self->_decode( $source ) );
}

sub _selector
{
    my( $self, $sel ) = @_;
    if( !defined( $sel ) || ref( $sel ) || !length( $sel ) )
    {
        return( $self->error( "A selector is required." ) );
    }
    my( $tag, @conditions );
    pos( $sel ) = 0;
    $tag = lc( $1 ) if( $sel =~ /\G([A-Za-z][A-Za-z0-9-]*)/gc );
    $sel =~ /\G\*/gc if( !defined( $tag ) );
    while( pos( $sel ) < length( $sel ) )
    {
        if( $sel =~ /\G#([A-Za-z0-9_-]+)/gc )
        {
            push( @conditions, [ id => $1 ] );
        }
        elsif( $sel =~ /\G\.([A-Za-z0-9_-]+)/gc )
        {
            push( @conditions, [ class => $1, 1 ] );
        }
        elsif( $sel =~ /\G\[([A-Za-z_:][A-Za-z0-9_.:-]*)(?:[ \t]*=[ \t]*(?:"([^"\\]*)"|'([^'\\]*)'|([A-Za-z0-9_-]+)))?[ \t]*\]/gc )
        {
            push( @conditions, [ lc( $1 ), $2 // $3 // $4 ] );
        }
        else
        {
            return( $self->error( "Unsupported selector: $sel" ) );
        }
    }
    return( [ $tag, \@conditions ] );
}

sub _template
{
    my $self = shift( @_ );
    return( $self->{template} || $self->error( "No HTML document has been parsed." ) );
}

sub _text_content
{
    my( $self, $id ) = @_;
    return( $self->{text}->{$id} ) if( exists( $self->{text}->{$id} ) );
    my $template = $self->{template};
    my $n = $template->{nodes}->[$id];
    my @parts;
    foreach my $t ( @{ $template->{texts} } )
    {
        my( $parent, $start, $end, $cdata ) = @$t;
        next if( $start < $n->[OPEN_END] || $end > $n->[CLOSE_START] );
        next if( !$self->_visible( $parent ) || exists( $self->{text}->{$parent} ) );
        my $value = $self->_decode( substr( $template->{source}, $start, $end - $start ) );
        return( $self->pass_error ) if( !defined( $value ) );
        # Match HTML::Parser's dtext entity expansion, including recognised
        # prefixes of longer names. Attribute values use the non-prefix mode.
        HTML::Entities::_decode_entities( $value, \%HTML::Entities::entity2char, 1 ) if( !$cdata );
        push( @parts, [ $start, $value ] );
    }
    foreach my $child ( keys %{ $self->{text} } )
    {
        next if( !$self->_visible( $child ) );
        my $c = $template->{nodes}->[$child];
        next if( $c->[START] < $n->[OPEN_END] || $c->[NODE_END] > $n->[CLOSE_START] );
        push( @parts, [ $c->[OPEN_END], $self->{text}->{$child} ] );
    }
    return( join( '', map { $_->[1] } sort { $a->[0] <=> $b->[0] } @parts ) );
}

sub _visible
{
    my( $self, $id, $ignore_removal ) = @_;
    return(0) if( !$ignore_removal && exists( $self->{removed}->{$id} ) );
    my $nodes = $self->{template}->{nodes};
    while( defined( $id = $nodes->[$id]->[PARENT] ) )
    {
        return(0) if( exists( $self->{removed}->{$id} ) || exists( $self->{text}->{$id} ) );
    }
    return(1);
}

# NOTE: HTML::Lite::Template
package HTML::Lite::Template;
use strict;
use warnings;
use warnings::register;
use parent qw( Module::Generic );

sub checksum
{
    my $self = shift( @_ );
    $self->clear_error if( $self->{error} );
    return( $self->error( "No HTML template has been compiled." ) ) if( !defined( $self->{source} ) );
    return( Digest::SHA::sha256_hex( $self->{source} ) );
}

sub document
{
    my $self = shift( @_ );
    $self->clear_error if( $self->{error} );
    return( $self->error( "No HTML template has been compiled." ) ) if( !defined( $self->{source} ) );
    my $doc = HTML::Lite->new( $self ) || return( $self->pass_error( HTML::Lite->error ) );
    return( $doc );
}

# NOTE: HTML::Lite::Element
package HTML::Lite::Element;
use strict;
use warnings;
use warnings::register;
use parent qw( Module::Generic );

sub getAttribute
{
    my( $self, $name ) = @_;
    $self->clear_error if( $self->{error} );
    my( $doc, $id ) = $self->_context;
    return( $self->pass_error ) if( !$doc );
    $name = HTML::Lite::_name( $self, $name );
    return( $self->pass_error ) if( !defined( $name ) );
    my( $ok, $value ) = $doc->_get_attr( $id, $name );
    return( $self->pass_error( $doc->error ) ) if( !$ok );
    return( $value );
}

sub hasAttribute
{
    my( $self, $name ) = @_;
    my $value = $self->getAttribute( $name );
    return( $self->pass_error ) if( !defined( $value ) && $self->{error} );
    return( defined( $value ) ? 1 : 0 );
}

sub insertHTMLBefore
{
    my( $self, $html ) = @_;
    $self->clear_error if( $self->{error} );
    my( $doc, $id ) = $self->_context;
    return( $self->pass_error ) if( !$doc );
    my $bytes = HTML::Lite::_encode( $self, $html );
    return( $self->pass_error ) if( !defined( $bytes ) );
    # Store trusted fragments as octets in call order. They are not indexed.
    $doc->{before}->{$id} .= $bytes if( length( $bytes ) );
    return( $self );
}

sub outerHTML
{
    my $self = shift( @_ );
    $self->clear_error if( $self->{error} );
    return( $self->error( "outerHTML() is read-only." ) ) if( @_ );
    my( $doc, $id ) = $self->_context;
    return( $self->pass_error ) if( !$doc );
    my $html = $doc->_render( $id );
    return( $self->pass_error( $doc->error ) ) if( !defined( $html ) );
    return( $html );
}

sub parentNode
{
    my $self = shift( @_ );
    $self->clear_error if( $self->{error} );
    my( $doc, $id ) = $self->_context;
    return( $self->pass_error ) if( !$doc );
    my $parent = $doc->{template}->{nodes}->[$id]->[HTML::Lite::PARENT];
    return( defined( $parent ) ? $doc->_node( $parent ) : undef );
}

sub querySelector
{
    my( $self, $selector ) = @_;
    $self->clear_error if( $self->{error} );
    my( $doc, $id ) = $self->_context;
    return( $self->pass_error ) if( !$doc );
    my $spec = HTML::Lite::_selector( $self, $selector ) || return( $self->pass_error );
    my $found = $doc->_query( $spec, 1, $id ) || return( $self->pass_error( $doc->error ) );
    return( $found->[0] );
}

sub querySelectorAll
{
    my( $self, $selector ) = @_;
    $self->clear_error if( $self->{error} );
    my( $doc, $id ) = $self->_context;
    return( $self->pass_error ) if( !$doc );
    my $spec = HTML::Lite::_selector( $self, $selector ) || return( $self->pass_error );
    my $found = $doc->_query( $spec, 0, $id ) || return( $self->pass_error( $doc->error ) );
    return( $found );
}

sub remove
{
    my $self = shift( @_ );
    $self->clear_error if( $self->{error} );
    my( $doc, $id ) = $self->_context;
    return( $self->pass_error ) if( !$doc );
    $doc->{removed}->{$id} = 1;
    return( $self );
}

sub removeAttribute
{
    my( $self, $name ) = @_;
    $self->clear_error if( $self->{error} );
    my( $doc, $id ) = $self->_context;
    return( $self->pass_error ) if( !$doc );
    $name = HTML::Lite::_name( $self, $name );
    return( $self->pass_error ) if( !defined( $name ) );
    $doc->{attrs}->{$id}->{$name} = undef;
    return( $self );
}

sub setAttribute
{
    my( $self, $name, $value ) = @_;
    $self->clear_error if( $self->{error} );
    my( $doc, $id ) = $self->_context;
    return( $self->pass_error ) if( !$doc );
    $name = HTML::Lite::_name( $self, $name );
    return( $self->pass_error ) if( !defined( $name ) );
    my $bytes = HTML::Lite::_encode( $self, $value );
    return( $self->pass_error ) if( !defined( $bytes ) );
    $doc->{attrs}->{$id}->{$name} = $value;
    return( $self );
}

sub tag
{
    my $self = shift( @_ );
    $self->clear_error if( $self->{error} );
    my( $doc, $id ) = $self->_context;
    return( $self->pass_error ) if( !$doc );
    return( $doc->{template}->{nodes}->[$id]->[HTML::Lite::TAG] );
}

sub textContent
{
    my $self = shift( @_ );
    $self->clear_error if( $self->{error} );
    my( $doc, $id ) = $self->_context;
    return( $self->pass_error ) if( !$doc );
    if( !@_ )
    {
        my $value = $doc->_text_content( $id );
        return( $self->pass_error( $doc->error ) ) if( !defined( $value ) );
        return( $value );
    }
    my $tag = $doc->{template}->{nodes}->[$id]->[HTML::Lite::TAG];
    return( $self->error( "Cannot replace text in <$tag>." ) ) if( $void{ $tag } || $raw{ $tag } );
    my $value = shift( @_ );
    my $bytes = HTML::Lite::_encode( $self, $value );
    return( $self->pass_error ) if( !defined( $bytes ) );
    $doc->{text}->{$id} = $value;
    return( $self );
}

sub _context
{
    my $self = shift( @_ );
    my( $doc, $id, $generation ) = @$self{ qw( document id generation ) };
    return( $self->error( "No HTML document is associated with this node." ) ) if( !$doc );
    if( $generation != $doc->{generation} )
    {
        return( $self->error( "This node belongs to an earlier document." ) );
    }
    return( $self->error( "This node has been removed by a text replacement or remove()." ) ) if( !$doc->_visible( $id ) );
    return( $doc, $id );
}

1;
# NOTE: POD
__END__

=encoding utf-8

=head1 NAME

HTML::Lite - Source-oriented HTML indexing and simple deferred editing (experimental)

=head1 SYNOPSIS

    use HTML::Lite;

    my $doc = HTML::Lite->new->parse_file( 'invoice.html' );
    my $node = $doc->getElementById( 'number' );
    $node->textContent( 'INV-123' );
    $doc->querySelector( 'img#qr' )->setAttribute( src => 'qr.png' );
    my $html = $doc->as_string;

    my $template = HTML::Lite->compile( $decoded_html );
    my $invoice = $template->document;
    $invoice->getElementById( 'number' )->textContent( 'INV-124' );
    my $other_invoice = $template->document;

    # Compile a row template once, then edit independent row documents.
    my $anchor = $invoice->querySelector( 'tr.template' );
    my $row_template = HTML::Lite->compile( $anchor->outerHTML );
    foreach my $name ( @names )
    {
        my $row_doc = $row_template->document;
        my $row = $row_doc->querySelector( 'tr' );
        $row->querySelector( 'td.name' )->textContent( $name );
        $anchor->insertHTMLBefore( $row->outerHTML );
    }
    $anchor->remove;
    my $rendered_invoice = $invoice->as_string;

=head1 DESCRIPTION

This proof of concept uses HTML::Parser to index source positions and parent relations. Index records are compact arrays. Element objects are created only when requested.

A compiled template shares its source and indices across independent documents. The source is held as UTF-8 octets; all public HTML and value strings are decoded Perl character strings. Files must contain valid UTF-8.

Changes are kept separately and applied in source order on serialisation.
Unmodified regions retain their original bytes, including comments and SSI directives. Insertions and removals are stored in the document, not in the shared template.

Inserted fragments are opaque. They are included in serialisation, but are not indexed, returned by selectors or included in C<textContent()> until the rendered HTML is explicitly parsed into a new document. Only insert trusted markup; use C<textContent()> and C<setAttribute()> for dynamic values.

This is not a browser DOM or an HTML validator or sanitiser. The intended input is controlled, explicitly balanced HTML templates. HTML5 tree construction, implicit closing tags, SVG, MathML, indexed arbitrary markup insertion, CSS escape sequences and complex selectors are outside the scope of this prototype. Do not use this module to sanitise untrusted HTML or to validate URL, CSS or JavaScript contexts.

=head1 DOCUMENT METHODS

=head2 as_string

Returns the edited HTML as a decoded character string without changing the compiled template. Calling it repeatedly returns the same result.

=head2 checksum

Class method. Takes a decoded HTML string and returns the SHA-256 hex digest of its UTF-8 representation.

=head2 compile

Class method. Returns an HTML::Lite::Template from a decoded HTML string.
The template can be cached by the caller. Do not mutate its internal representation.

An optional second argument is a hash reference of compile options. The option C<allow_unmatched_html_end> defaults to 0. Set it to 1 only for a controlled source fragment whose opening html tag is supplied externally, for example by an SSI header:

    my $template = HTML::Lite->compile( $html, { allow_unmatched_html_end => 1 } );

This permits a single terminal C<< </html> >> (literal closing tag followed by optional HTML whitespace) when there is no indexed opening html tag and the element stack is empty. The closing tag is retained in the source but not indexed. It does not permit other unmatched tags, mismatched nesting or arbitrary fragments.

=head2 getElementById

Returns the first currently visible element with the given id, or undef.

=head2 new

Creates an empty document, or a document sharing the supplied compiled HTML::Lite::Template. Each document has independent modifications.

=head2 parse_data

Compiles a decoded character string and replaces the current document only after successful compilation. Accepts the optional compile options hash reference. Returns the document. Existing element handles become invalid after a successful parse.

=head2 parse_file

Reads a local file as strict UTF-8 and calls parse_data, passing along the optional compile options hash reference. Returns the document.

=head2 querySelector

Returns the first matching element in source order, or undef.

=head2 querySelectorAll

Returns an ordinary array reference of matching elements in source order.
Supports a single compound selector consisting of a tag or C<*>, optional ids, classes, attribute presence and literal attribute equality. CSS combinators, selector lists, pseudo-classes and escapes are not supported and are reported as errors. Selector attribute values are decoded characters.

=head1 TEMPLATE METHODS

=head2 checksum

Returns the SHA-256 digest of the stored source.

=head2 document

Creates an independent document sharing the template and its internal lookup indices. Cache ownership and eviction are the caller's responsibility.

=head1 ELEMENT METHODS

=head2 getAttribute

Returns the current decoded attribute value, or undef for an absent attribute. Boolean attributes have an empty string value.

=head2 hasAttribute

Returns true if the attribute exists, even if its value is empty.

=head2 insertHTMLBefore

    $element->insertHTMLBefore( $trusted_html );

Inserts a decoded, trusted HTML fragment immediately before this element and returns the element. Consecutive insertions at the same element preserve call order. No parsing, validation or escaping of markup is performed. Use C<textContent()> and C<setAttribute()> to escape dynamic values before rendering fragments.

Inserted fragments remain opaque to selectors and C<textContent()>. An insertion survives removal of its anchor because it is a sibling of the anchor. Removing an ancestor or replacing an ancestor's content suppresses the insertion.

=head2 outerHTML

Returns the decoded HTML of this element and its currently visible descendants, including pending attribute and text edits, removals and insertions within the element. Insertions immediately before the element itself are excluded. This is a read-only method; providing an argument is an error.

=head2 parentNode

Returns the parent element, or undef at the source root.

=head2 querySelector

Returns the first matching visible descendant in source order, or undef. The element itself and its siblings are excluded. Supports the same selectors as the document method.

=head2 querySelectorAll

Returns an ordinary array reference of matching visible descendants in source order. The element itself is excluded. Supports the same selectors as the document method. Inserted fragments are not indexed.

=head2 remove

Schedules removal of the element and its descendants and returns the element to indicate success. All handles to that element or its descendants are immediately invalidated. Pending edits inside the removed element are superseded; insertions immediately before that element survive unless an ancestor is removed or its content replaced. Calling a method on a removed handle reports an error.

=head2 removeAttribute

Removes all occurrences of the named attribute and returns the element.

=head2 setAttribute

Sets a decoded string value and returns the element. HTML delimiters and double quotes are escaped during serialisation. Use removeAttribute to remove an attribute. Names are restricted to an ASCII subset.

=head2 tag

Returns the lower-case source tag name.

=head2 textContent

With no argument, returns decoded descendant text. With a decoded string, replaces all content of the element and returns the element. The setter escapes markup. Descendants and their pending edits become invisible; their old handles return an error. The setter also supersedes all insertions within the replaced content. The getter ignores removed elements and opaque inserted fragments, even when such fragments contain text. Void and raw-text elements cannot be assigned text in this prototype.

=head1 ERRORS

All three classes inherit from Module::Generic. Invalid input and unsupported operations report errors using error() and pass_error(), rather than throwing their own exceptions. Check return values before using them and consult error() on the object that failed (or the class for a class method). The class error repository follows Module::Generic's conventions; inspect it when a class method fails, not after a successful result. As with Module::Generic, an explicitly configured fatal error policy may still throw an exception.

A successful search with no match returns undef (or an empty array reference from querySelectorAll), without setting an error. An absent attribute returns undef; an empty value and the string C<0> are valid results. A failed parse or edit leaves the previous document unchanged.

=cut
