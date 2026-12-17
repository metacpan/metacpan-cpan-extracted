##----------------------------------------------------------------------------
## MIME Email Builder - ~/lib/Mail/Make.pm
## Version v0.24.0
## Copyright(c) 2026 DEGUEST Pte. Ltd.
## Author: Jacques Deguest <jack@deguest.jp>
## Created 2026/03/02
## Modified 2026/12/12
## All rights reserved
## 
## This program is free software; you can redistribute  it  and/or  modify  it
## under the same terms as Perl itself.
##----------------------------------------------------------------------------
package Mail::Make;
BEGIN
{
    use strict;
    use warnings;
    warnings::register_categories( 'Mail::Make' );
    use parent qw( Module::Generic );
    use vars qw( $VERSION $EXCEPTION_CLASS $CRLF $MAX_BODY_IN_MEMORY_SIZE );
    use Mail::Make::Entity;
    use Mail::Make::Exception;
    use Mail::Make::Headers;
    use Mail::Make::Headers::Subject;
    use Scalar::Util ();
    use Fcntl ();
    our $CRLF                    = "\015\012";
    our $MAX_BODY_IN_MEMORY_SIZE = 1_048_576;  # 1 MiB default
    our $EXCEPTION_CLASS         = 'Mail::Make::Exception';
    our $VERSION                 = 'v0.24.0';
}

use strict;
use warnings;

sub init
{
    my $self = shift( @_ );
    # Top-level envelope headers live in a Mail::Make::Headers instance.
    # All RFC 2822 envelope fields (From, To, Cc, Bcc, Subject, Date, Message-ID,
    # In-Reply-To, References, Reply-To, Sender) are stored there directly, avoiding any
    # duplication between Mail::Make and the final Mail::Make::Entity's headers object.
    $self->{_headers}                = Mail::Make::Headers->new;
    # Accumulated body parts (Mail::Make::Entity objects, in order of addition)
    $self->{_parts}                  = [];
    # When the serialised message exceeds this byte threshold (or when use_temp_file is true),
    # as_string_ref() spools to a temporary file rather than keeping the entire message in RAM.
    # Set to 0 or undef to disable file spooling entirely.
    $self->{max_body_in_memory_size} = $MAX_BODY_IN_MEMORY_SIZE;
    $self->{use_temp_file}           = 0;
    $self->{_exception_class}        = $EXCEPTION_CLASS;
    $self->{_init_strict_use_sub}    = 1;
    $self->SUPER::init( @_ ) || return( $self->pass_error );
    return( $self );
}

# as_entity()
# Returns the fully assembled top-level Mail::Make::Entity object.
# The MIME structure is chosen based on the accumulated parts:
#
#   Only plain text             -> text/plain
#   Only HTML                   -> text/html
#   Plain + HTML                -> multipart/alternative
#   Any of the above + inlines  -> multipart/related
#   Any of the above + attachments -> multipart/mixed
sub as_entity
{
    my $self = shift( @_ );

    # When gpg_sign() / gpg_encrypt() / gpg_sign_encrypt() have already assembled the
    # top-level entity (stored in _gpg_entity), return it directly. Envelope headers have
    # already been merged by _wrap_in_mail().
    return( $self->{_gpg_entity} ) if( defined( $self->{_gpg_entity} ) );

    # S/MIME: entity pre-assembled by Mail::Make::SMIME::_build_from_smime_output().
    # Headers are already embedded in the parsed entity; return it directly.
    return( $self->{_smime_entity} ) if( defined( $self->{_smime_entity} ) );

    # Partition accumulated parts by role
    my( @plain, @html, @inline, @attachment );
    foreach my $part ( @{$self->{_parts}} )
    {
        my $type = lc( $part->effective_type // '' );
        # Use get() for the raw string value; content_disposition() returns a typed
        # object which stringifies to '' when uninitialised, making // unreliable.
        my $cd   = lc( $part->headers->get( 'Content-Disposition' ) // '' );
        if( $type eq 'text/plain' && $cd !~ /attachment/ )
        {
            push( @plain, $part );
        }
        elsif( $type eq 'text/html' && $cd !~ /attachment/ )
        {
            push( @html, $part );
        }
        elsif( $cd =~ /inline/ || $part->headers->get( 'Content-ID' ) )
        {
            # A part is classified as inline when it carries Content-Disposition:
            # inline OR a Content-ID (or both). Either signal is sufficient: a
            # Content-ID alone means the HTML references it via cid:, and
            # Content-Disposition: inline without a Content-ID is caught by the
            # guard below, which returns an error.
            push( @inline, $part );
        }
        else
        {
            push( @attachment, $part );
        }
    }

    # NOTE: Step 1 & 2: assemble body, wrapping html+inline in multipart/related
    # when applicable. The resulting structure depends on what parts are present:
    #
    #  plain only             -> text/plain
    #  html only              -> text/html
    #  html + inline          -> multipart/related( text/html, image... )
    #  plain + html           -> multipart/alternative( text/plain, text/html )
    #  plain + html + inline  -> multipart/alternative(
    #                                text/plain,
    #                                multipart/related( text/html, image... )
    #                            )
    #
    # Inline parts without a Content-ID are rejected: the HTML cannot reference
    # them via cid: and the message would be broken.
    if( @inline )
    {
        my @missing_cid = grep { !$_->headers->get( 'Content-ID' ) } @inline;
        if( @missing_cid )
        {
            return( $self->error( scalar( @missing_cid ), " inline part(s) are missing a Content-ID. Each inline part must have a 'cid' or 'id' so the HTML can reference it via cid:UUID. Use attach_inline( ..., id => 'your-uuid.ext' )." ) );
        }
    }

    # Build the html entity, then optionally wrap it with its inline parts
    my $html_entity = @html ? $html[0] : undef;
    my $related_entity;
    if( $html_entity && @inline )
    {
        $related_entity = Mail::Make::Entity->build( type => 'multipart/related' ) ||
            return( $self->pass_error( Mail::Make::Entity->error ) );
        $related_entity->add_part( $html_entity );
        $related_entity->add_part( $_ ) for( @inline );
    }
    else
    {
        $related_entity = $html_entity;
    }

    my $body_entity;
    if( @plain && $related_entity )
    {
        # plain + html (with or without inline): multipart/alternative
        $body_entity = Mail::Make::Entity->build( type => 'multipart/alternative' ) ||
            return( $self->pass_error( Mail::Make::Entity->error ) );
        $body_entity->add_part( $_ ) for( @plain );
        $body_entity->add_part( $related_entity );
    }
    elsif( $related_entity )
    {
        $body_entity = $related_entity;
    }
    elsif( @plain )
    {
        $body_entity = $plain[0];
    }
    else
    {
        return( $self->error( "No body parts have been added." ) );
    }

    # NOTE: Step 3: wrap in multipart/mixed if there are attachments
    my $top_entity = $body_entity;
    if( @attachment )
    {
        $top_entity = Mail::Make::Entity->build( type => 'multipart/mixed' ) ||
            return( $self->pass_error( Mail::Make::Entity->error ) );
        $top_entity->add_part( $body_entity );
        $top_entity->add_part( $_ ) for( @attachment );
    }

    # A single body part may be reused in a later multipart message. Assemble its
    # envelope on a fresh entity so that none of the envelope headers can become
    # nested MIME headers. The body itself need not be copied into memory.
    if( grep{ Scalar::Util::refaddr( $_ ) == Scalar::Util::refaddr( $top_entity ) } @{$self->{_parts}} )
    {
        my $headers = $top_entity->headers->clone || return( $self->pass_error( $top_entity->headers->error ) );
        my $copy = Mail::Make::Entity->new || return( $self->pass_error( Mail::Make::Entity->error ) );
        $copy->headers( $headers ) || return( $self->pass_error( $copy->error ) );
        $copy->body( scalar( $top_entity->body ) ) || return( $self->pass_error( $copy->error ) );
        $copy->effective_type( $top_entity->effective_type );
        $copy->is_encoded( $top_entity->is_encoded );
        $copy->parts( [ $top_entity->parts ] ) || return( $self->pass_error( $copy->error ) );
        $copy->preamble( [ @{$top_entity->preamble} ] );
        $copy->epilogue( [ @{$top_entity->epilogue} ] );
        $top_entity = $copy;
    }

    # NOTE: Step 4: transfer envelope headers to the top-level entity
    # We merge our own _headers into the entity's headers object so that MIME-specific
    # headers already set on the entity (Content-Type, CTE, etc.) take precedence, while
    # envelope headers come from _headers.
    # Any header already present in the entity headers is left untouched.
    my $ent_headers = $top_entity->headers;

    # Auto-generate Date if not set
    $self->{_headers}->init_header(
        'Date' => $self->_format_date()
    );

    # Auto-generate Message-ID if not set
    unless( $self->{_headers}->exists( 'Message-ID' ) )
    {
        $self->{_headers}->message_id( { generate => 1, domain => $self->_default_domain } ) ||
            return( $self->pass_error( $self->{_headers}->error ) );
    }

    # MIME-Version is always added to the entity's own headers (not the envelope), since
    # it belongs at the top of the MIME structure.
    $ent_headers->init_header( 'MIME-Version' => '1.0' );

    # Merge envelope headers into the entity: each field from _headers that is not already
    # present in ent_headers is copied over.
    $self->{_headers}->scan( sub
    {
        my( $name, $value ) = @_;
        $ent_headers->init_header( $name => $value );
        return(1);
    });

    return( $top_entity );
}

# as_string()
# Assembles the message and returns it as a plain string, consistent with
# MIME::Entity::stringify. Use print($fh) to avoid loading the whole message into memory,
# or as_string_ref() to avoid a string copy.
sub as_string
{
    my $self   = shift( @_ );
    my $entity = $self->as_entity || return( $self->pass_error );
    return( $entity->as_string( @_ ) );
}

# as_string_ref()
# Returns the assembled message as a scalar reference (no string copy).
# When use_temp_file is true, or the serialised entity size exceeds max_body_in_memory_size,
# the message is written to a Module::Generic::Scalar buffer, thus keeping peak RAM use
# to a single copy rather than two overlapping buffers (the serialisation buffer plus the
# returned string).
sub as_string_ref
{
    my $self   = shift( @_ );
    my $entity = $self->as_entity || return( $self->pass_error );
    my $threshold  = $self->{max_body_in_memory_size};
    my $force_file = $self->{use_temp_file};

    # Fast path: build directly in memory when neither condition applies
    unless( $force_file || ( defined( $threshold ) && $threshold > 0 && $entity->length > $threshold ) )
    {
        return( $entity->as_string_ref );
    }

    # new_scalar() is inherited from Module::Generic, and returns a Module::Generic::Scalar object
    my $buf = $self->new_scalar;
    # In-memory fielhandle; returns a Module::Generic::Scalar::IO object
    my $fh  = $buf->open( '>', { binmode => ':raw', autoflush => 1 } ) || return( $buf->error );
    $entity->print( $fh ) || return( $self->pass_error( $entity->error ) );
    # The scalar object stringifies as necessary.
    return( $buf );
}

# attach( %opts )
# Adds a standard (downloadable) attachment.
# Recognised keys: path, data, type, filename, charset, encoding, description
sub attach
{
    my $self = shift( @_ );
    # Detect positional shorthand: attach( '/path/to/file.pdf' ) or
    # attach( '/path/to/file.pdf', encoding => 'base64', ... )
    # Triggered when argument count is odd and the first argument is a plain scalar
    # (not a reference), contains no newline, and resolves to an existing file.
    if( ( scalar( @_ ) % 2 ) &&
        ( !ref( $_[0] ) || $self->_can_overload( $_[0] => '""' ) ) &&
        index( "$_[0]", "\n" ) == -1 )
    {
        # shift() first to avoid $_[0] being altered by new_file() resolution
        my $f = $self->new_file( shift( @_ ) ); # Module::Generic::File will trigger stringification
        if( $f->exists )
        {
            # then, we pass it back here:
            unshift( @_, path => $f );
        }
    }
    my $opts = $self->_get_args_as_hash( @_ );
    unless( defined( $opts->{data} ) || defined( $opts->{path} ) )
    {
        return( $self->error( "The option 'data' or 'path' is required." ) );
    }
    $opts->{disposition} //= 'attachment';
    my $entity = Mail::Make::Entity->build( %$opts ) ||
        return( $self->pass_error( Mail::Make::Entity->error ) );
    push( @{$self->{_parts}}, $entity );
    return( $self );
}

# attach_inline( %opts )
# Adds an inline part (e.g. an image referenced via cid: in HTML).
# 'id' or 'cid' is required.
sub attach_inline
{
    my $self = shift( @_ );
    my $opts = $self->_get_args_as_hash( @_ );
    unless( defined( $opts->{data} ) || defined( $opts->{path} ) )
    {
        return( $self->error( "The option 'data' or 'path' is required." ) );
    }
    unless( defined( $opts->{id} ) || defined( $opts->{cid} ) )
    {
        return( $self->error( "The option 'id' or 'cid' is required for inline parts." ) );
    }
    # Normalise: Entity->build() expects 'cid'
    $opts->{cid} //= delete( $opts->{id} );
    $opts->{disposition} //= 'inline';
    my $entity = Mail::Make::Entity->build( %$opts ) ||
        return( $self->pass_error( Mail::Make::Entity->error ) );
    push( @{$self->{_parts}}, $entity );
    return( $self );
}

# bcc( @addresses )
# Accumulates BCC recipients (may be called multiple times).
sub bcc
{
    my $self = shift( @_ );
    if( @_ )
    {
        my @encoded;
        foreach my $raw ( ref( $_[0] ) eq 'ARRAY' ? @{$_[0]} : @_ )
        {
            my $addr = $self->_encode_address( $raw );
            return( $self->pass_error ) if( !defined( $addr ) );
            push( @encoded, $addr );
        }
        $self->{_headers}->push_header( 'Bcc' => join( ', ', @encoded ) ) ||
            return( $self->pass_error( $self->{_headers}->error ) );
        return( $self );
    }
    return( $self->{_headers}->header( 'Bcc' ) );
}

# build( %params ) is an alternate hash-based constructor/factory
# Returns a Mail::Make object with all parameters applied.
sub build
{
    my $class  = shift( @_ );
    my $params = $class->_get_args_as_hash( @_ );
    my $self   = $class->new || return( $class->pass_error );

    # Scalar envelope fields
    foreach my $field ( qw( date from in_reply_to message_id reply_to return_path sender subject ) )
    {
        $self->$field( $params->{ $field } ) || return( $self->pass_error )
            if( exists( $params->{ $field } ) );
    }
    # List fields
    foreach my $field ( qw( bcc cc references to ) )
    {
        if( exists( $params->{ $field } ) )
        {
            my $v = $params->{ $field };
            $self->$field( ref( $v ) eq 'ARRAY' ? @$v : $v ) || return( $self->pass_error );
        }
    }
    # Body convenience shorthands
    if( exists( $params->{plain} ) )
    {
        if( exists( $params->{plain_opts} ) && ref( $params->{plain_opts} ) ne 'HASH' )
        {
            return( $self->error( "The parameter 'plain_opts' must be a hash reference. You provided '", $self->_str_val( $params->{plain_opts} // 'undef' ), "'." ) );
        }
        my %opts = %{$params->{plain_opts} // {}};
        $self->plain( $params->{plain}, %opts ) || return( $self->pass_error );
    }
    if( exists( $params->{html} ) )
    {
        if( exists( $params->{html_opts} ) && ref( $params->{html_opts} ) ne 'HASH' )
        {
            return( $self->error( "The parameter 'html_opts' must be a hash reference. You provided '", $self->_str_val( $params->{html_opts} // 'undef' ), "'." ) );
        }
        my %opts = %{$params->{html_opts} // {}};
        $self->html( $params->{html}, %opts ) || return( $self->pass_error );
    }
    # Attachments: scalar, arrayref of scalars, or arrayref of hashrefs
    if( exists( $params->{attach} ) && defined( $params->{attach} ) )
    {
        my $attach = $params->{attach};
        # Accepts vanilla array reference or array objects like Module::Generic::Array
        my @items  = $self->_is_array( $attach ) ? @$attach : ( $attach );
        foreach my $item ( @items )
        {
            next unless( defined( $item ) );
            # Such as:
            # { path => '/some/where/file.pdf', filename => '04 report.pdf', type => 'application/pdf' }
            # { data => $attachment_data, filename => '04 report.pdf', type => 'application/pdf' }
            if( ref( $item ) eq 'HASH' )
            {
                $self->attach( %$item ) || return( $self->pass_error );
            }
            else
            {
                # Plain scalar or stringifiable object that delegates to attach() which
                # already handles the positional shorthand.
                # So, this can be an attachment data, or a file path, or a file object
                # like Module::Generic::File (as long as it stringifies) and does not
                # contain a "\n"
                $self->attach( $item ) || return( $self->pass_error );
            }
        }
    }
    # url_to_inline: fetch an HTML page and embed its assets as inline parts
    if( exists( $params->{url_to_inline} ) && defined( $params->{url_to_inline} ) )
    {
        unless( ref( $params->{url_to_inline} ) eq 'HASH' )
        {
            return( $self->error( "The parameter 'url_to_inline' must be a hash reference with at least a 'url' key." ) );
        }
        $self->url_to_inline( %{$params->{url_to_inline}} ) || return( $self->pass_error );
    }
    # html_to_inline: fetch external assets and embed them as inline parts
    if( exists( $params->{html_to_inline} ) && defined( $params->{html_to_inline} ) )
    {
        unless( ref( $params->{html_to_inline} ) eq 'HASH' )
        {
            return( $self->error( "The parameter 'html_to_inline' must be a hash reference with at least 'html'." ) );
        }
        $self->html_to_inline( %{$params->{html_to_inline}} ) || return( $self->pass_error );
    }
    # related: html + inline parts in one block
    # Accepts a hash reference: { html => $html, inline => [ ... ], html_opts => { ... } }
    if( exists( $params->{related} ) && defined( $params->{related} ) )
    {
        unless( ref( $params->{related} ) eq 'HASH' )
        {
            return( $self->error( "The parameter 'related' must be a hash reference with at least a 'html' key." ) );
        }
        $self->related( %{$params->{related}} ) || return( $self->pass_error );
    }
    # Extra arbitrary headers
    if( exists( $params->{headers} ) && ref( $params->{headers} ) eq 'HASH' )
    {
        while( my( $n, $v ) = each( %{$params->{headers}} ) )
        {
            $self->header( $n, $v ) || return( $self->pass_error );
        }
    }
    return( $self );
}

# cc( @addresses )
# Accumulates CC recipients.
sub cc
{
    my $self = shift( @_ );
    if( @_ )
    {
        my @encoded;
        foreach my $raw ( ref( $_[0] ) eq 'ARRAY' ? @{$_[0]} : @_ )
        {
            my $addr = $self->_encode_address( $raw );
            return( $self->pass_error ) if( !defined( $addr ) );
            push( @encoded, $addr );
        }
        $self->{_headers}->push_header( 'Cc' => join( ', ', @encoded ) ) ||
            return( $self->pass_error( $self->{_headers}->error ) );
        return( $self );
    }
    return( $self->{_headers}->header( 'Cc' ) );
}

# date( [$date_string_or_epoch] )
# Delegates to Mail::Make::Headers::date(), which handles epoch integers, string validation,
# and RFC 5322 formatting.
sub date
{
    my $self = shift( @_ );
    if( @_ )
    {
        $self->{_headers}->date( @_ ) ||
            return( $self->pass_error( $self->{_headers}->error ) );
        return( $self );
    }
    return( $self->{_headers}->date );
}

# from( [$address] )
sub from
{
    my $self = shift( @_ );
    if( @_ )
    {
        my $raw = shift( @_ );
        my $addr = $self->_encode_address( $raw );
        return( $self->pass_error ) if( defined( $raw ) && !defined( $addr ) );
        $self->{_headers}->set( 'From' => $addr ) ||
            return( $self->pass_error( $self->{_headers}->error ) );
        return( $self );
    }
    return( $self->{_headers}->header( 'From' ) );
}

# header( $name, $value )
# Appends an arbitrary extra header to the envelope (push_header semantics: does not
# replace, allows multiple values for the same field).
sub header
{
    my $self = shift( @_ );
    if( @_ == 1 )
    {
        # Getter shortcut
        return( $self->{_headers}->header( $_[0] ) );
    }
    my( $name, $value ) = @_;
    unless( defined( $name ) && length( $name ) && defined( $value ) )
    {
        return( $self->error( "Name and value are required." ) );
    }
    $self->{_headers}->push_header( $name => $value ) ||
        return( $self->pass_error( $self->{_headers}->error ) );
    return( $self );
}

# headers()
# Returns the Mail::Make::Headers object that holds the envelope headers.
# Read-only: the object is created in init() and is not replaceable from outside, to
# prevent accidental aliasing.
sub headers { return( $_[0]->{_headers} ); }

# html( $content [, %opts] )
# Adds a text/html body part.
sub html
{
    my $self = shift( @_ );
    my $text = shift( @_ );
    my $opts = $self->_get_args_as_hash( @_ );
    unless( defined( $text ) )
    {
        return( $self->error( "Text content is required." ) );
    }
    my $part = Mail::Make::Entity->build(
        type     => 'text/html',
        charset  => ( $opts->{charset}  // 'utf-8' ),
        encoding => ( $opts->{encoding} // 'quoted-printable' ),
        data     => $text,
    ) || return( $self->pass_error( Mail::Make::Entity->error ) );
    push( @{$self->{_parts}}, $part );
    return( $self );
}

# html_to_inline( %opts )
# Parses an HTML document, fetches all external assets (images, optionally CSS),
# replaces their URLs with cid: references, sets the HTML body part, and attaches
# each asset as an inline part. Returns $self for chaining.
#
# Required options:
#   html        Scalar string containing the raw HTML
#   base_url    Base URL used to resolve relative and absolute-path URLs.
#               Required unless every src/href in the HTML is already absolute.
#               A file:///path URI is also accepted.
#
# Optional options:
#   embed_css   Boolean. When true, <link rel="stylesheet"> assets are also fetched and
#               embedded. Default: 0.
#   cache_dir   Path to a directory for persistent caching. Each resource is stored as
#               hti-v1-SHA256(url).ext with a sidecar .json holding the ETag and
#               Last-Modified values for conditional requests.
#   allowed_origins  Additional trusted HTTP or HTTPS origins for assets.
#   file_root   Explicitly authorised local directory for file URIs.
#   max_assets  Maximum number of distinct asset URLs attempted. Default: 32.
#   max_bytes   Maximum bytes per page or asset. Default: 5242880.
#   charset     Charset for the HTML part. Default: utf-8.
#   encoding    CTE for the HTML part. Default: quoted-printable.
sub html_to_inline
{
    my $self = shift( @_ );
    my $opts = $self->_get_args_as_hash( @_ );
    $opts    = {%$opts};
    my $raw_html = $opts->{html};
    unless( defined( $raw_html ) && length( $raw_html ) )
    {
        return( $self->error( "The option 'html' is required." ) );
    }
    $self->_hti_policy( $opts ) || return( $self->pass_error );
    return( $self->_hti_process_assets( $raw_html, $opts ) );
}

# in_reply_to( [$mid] )
sub in_reply_to
{
    my $self = shift( @_ );
    if( @_ )
    {
        $self->{_headers}->set( 'In-Reply-To' => shift( @_ ) ) ||
            return( $self->pass_error( $self->{_headers}->error ) );
        return( $self );
    }
    return( $self->{_headers}->header( 'In-Reply-To' ) );
}

# max_body_in_memory_size( [$bytes] )
# Gets or sets the byte threshold above which as_string_ref() spools to a temporary file.
# Set to 0 to disable the threshold (always use memory).
# Default: $Mail::Make::MAX_BODY_IN_MEMORY_SIZE (1 MiB).
sub max_body_in_memory_size { return( shift->_set_get_number( 'max_body_in_memory_size', @_ ) ); }

# message_id( [$mid | \%opts] )
# Delegates fully to Mail::Make::Headers::message_id(), which handles generation,
# validation, and removal.
sub message_id
{
    my $self = shift( @_ );
    if( @_ )
    {
        $self->{_headers}->message_id( @_ ) ||
            return( $self->pass_error( $self->{_headers}->error ) );
        return( $self );
    }
    return( $self->{_headers}->message_id );
}

# plain( $content [, %opts] )
# Adds a text/plain body part.
sub plain
{
    my $self = shift( @_ );
    my $text = shift( @_ );
    my $opts = $self->_get_args_as_hash( @_ );
    unless( defined( $text ) )
    {
        return( $self->error( "The option text content is required." ) );
    }
    my $part = Mail::Make::Entity->build(
        type     => 'text/plain',
        charset  => ( $opts->{charset}  // 'utf-8' ),
        encoding => ( $opts->{encoding} // 'quoted-printable' ),
        data     => $text,
    ) || return( $self->pass_error( Mail::Make::Entity->error ) );
    push( @{$self->{_parts}}, $part );
    return( $self );
}

# print( $fh )
# Serialises the assembled message to a filehandle.
sub print
{
    my $self = shift( @_ );
    my $fh   = shift( @_ ) ||
        return( $self->error( "No file handle was provided to print the mail entity." ) );
    unless( $self->_is_glob( $fh ) )
    {
        return( $self->error( "Value provided (", $self->_str_val( $fh // 'undef' ), ") is not a file handle." ) );
    }
    my $entity = $self->as_entity || return( $self->pass_error );
    $entity->print( $fh ) || return( $self->pass_error( $entity->error ) );
    return( $self );
}

# related( html => $html, inline => [ { path|data, id, type, ... }, ... ] )
# Convenience method: sets the HTML body part and attaches all inline parts in one call.
# The HTML must already contain cid:ID references matching the 'id' values supplied in
# the inline list. Each inline item is passed to attach_inline() and must supply at
# least 'id' (or 'cid') and one of 'path' or 'data'. Returns $self for chaining.
sub related
{
    my $self = shift( @_ );
    my $opts = $self->_get_args_as_hash( @_ );

    unless( defined( $opts->{html} ) )
    {
        return( $self->error( "The option 'html' is required." ) );
    }

    # Apply html_opts if provided
    my %html_opts = %{ $opts->{html_opts} // {} };
    $self->html( $opts->{html}, %html_opts ) || return( $self->pass_error );

    # Process inline parts
    if( exists( $opts->{inline} ) && defined( $opts->{inline} ) )
    {
        my @items = $self->_is_array( $opts->{inline} ) ? @{$opts->{inline}} : ( $opts->{inline} );
        foreach my $item ( @items )
        {
            next unless( defined( $item ) );
            unless( ref( $item ) eq 'HASH' )
            {
                return( $self->error( "Each 'inline' item must be a hash reference with at least 'id' (or 'cid') and 'path' or 'data'." ) );
            }
            $self->attach_inline( %$item ) || return( $self->pass_error );
        }
    }
    return( $self );
}

# references( @mids )
# Accumulates Message-ID references.
sub references
{
    my $self = shift( @_ );
    if( @_ )
    {
        my @mids = ( ref( $_[0] ) eq 'ARRAY' ? @{$_[0]} : @_ );
        # References is a single folded header: accumulate by appending.
        my $existing = $self->{_headers}->header( 'References' ) // '';
        my $new = join( ' ', grep{ length( $_ ) } $existing, @mids );
        $self->{_headers}->set( 'References' => $new ) ||
            return( $self->pass_error( $self->{_headers}->error ) );
        return( $self );
    }
    return( $self->{_headers}->header( 'References' ) );
}

# reply_to( [$address] )
sub reply_to
{
    my $self = shift( @_ );
    if( @_ )
    {
        my $raw = shift( @_ );
        my $addr = $self->_encode_address( $raw );
        return( $self->pass_error ) if( defined( $raw ) && !defined( $addr ) );
        $self->{_headers}->set( 'Reply-To' => $addr ) ||
            return( $self->pass_error( $self->{_headers}->error ) );
        return( $self );
    }
    return( $self->{_headers}->header( 'Reply-To' ) );
}

# return_path( [$address] )
sub return_path
{
    my $self = shift( @_ );
    if( @_ )
    {
        my $raw = shift( @_ );
        my $addr = $self->_encode_address( $raw );
        return( $self->pass_error ) if( defined( $raw ) && !defined( $addr ) );
        $self->{_headers}->set( 'Return-Path' => $addr ) ||
            return( $self->pass_error( $self->{_headers}->error ) );
        return( $self );
    }
    return( $self->{_headers}->header( 'Return-Path' ) );
}

# sender( [$address] )
sub sender
{
    my $self = shift( @_ );
    if( @_ )
    {
        my $raw = shift( @_ );
        my $addr = $self->_encode_address( $raw );
        return( $self->pass_error ) if( defined( $raw ) && !defined( $addr ) );
        $self->{_headers}->set( 'Sender' => $addr ) ||
            return( $self->pass_error( $self->{_headers}->error ) );
        return( $self );
    }
    return( $self->{_headers}->header( 'Sender' ) );
}

# smtpsend( %opts )
# Assembles the message and submits it via SMTP using Net::SMTP.
#
# Recognised options:
#   Host      => $hostname_or_Net_SMTP_object
#                Defaults to trying $ENV{SMTPHOSTS} (colon-separated),
#                'mailhost', then 'localhost'.
#   MailFrom  => $envelope_sender  (MAIL FROM)
#                Defaults to the From: header address-spec.
#   To        => \@recipients      Override the To header for RCPT TO.
#   Cc        => \@recipients      Additional CC addresses for RCPT TO.
#   Bcc       => \@recipients      Additional BCC addresses for RCPT TO.
#                Note: Bcc is stripped from the outgoing headers per RFC 2822 §3.6.3.
#   Hello     => $fqdn             EHLO/HELO hostname.
#   Port      => $port             SMTP port (default 25).
#   Debug     => $bool             Enable Net::SMTP debug output.
#
# Returns the list of recipients successfully handed to the MTA on success, or undef and
# sets error() on failure.
sub smtpsend
{
    my $self = shift( @_ );
    my $opts = $self->_get_args_as_hash( @_ );

    $self->_load_class( 'Net::SMTP' ) || return( $self->pass_error );

    # Build the entity first so we can inspect its headers
    my $entity = $self->as_entity || return( $self->pass_error );

    # Determine envelope sender (MAIL FROM). An explicitly supplied null reverse
    # path is valid; otherwise exactly one mailbox must be present.
    my $mail_from = $opts->{MailFrom};
    unless( defined( $mail_from ) && length( $mail_from ) )
    {
        $mail_from = $self->{_headers}->header( 'From' ) // '';
        return( $self->error( "Cannot determine envelope sender (MAIL FROM). Set MailFrom or From header." ) ) unless( length( $mail_from ) );
    }
    if( !( defined( $opts->{MailFrom} ) && $mail_from eq '<>' ) )
    {
        my $senders = $self->_parse_addresses( $mail_from ) || return( $self->pass_error );
        return( $self->error( "The envelope sender must contain exactly one mailbox." ) ) unless( @$senders == 1 );
        $mail_from = $senders->[0]->address;
        # Net::SMTP may reparse angle brackets even inside a quoted local part,
        # particularly when the caller supplies a pre-connected SMTP object.
        return( $self->error( "Angle brackets inside the envelope sender addr-spec are not supported by the SMTP transport." ) ) if( $mail_from =~ /[<>]/ );
    }

    # Validate auth credentials before touching the network
    # Password may be a plain string or a CODE ref (resolved later).
    my $username = $opts->{Username};
    my $password = $opts->{Password};

    if( defined( $username ) && length( $username ) )
    {
        unless( defined( $password ) )
        {
            return( $self->error( "Username supplied but Password is missing." ) );
        }

        # Authen::SASL and MIME::Base64 are required for SMTP AUTH.
        # Check early so the error is clear rather than a cryptic auth failure.
        foreach my $mod ( qw( MIME::Base64 Authen::SASL ) )
        {
            $self->_load_class( $mod ) ||
                return( $self->error( "SMTP authentication requires $mod, which is not installed. Install it with: cpan $mod" ) );
        }
    }

    # Determine RCPT TO addresses before connecting, so we can bail early.
    # Honour explicit override lists first; fall back to message headers.
    my @rcpt_raw;
    foreach my $field ( qw( To Cc Bcc ) )
    {
        my $v = $opts->{ $field };
        if( defined( $v ) )
        {
            push( @rcpt_raw, ref( $v ) eq 'ARRAY' ? @$v : $v );
        }
        else
        {
            my $hv = $self->{_headers}->header( $field ) // '';
            push( @rcpt_raw, $hv ) if( length( $hv ) );
        }
    }

    # Parse RFC 5322 address lists, including groups and quoted display names.
    my @addr;
    foreach my $raw ( @rcpt_raw )
    {
        my $addresses = $self->_parse_addresses( $raw ) || return( $self->pass_error );
        foreach my $address ( @$addresses )
        {
            my $spec = $address->address;
            return( $self->error( "Angle brackets inside the envelope recipient addr-spec are not supported by the SMTP transport." ) ) if( $spec =~ /[<>]/ );
            push( @addr, $spec );
        }
    }
    # Deduplicate while preserving order
    my %seen;
    @addr = grep{ !$seen{ $_ }++ } @addr;

    unless( @addr )
    {
        return( $self->error( "No recipients found." ) );
    }

    # Build Net::SMTP connection options
    # SSL => 1  : direct SSL/TLS (e.g. port 465, aka SMTPS)
    my @smtp_opts = ( ExactAddresses => 1 );
    push( @smtp_opts, Hello   => $opts->{Hello}    ) if( defined( $opts->{Hello}   ) );
    push( @smtp_opts, Port    => $opts->{Port}     ) if( defined( $opts->{Port}    ) );
    push( @smtp_opts, Debug   => $opts->{Debug}    ) if( defined( $opts->{Debug}   ) );
    push( @smtp_opts, Timeout => $opts->{Timeout}  ) if( defined( $opts->{Timeout} ) );
    if( $opts->{SSL} )
    {
        push( @smtp_opts, SSL => 1 );
        if( ref( $opts->{SSL_opts} ) eq 'HASH' )
        {
            push( @smtp_opts, %{$opts->{SSL_opts}} );
        }
    }

    # NOTE: SMTP connect
    my $smtp;
    my $quit = 1;
    my $host = $opts->{Host};

    if( !defined( $host ) )
    {
        my @hosts = qw( mailhost localhost );
        if( defined( $ENV{SMTPHOSTS} ) && length( $ENV{SMTPHOSTS} ) )
        {
            unshift( @hosts, split( /:/, $ENV{SMTPHOSTS} ) );
        }

        foreach my $h ( @hosts )
        {
            local $@;
            $smtp = eval{ Net::SMTP->new( $h, @smtp_opts ) };
            last if( defined( $smtp ) );
        }
    }
    elsif( $self->_is_a( $host => 'Net::SMTP' ) )
    {
        # Caller passes an already-connected object; we must not quit it.
        $smtp = $host;
        $quit = 0;
    }
    else
    {
        local $@;
        $smtp = eval{ Net::SMTP->new( $host, @smtp_opts ) };
    }

    unless( defined( $smtp ) )
    {
        return( $self->error( "Could not connect to any SMTP server." ) );
    }

    # STARTTLS upgrade (ignored when caller supplied a pre-built object or SSL)
    if( $opts->{StartTLS} && $quit )
    {
        my %tls_opts;
        if( ref( $opts->{SSL_opts} ) eq 'HASH' )
        {
            %tls_opts = %{$opts->{SSL_opts}};
        }
        unless( $smtp->starttls( %tls_opts ) )
        {
            my $smtp_msg = join( ' ', $smtp->message );
            $smtp->quit;
            return( $self->error( "STARTTLS negotiation failed" . ( length( $smtp_msg ) ? ": $smtp_msg" : '.' ) ) );
        }
    }

    # -------------------------------------------------------------------------
    # SMTP Authentication (SASL via Authen::SASL + Net::SMTP::auth)
    # Password is resolved here so the CODE ref is called as late as possible.
    #
    # We build an explicit Authen::SASL object rather than letting Net::SMTP
    # pick the mechanism freely. Left to itself, Authen::SASL prefers
    # DIGEST-MD5 and CRAM-MD5, which are both deprecated (RFC 6331, RFC 8314) and
    # routinely disabled on modern Postfix/Dovecot servers. Over an already
    # encrypted STARTTLS or SSL channel, PLAIN and LOGIN are both safe and
    # universally supported.
    #
    # Mechanism selection:
    #   1. Caller may supply an explicit list via AuthMechanisms option.
    #   2. Otherwise we use our preferred order: PLAIN LOGIN.
    #   3. We intersect with what the server actually advertises (supports AUTH).
    # -------------------------------------------------------------------------
    if( defined( $username ) && length( $username ) )
    {
        if( ref( $password ) eq 'CODE' )
        {
            local $@;
            $password = eval{ $password->() };
            if( $@ || !defined( $password ) )
            {
                $smtp->quit if( $quit );
                return( $self->error( "Password callback failed: " . ( $@ // 'returned undef' ) ) );
            }
        }

        # Determine which mechanisms the server advertises
        my $server_mechs = $smtp->supports( 'AUTH' ) // '';

        # Build the preferred mechanism list
        my $preferred = $opts->{AuthMechanisms} // 'PLAIN LOGIN';

        # Intersect: keep only those the server supports, preserving our order
        my %server_set = map{ uc( $_ ) => 1 } split( /\s+/, $server_mechs );
        my @agreed = grep{ $server_set{ uc( $_ ) } } split( /\s+/, $preferred );

        if( !@agreed )
        {
            # No intersection -- fall back to whatever the server offers,
            # excluding the deprecated challenge-response mechanisms.
            @agreed = grep{ !/^(?:DIGEST-MD5|CRAM-MD5|GSSAPI)$/i }
                      split( /\s+/, $server_mechs );
        }

        my $sasl = Authen::SASL->new(
            mechanism => join( ' ', @agreed ),
            callback  => {
                user     => $username,
                pass     => $password,
                authname => $username,
            },
        );

        unless( $smtp->auth( $sasl ) )
        {
            # Capture the server's error message for a more useful diagnostic
            my $smtp_msg = join( ' ', $smtp->message );
            $smtp->quit if( $quit );
            return( $self->error( "SMTP authentication failed for user '$username'" . ( length( $smtp_msg ) ? ": $smtp_msg" : '.' ) ) );
        }
    }

    # Serialise message, stripping Bcc from transmitted copy
    my $send_entity = $self->as_entity || do
    {
        $smtp->quit if( $quit );
        return( $self->pass_error );
    };
    $send_entity->headers->remove( 'Bcc' );
    my $msg = $send_entity->as_string || do
    {
        $smtp->quit if( $quit );
        return( $self->pass_error( $send_entity->error ) );
    };

    # Submit
    my $ok =  $smtp->mail( $mail_from )
           && $smtp->to( @addr )
           && $smtp->data( $msg );

    $smtp->quit if( $quit );

    unless( $ok )
    {
        return( $self->error( "SMTP transaction failed." ) );
    }

    return( wantarray() ? @addr : \@addr );
}

# subject( [$string] )
# RFC 2047-encodes non-ASCII subjects before storing.
sub subject
{
    my $self = shift( @_ );
    if( @_ )
    {
        my $enc = $self->_encode_header( shift( @_ ) );
        $self->{_headers}->set( 'Subject' => $enc ) ||
            return( $self->pass_error( $self->{_headers}->error ) );
        return( $self );
    }
    return( $self->{_headers}->header( 'Subject' ) );
}

# to( @addresses )
# Accumulates To recipients.
sub to
{
    my $self = shift( @_ );
    if( @_ )
    {
        my @encoded;
        foreach my $raw ( ref( $_[0] ) eq 'ARRAY' ? @{$_[0]} : @_ )
        {
            my $addr = $self->_encode_address( $raw );
            return( $self->pass_error ) if( !defined( $addr ) );
            push( @encoded, $addr );
        }
        # Merge into a single To: header (RFC 5322 §3.6.3 allows only one To field)
        my $existing = $self->{_headers}->header( 'To' );
        my $new_val  = join( ', ', grep{ defined( $_ ) && length( $_ ) } $existing, @encoded );
        $self->{_headers}->set( 'To' => $new_val ) ||
            return( $self->pass_error( $self->{_headers}->error ) );
        return( $self );
    }
    return( $self->{_headers}->header( 'To' ) );
}

# url_to_inline( %opts )
# Fetches an HTML page from a URL, then processes it exactly like html_to_inline():
# external assets are fetched, their URLs rewritten to cid: references, and each
# asset is attached as an inline part. The base_url defaults to the final page URL,
# but can be overridden via the base_url option.
#
# Required options:
#   url       The trusted URL of the HTML page to fetch and process.
#
# Optional options: same as html_to_inline() except 'html' (embed_css, cache_dir,
#   charset, encoding, base_url, allowed_origins, file_root, max_assets, max_bytes).
sub url_to_inline
{
    my $self = shift( @_ );
    my $opts = $self->_get_args_as_hash( @_ );
    $opts    = {%$opts};

    my $url = $opts->{url};
    unless( defined( $url ) && length( $url ) )
    {
        return( $self->error( "The option 'url' is required." ) );
    }

    $self->_hti_policy( $opts ) || return( $self->pass_error );

    # Fetch the HTML page itself. The explicitly supplied URL authorises its own origin.
    my $result = $self->_hti_fetch( $url, { %$opts, base_url => $url, _hti_origins => {} } );
    return( $self->pass_error ) if( !defined( $result ) );

    my $raw_html = $result->{data};
    unless( defined( $raw_html ) && length( $raw_html ) )
    {
        return( $self->error( "Fetched page at '$url' is empty." ) );
    }

    # Relative asset URLs resolve against the final page URL after permitted redirects.
    $opts->{base_url} = $result->{url} unless( defined( $opts->{base_url} ) && length( $opts->{base_url} ) );

    return( $self->_hti_process_assets( $raw_html, $opts ) );
}

# use_temp_file( [$bool] )
# When true, as_string_ref() always spools to a temporary file regardless of message size.
# This is used when we know the message will be large, or when we want to bound peak 
# memory use unconditionally.
# Default: false.
sub use_temp_file { return( shift->_set_get_boolean( 'use_temp_file', @_ ) ); }

# gpg_encrypt( %opts )
# Encrypts this message for one or more recipients and returns a new Mail::Make object
# whose body is a RFC 3156 multipart/encrypted structure.
#
# Required options:
#   Recipients => [ 'alice@example.com', ... ]
#
# Optional options:
#   GpgBin    => '/usr/bin/gpg2'
#   KeyServer => 'keys.openpgp.org'
#   AutoFetch => 1
#   Digest    => 'SHA256'
sub gpg_encrypt
{
    my $self = shift( @_ );
    my $opts = $self->_get_args_as_hash( @_ );
    require Mail::Make::GPG;
    my $gpg  = Mail::Make::GPG->new(
        ( defined( $opts->{GpgBin}    ) ? ( gpg_bin    => $opts->{GpgBin}    ) : () ),
        ( defined( $opts->{Digest}    ) ? ( digest     => $opts->{Digest}    ) : () ),
        ( defined( $opts->{KeyServer} ) ? ( keyserver  => $opts->{KeyServer} ) : () ),
        ( defined( $opts->{AutoFetch} ) ? ( auto_fetch => $opts->{AutoFetch} ) : () ),
    ) || return( $self->pass_error( Mail::Make::GPG->error ) );

    my $recipients = $opts->{Recipients} ||
        return( $self->error( 'Recipients option is required.' ) );
    $recipients = [ $recipients ] unless( ref( $recipients ) eq 'ARRAY' );

    return( $gpg->encrypt(
        entity     => $self,
        recipients => $recipients,
    ) || $self->pass_error( $gpg->error ) );
}

# gpg_sign( %opts )
# Signs this message and returns a new Mail::Make object whose body is a
# RFC 3156 multipart/signed structure with a detached ASCII-armoured signature.
#
# Required options:
#   KeyId => '35ADBC3AF8355E845139D8965F3C0261CDB2E752'
#
# Optional options:
#   Passphrase => 'secret'   # or CODE ref; omit to use gpg-agent
#   Digest     => 'SHA256'
#   GpgBin     => '/usr/bin/gpg2'
sub gpg_sign
{
    my $self = shift( @_ );
    my $opts = $self->_get_args_as_hash( @_ );
    require Mail::Make::GPG;
    my $gpg  = Mail::Make::GPG->new(
        ( defined( $opts->{GpgBin} ) ? ( gpg_bin => $opts->{GpgBin} ) : () ),
        ( defined( $opts->{Digest} ) ? ( digest  => $opts->{Digest} ) : () ),
    ) || return( $self->pass_error( Mail::Make::GPG->error ) );

    return( $gpg->sign(
        entity     => $self,
        key_id     => ( $opts->{KeyId}      // '' ),
        passphrase => ( $opts->{Passphrase} // undef ),
        ( defined( $opts->{Digest} ) ? ( digest => $opts->{Digest} ) : () ),
    ) || $self->pass_error( $gpg->error ) );
}

# gpg_sign_encrypt( %opts )
# Signs then encrypts this message. Returns a new Mail::Make object whose body is a
# RFC 3156 multipart/encrypted structure containing a signed and encrypted payload.
#
# Required options:
#   KeyId      => '35ADBC3AF8355E845139D8965F3C0261CDB2E752'
#   Recipients => [ 'alice@example.com', ... ]
#
# Optional options:
#   Passphrase => 'secret'   # or CODE ref
#   Digest     => 'SHA256'
#   GpgBin     => '/usr/bin/gpg2'
#   KeyServer  => 'keys.openpgp.org'
#   AutoFetch  => 1
sub gpg_sign_encrypt
{
    my $self = shift( @_ );
    my $opts = $self->_get_args_as_hash( @_ );
    require Mail::Make::GPG;
    my $gpg  = Mail::Make::GPG->new(
        ( defined( $opts->{GpgBin}    ) ? ( gpg_bin    => $opts->{GpgBin}    ) : () ),
        ( defined( $opts->{Digest}    ) ? ( digest     => $opts->{Digest}    ) : () ),
        ( defined( $opts->{KeyServer} ) ? ( keyserver  => $opts->{KeyServer} ) : () ),
        ( defined( $opts->{AutoFetch} ) ? ( auto_fetch => $opts->{AutoFetch} ) : () ),
    ) || return( $self->pass_error( Mail::Make::GPG->error ) );

    my $recipients = $opts->{Recipients} ||
        return( $self->error( 'Recipients option is required.' ) );
    $recipients = [ $recipients ] unless( ref( $recipients ) eq 'ARRAY' );

    return( $gpg->sign_encrypt(
        entity     => $self,
        key_id     => ( $opts->{KeyId}      // '' ),
        passphrase => ( $opts->{Passphrase} // undef ),
        recipients => $recipients,
        ( defined( $opts->{Digest} ) ? ( digest => $opts->{Digest} ) : () ),
    ) || $self->pass_error( $gpg->error ) );
}


# smime_encrypt( %opts )
# Encrypts this message for one or more recipients. Returns a new Mail::Make object whose
# entity is a RFC 5751 application/pkcs7-mime enveloped message.
#
# Required options:
#   RecipientCert => $pem_string_or_path   (or arrayref of either)
#
# Optional options:
#   CACert => $pem_string_or_path
sub smime_encrypt
{
    my $self = shift( @_ );
    my $opts = $self->_get_args_as_hash( @_ );
    require Mail::Make::SMIME;
    my $smime = Mail::Make::SMIME->new(
        ( defined( $opts->{CACert} ) ? ( ca_cert => $opts->{CACert} ) : () ),
    ) || return( $self->pass_error( Mail::Make::SMIME->error ) );

    return( $smime->encrypt(
        entity        => $self,
        RecipientCert => ( $opts->{RecipientCert} ||
            return( $self->error( 'RecipientCert option is required.' ) ) ),
    ) || $self->pass_error( $smime->error ) );
}

# smime_sign( %opts )
# Signs this message and returns a new Mail::Make object whose entity is a RFC 5751
#  multipart/signed structure with a detached S/MIME signature.
#
# Required options:
#   Cert => $pem_string_or_path
#   Key  => $pem_string_or_path
#
# Optional options:
#   KeyPassword => $string_or_coderef
#   CACert      => $pem_string_or_path
sub smime_sign
{
    my $self = shift( @_ );
    my $opts = $self->_get_args_as_hash( @_ );
    require Mail::Make::SMIME;
    my $smime = Mail::Make::SMIME->new(
        ( defined( $opts->{Cert}        ) ? ( cert         => $opts->{Cert}        ) : () ),
        ( defined( $opts->{Key}         ) ? ( key          => $opts->{Key}         ) : () ),
        ( defined( $opts->{KeyPassword} ) ? ( key_password => $opts->{KeyPassword} ) : () ),
        ( defined( $opts->{CACert}      ) ? ( ca_cert      => $opts->{CACert}      ) : () ),
    ) || return( $self->pass_error( Mail::Make::SMIME->error ) );

    return( $smime->sign(
        entity => $self,
    ) || $self->pass_error( $smime->error ) );
}

# smime_sign_encrypt( %opts )
# Signs then encrypts this message. Returns a new Mail::Make object whose entity is a
# RFC 5751 enveloped message containing a signed payload.
#
# Required options:
#   Cert          => $pem_string_or_path
#   Key           => $pem_string_or_path
#   RecipientCert => $pem_string_or_path   (or arrayref of either)
#
# Optional options:
#   KeyPassword => $string_or_coderef
#   CACert      => $pem_string_or_path
sub smime_sign_encrypt
{
    my $self = shift( @_ );
    my $opts = $self->_get_args_as_hash( @_ );
    require Mail::Make::SMIME;
    my $smime = Mail::Make::SMIME->new(
        ( defined( $opts->{Cert}        ) ? ( cert         => $opts->{Cert}        ) : () ),
        ( defined( $opts->{Key}         ) ? ( key          => $opts->{Key}         ) : () ),
        ( defined( $opts->{KeyPassword} ) ? ( key_password => $opts->{KeyPassword} ) : () ),
        ( defined( $opts->{CACert}      ) ? ( ca_cert      => $opts->{CACert}      ) : () ),
    ) || return( $self->pass_error( Mail::Make::SMIME->error ) );

    return( $smime->sign_encrypt(
        entity        => $self,
        RecipientCert => ( $opts->{RecipientCert} ||
            return( $self->error( 'RecipientCert option is required.' ) ) ),
    ) || $self->pass_error( $smime->error ) );
}

# _default_domain()
# Returns a reasonable FQDN for auto-generating Message-IDs.
# Uses Sys::Hostname (core) and falls back to 'mail.make.local'.
sub _default_domain
{
    my $self = shift( @_ );
    local $@;
    my $host = eval
    {
        require Sys::Hostname;
        Sys::Hostname::hostname();
    };
    return( 'mail.make.local' ) if( $@ || !defined( $host ) || !length( $host ) );
    # If it is not a FQDN (no dot), append .local to avoid rejection by
    # Mail::Make::Headers::_generate_message_id
    $host .= '.local' if( index( $host, '.' ) == -1 );
    return( $host );
}

# _encode_address( $addr_string )
# Encodes the display name portion of an RFC 2822 address using RFC 2047 when it contains
# non-ASCII characters. The addr-spec (the part inside angle brackets) is never altered.
#
# Recognised forms:
#   "Display Name" <local@domain>
#   Display Name <local@domain>
#   local@domain              (bare addr-spec, passed through unchanged)
#
# Returns the wire-safe string.
sub _encode_address
{
    my( $self, $addr ) = @_;
    return( $addr ) unless( defined( $addr ) && length( $addr ) );
    # A null reverse path is permitted in Return-Path. SMTP sender validation
    # accepts it only when explicitly supplied as MailFrom.
    return( $addr ) if( $addr eq '<>' );
    my $addresses = $self->_parse_addresses( $addr ) || return( $self->pass_error );
    if( @$addresses == 1 && $addr =~ />\s*\z/ )
    {
        my $name = $addresses->[0]->phrase;
        if( defined( $name ) && length( $name ) )
        {
            my $spec = $addresses->[0]->address;
            my $enc = $self->_encode_header( $name );
            return( $self->pass_error ) if( !defined( $enc ) );
            # An encoded-word must not appear inside a quoted-string.
            return( "${enc} <${spec}>" ) if( $enc ne $name );
            $name =~ s/(["\\])/\\$1/g;
            return( qq{"${name}" <${spec}>} );
        }
    }
    # Bare addr-spec; nothing to encode
    return( $addr );
}

# _encode_header( $string )
# Encodes a header value for the wire using RFC 2047 if necessary.
# Delegates to Mail::Make::Headers::Subject which handles fragmentation, fold points,
# and UTF-8 boundary safety.
sub _encode_header
{
    my( $self, $str ) = @_;
    return( $str ) unless( defined( $str ) );
    my $s = Mail::Make::Headers::Subject->new;
    $s->value( $str );
    return( $s->as_string );
}

# _format_date()
# Returns the current date/time in RFC 2822 format.
sub _format_date
{
    my @t   = localtime( time );
    my @day = qw( Sun Mon Tue Wed Thu Fri Sat );
    my @mon = qw( Jan Feb Mar Apr May Jun Jul Aug Sep Oct Nov Dec );
    my $tz  = do
    {
        my @lt = localtime( time );
        my @gt = gmtime( time );
        my $diff = ( $lt[2] - $gt[2] ) * 60 + ( $lt[1] - $gt[1] );
        $diff += 1440 if( $lt[5] > $gt[5] || ( $lt[5] == $gt[5] && $lt[7] > $gt[7] ) );
        $diff -= 1440 if( $lt[5] < $gt[5] || ( $lt[5] == $gt[5] && $lt[7] < $gt[7] ) );
        my $sign = $diff >= 0 ? '+' : '-';
        $diff = abs( $diff );
        sprintf( '%s%02d%02d', $sign, int( $diff / 60 ), $diff % 60 );
    };
    return( sprintf( '%s, %02d %s %04d %02d:%02d:%02d %s',
        $day[ $t[6] ], $t[3], $mon[ $t[4] ], $t[5] + 1900,
        $t[2], $t[1], $t[0], $tz ) );
}

# _hti_attr( $node, $attr )
# Gets an attribute value from a DOM node, compatible with both parsers.
sub _hti_attr
{
    my( $self, $node, $attr ) = @_;
    # HTML::Object::DOM
    if( $node->can( 'getAttribute' ) )
    {
        return( $node->getAttribute( $attr ) );
    }
    # HTML::Object::DOM and HTML::TreeBuilder both support attr()
    elsif( $node->can( 'attr' ) )
    {
        return( $node->attr( $attr ) );
    }
    return;
}

# Authorises a resolved URL before any file, cache or network access.
sub _hti_authorise_url
{
    my( $self, $url, $opts ) = @_;
    return( $self->error( "Invalid resource URL." ) ) if( !defined( $url ) || $url =~ /[\x00-\x20\x7f\\]/ );
    my $uri = eval{ URI->new( $url ) };
    return( $self->error( "Invalid resource URL '$url': $@" ) ) if( $@ || !defined( $uri ) );
    my $scheme = lc( $uri->scheme // '' );
    my $base = $opts->{base_url};
    if( $scheme eq 'file' )
    {
        return( $self->error( "Local file resources require an explicit file_root." ) ) if( !defined( $opts->{file_root} ) );
        return( $self->error( "A file resource cannot be fetched from an HTTP or HTTPS base URL." ) ) if( defined( $base ) && length( $base ) && $base !~ /\Afile:/i );
        return( $self->error( "Invalid local file URI '$url'." ) ) if( $url !~ m{\Afile:(?:///|/)(?!/)}i || defined( $uri->query ) );
        my $path = eval{ $uri->file };
        return( $self->error( "Invalid local file URI '$url': $@" ) ) if( $@ || !defined( $path ) || $path =~ /[\x00\\]/ || $path =~ m{^//} );
        my $real = $self->new_file( $path );
        my $root = $opts->{file_root};
        my $prefix = $root =~ m{/$} ? $root : "$root/";
        return( $self->error( "File '$url' is not a regular file inside file_root." ) ) if( !defined( $real ) || index( $real, $prefix ) != 0 || !$real->is_file );
        return( { url => $url, path => $real } );
    }
    my $origin = $self->_hti_origin( $url ) || return( $self->pass_error );
    return( $self->error( "An explicit HTTP or HTTPS base_url is required to fetch '$url'." ) ) if( !defined( $base ) || !length( $base ) );
    my $base_origin = $self->_hti_origin( $base ) || return( $self->pass_error );
    return( $self->error( "Resource '$url' is outside the authorised origin." ) ) if( $origin ne $base_origin && !$opts->{_hti_origins}->{ $origin } );
    $uri->fragment( undef );
    return( { url => $uri->as_string } );
}

# _hti_ext_for( $url, $mime_type )
# Derives a lowercase file extension from the URL path or, failing that, from the MIME
# type string.
sub _hti_ext_for
{
    my( $self, $url, $mime_type ) = @_;
    # Try the URL path first
    if( $url =~ /\.([a-zA-Z0-9]+)(?:[?#]|$)/ )
    {
        return( lc( $1 ) );
    }
    # Fall back to the subtype portion of the MIME type (e.g. 'png' from 'image/png')
    if( defined( $mime_type ) && $mime_type =~ m{/([a-zA-Z0-9]+)$} )
    {
        return( lc( $1 ) );
    }
    return( '' );
}

# _hti_fetch( $url, %opts )
# Fetches a URL and returns a hashref { data => $bytes, mime_type => $str, url => $url },
# or sets an error and returns undef on failure.
#
# Supports:
#   file:///path/to/file   read directly from the authorised directory
#   http:// / https://     HTTP::Promise first, then LWP::UserAgent, with explicit redirect and size controls
#
# When cache_dir is provided, caches the response body on disk using a versioned
# SHA256(url).ext filename, with a sidecar .json for ETag / Last-Modified used in conditional requests.
sub _hti_fetch
{
    my $self = shift( @_ );
    my $url = shift( @_ );
    my $opts = $self->_get_args_as_hash( @_ );
    my $target = $self->_hti_authorise_url( $url, $opts ) || return( $self->pass_error );
    $url = $target->{url};
    my $max = $opts->{max_bytes};
    my( $data, $mime_type );

    # file:// URI -> read directly from disk
    if( defined( $target->{path} ) )
    {
        $data = $self->_hti_read_file( $target->{path}, $max );
        return( $self->pass_error ) if( !defined( $data ) );
        my $f = $self->new_file( $target->{path} ) || return( $self->pass_error );
        $mime_type = eval{ $f->finfo->mime_type } // 'application/octet-stream';
        $mime_type = "$mime_type" if( ref( $mime_type ) );
        return( { data => $data, mime_type => $mime_type, url => $url } );
    }

    # Persistent cache support. The new namespace excludes entries created before identity encoding was required.
    my( $cache_file, $sidecar, $cache_meta );
    my $cache_dir = $opts->{cache_dir};
    if( defined( $cache_dir ) && length( $cache_dir ) )
    {
        require Digest::SHA;
        my $ext = $self->_hti_ext_for( $url, undef );
        my $base = 'hti-v2-' . Digest::SHA::sha256_hex( $url ) . ( length( $ext ) ? ".$ext" : '' );
        my $dir = $self->new_file( $cache_dir ) || return( $self->pass_error );
        $cache_file = $dir->child( $base );
        $sidecar = $dir->child( "${base}.json" );
        if( $sidecar->exists && $cache_file->exists )
        {
            my $raw = $self->_hti_read_file( "$sidecar", 65536 );
            return( $self->pass_error ) if( !defined( $raw ) );
            require JSON::PP;
            $cache_meta = eval{ JSON::PP::decode_json( $raw ) };
            $cache_meta = {} if( $@ || ref( $cache_meta ) ne 'HASH' );
        }
    }
    $cache_meta //= {};

    # Try HTTP::Promise first, then LWP::UserAgent
    # Check the version even if HTTP::Promise has already been loaded.
    local $@;
    my $use_http_promise = $self->_load_class( 'HTTP::Promise', { version => 'v0.8.0' });
    my $ua;
    if( $use_http_promise )
    {
        $ua = HTTP::Promise->new(
            use_promise         => 0,
            ext_vary            => 1,
            timeout             => 30,
            max_size            => $max,
            raw_response        => 1,
            max_redirect        => 0,
            auto_switch_https   => 0,
            connection_header   => 'close',
            accept_encoding     => 'none',
            send_te             => 0,
            proxy               => undef,
            cookie_jar          => undef,
            ssl_opts            =>
            {
                verify_hostname     => 1,
                SSL_verify_mode     => 1,
                SSL_verifycn_scheme => 'www',
            },
        ) || return( $self->pass_error( HTTP::Promise->error ) );
    }
    elsif( $self->_load_class( 'LWP::UserAgent' ) )
    {
        $ua = eval{ LWP::UserAgent->new(
            timeout             => 30,
            max_size            => $max,
            max_redirect        => 0,
            env_proxy           => 0,
            protocols_allowed   => [ qw( http https ) ],
            parse_head          => 0,
            ssl_opts            =>
            {
                verify_hostname => 1,
                SSL_verify_mode => 1
            }
        ) };
        return( $self->error( "Could not initialise LWP::UserAgent: $@" ) ) if( $@ || !defined( $ua ) );
    }
    else
    {
        return( $self->error( "Neither a supported HTTP::Promise version nor LWP::UserAgent is available." ) );
    }

    my( $resp, $headers );
    my $redirects = 0;
    my $conditional = 0;
    while(1)
    {
        my %cond_headers = ( 'Accept-Encoding' => 'identity' );
        if( !$redirects && defined( $cache_file ) && $cache_file->exists )
        {
            foreach my $pair ( [ etag => 'If-None-Match' ], [ last_modified => 'If-Modified-Since' ] )
            {
                my $value = $cache_meta->{ $pair->[0] };
                next if( !defined( $value ) || ref( $value ) || !length( $value ) || $value =~ /[\x00-\x1f\x7f]/ );
                $cond_headers{ $pair->[1] } = $value;
                $conditional = 1;
            }
        }
        # Neither transport may follow redirects itself. Each destination is authorised before the next request.
        if( $use_http_promise )
        {
            $resp = $ua->get( $url, %cond_headers ) ||
                return( $self->pass_error( $ua->error ) );
        }
        else
        {
            my $req = HTTP::Request->new( GET => $url, [ %cond_headers ] );
            $resp = eval{ $ua->simple_request( $req ) };
            return( $self->error( "GET $url failed: $@" ) ) if( $@ || !defined( $resp ) );
        }

        # HTTP::Promise retains file-backed bodies until they are explicitly purged.
        my $entity    = $use_http_promise ? $resp->entity : undef;
        my $body      = defined( $entity ) ? $entity->body : undef;
        my $file_body = defined( $body ) && $body->isa( 'HTTP::Promise::Body::File' );
        $body->auto_remove(1) if( $file_body );

        # Read the headers directly rather than relying on HTTP::Message method delegation.
        $headers = $resp->headers;
        return( $self->error( "GET $url returned no HTTP headers." ) ) if( !defined( $headers ) );

        my $aborted   = defined( $headers->header( 'Client-Aborted' ) ) || defined( $headers->header( 'X-Died' ) );
        my $encoding  = $headers->header( 'Content-Encoding' );
        my $encoded   = defined( $encoding ) && "$encoding" !~ /\A[ \t]*(?:identity)?[ \t]*\z/i;
        my $read_error;
        $data = undef;
        unless( $aborted || $encoded )
        {
            if( $file_body )
            {
                $data = $self->_hti_read_file( "" . $body->path, $max );
                $read_error = $self->error if( !defined( $data ) );
            }
            elsif( $use_http_promise )
            {
                if( defined( $body ) )
                {
                    # An in-memory body already contains raw bytes. Avoid opening an empty scalar as a stream.
                    my $raw = $body->as_string;
                    return( $self->pass_error( $body->error ) ) if( !defined( $raw ) );
                    $data = $raw->as_string // '';
                }
                else
                {
                    $data = '';
                }
            }
            else
            {
                $data = $resp->content;
            }
        }
        if( $file_body )
        {
            my $purged = eval{ $body->purge };
            return( $self->error( "Could not remove HTTP response body for '$url': $@" ) ) if( $@ );
            return( $self->pass_error( $body->error ) ) if( !defined( $purged ) );
            $body->auto_remove(0);
        }
        return( $self->error( "GET $url was aborted or exceeded max_bytes." ) ) if( $aborted );
        return( $self->error( "GET $url returned unsupported Content-Encoding '$encoding'." ) ) if( $encoded );
        return( $self->pass_error( $read_error ) ) if( defined( $read_error ) );
        return( $self->error( "GET $url returned no readable response content." ) ) if( !defined( $data ) );
        my $size = do{ use bytes; length( $data ) };
        return( $self->error( "GET $url exceeded max_bytes." ) ) if( $size > $max );
        last unless( $resp->code =~ /\A(?:301|302|303|307|308)\z/ );
        return( $self->error( "Too many redirects while fetching '$url'." ) ) if( ++$redirects > 5 );
        my $location = $headers->header( 'Location' );
        return( $self->error( "Redirect from '$url' has no Location." ) ) if( !defined( $location ) || !length( $location ) );
        my $next = $self->_hti_resolve_url( $location, $url ) || return( $self->pass_error );
        $target = $self->_hti_authorise_url( $next, $opts ) || return( $self->pass_error );
        $url = $target->{url};
    }

    if( $resp->code == 304 && !$redirects && $conditional && defined( $cache_file ) && $cache_file->exists )
    {
        $data = $self->_hti_read_file( "$cache_file", $max );
        return( $self->pass_error ) if( !defined( $data ) );
        $mime_type = $cache_meta->{mime_type} // 'application/octet-stream';
    }
    elsif( $resp->is_success )
    {
        $mime_type = $headers->header( 'Content-Type' ) // 'application/octet-stream';
        $mime_type = "$mime_type";
        $mime_type =~ s/;.*//s;
        $mime_type ||= 'application/octet-stream';
        # Do not cache redirected responses under the original URL.
        if( !$redirects && defined( $cache_file ) && length( $data ) )
        {
            my %meta = ( mime_type => $mime_type );
            my $etag = $headers->header( 'ETag' );
            my $lm = $headers->header( 'Last-Modified' );
            $meta{etag} = $etag if( defined( $etag ) && length( $etag ) );
            $meta{last_modified} = $lm if( defined( $lm ) && length( $lm ) );
            $cache_file->save( $data ) && $sidecar->unload_json( \%meta );
        }
    }
    else
    {
        return( $self->error( "GET $url failed: " . $resp->status_line ) );
    }
    return( { data => $data, mime_type => $mime_type, url => $url } );
}

# _hti_find_nodes( $dom, $tag )
# Returns an arrayref of nodes matching the given tag name.
# Works with both HTML::Object::DOM and HTML::TreeBuilder.
sub _hti_find_nodes
{
    my( $self, $dom, $tag ) = @_;
    # HTML::Object::DOM for now, but could be other classes in the future.
    if( ref( $dom ) && $dom->can( 'getElementsByTagName' ) )
    {
        my $list = $dom->getElementsByTagName( $tag );
        # If we had an error, we pass it along.
        return( $dom->pass_error ) if( !defined( $list ) && $dom->can( 'error' ) && $dom->can( 'pass_error' ) && $dom->error );
        return( defined( $list ) ? [ $list->list ] : [] );
    }
    # HTML::Object::Element and HTML::TreeBuilder both expose find_by_tag_name(), which
    # returns a Module::Generic::Array-like object with a list() method.
    elsif( ref( $dom ) && $dom->can( 'find_by_tag_name' ) )
    {
        # Because HTML::TreeBuilder returns an array while HTML::Object::Element returns
        # an array object.
        my @list = $dom->find_by_tag_name( $tag );
        return( $dom->pass_error ) if( !scalar( @list ) && $dom->can( 'error' ) && $dom->can( 'pass_error' ) && $dom->error );
        my $list = scalar( @list )
            ? ( scalar( @list ) == 1 && defined( $list[0] ) && Scalar::Util::reftype( $list[0] ) eq 'ARRAY' )
                ? ( Scalar::Util::blessed( $list[0] ) && $list[0]->can( 'list' ) )
                    ? [ $list[0]->list ]
                    : [ @{$list[0]} ]
                : \@list
            : [];
        return( $list );
    }
    return( [] );
}

# Returns the normalised HTTP origin, including the effective port.
sub _hti_origin
{
    my( $self, $url ) = @_;
    return( $self->error( "Invalid HTTP or HTTPS URL '$url'." ) ) if( $url =~ /[\x00-\x20\x7f\\]/ || $url !~ m{\Ahttps?://(?:[a-z0-9.-]+|\[[a-f0-9:.]+\])(?::[0-9]+)?(?:[/?#]|\z)}i );
    my $uri = eval{ URI->new( $url ) };
    return( $self->error( "Invalid HTTP or HTTPS URL '$url': $@" ) ) if( $@ || !defined( $uri ) );
    my $port = $uri->port;
    return( $self->error( "Invalid port in '$url'." ) ) if( $port !~ /\A[0-9]+\z/ || $port < 1 || $port > 65535 );
    return( join( '|', lc( $uri->scheme ), lc( $uri->host ), 0 + $port ) );
}

# _hti_parse_html( $html )
# Parses an HTML string and returns a DOM object.
# Tries HTML::Object::DOM first, then HTML::TreeBuilder.
sub _hti_parse_html
{
    my( $self, $html ) = @_;
    if( $self->_load_class( 'HTML::Object::DOM' ) )
    {
        my $parser = HTML::Object::DOM->new( debug => $self->debug );
        my $dom = $parser->parse( $html ) ||
            return( $self->error( "HTML::Object::DOM parse failed: " . $parser->error ) );
        return( $dom );
    }
    elsif( $self->_load_class( 'HTML::TreeBuilder' ) )
    {
        my $tree = HTML::TreeBuilder->new_from_content( $html );
        return( $tree );
    }
    return( $self->error( "Neither HTML::Object::DOM nor HTML::TreeBuilder is available." ) );
}

# Validates the caller's resource policy before processing any URLs.
sub _hti_policy
{
    my( $self, $opts ) = @_;
    $self->_load_class( 'URI' ) || return( $self->pass_error );
    $opts->{_hti_origins} = {};
    if( defined( $opts->{allowed_origins} ) )
    {
        return( $self->error( "The option 'allowed_origins' must be an array reference of HTTP or HTTPS origins." ) ) if( ref( $opts->{allowed_origins} ) ne 'ARRAY' );
        foreach my $url ( @{$opts->{allowed_origins}} )
        {
            return( $self->error( "Invalid entry in allowed_origins." ) ) if( !defined( $url ) || ref( $url ) || $url !~ m{\Ahttps?://[^/?#]+/?\z}i );
            my $origin = $self->_hti_origin( $url ) || return( $self->pass_error );
            $opts->{_hti_origins}->{ $origin } = 1;
        }
    }
    $opts->{max_assets} //= 32;
    $opts->{max_bytes}  //= 5242880;
    foreach my $name ( qw( max_assets max_bytes ) )
    {
        return( $self->error( "The option '$name' must be a positive integer." ) ) if( ref( $opts->{ $name } ) || $opts->{ $name } !~ /\A[1-9][0-9]{0,8}\z/ );
    }
    if( defined( $opts->{file_root} ) )
    {
        return( $self->error( "The option 'file_root' must identify an existing directory." ) ) if( !length( "$opts->{file_root}" ) || "$opts->{file_root}" =~ /\x00/ );
        my $root = $self->new_file( "$opts->{file_root}" );
        return( $self->error( "The option 'file_root' must identify an existing directory." ) ) if( !defined( $root ) || !$root->is_dir );
        $opts->{file_root} = $root;
    }
    return(1);
}

# _hti_attr( $node, $attr )
# Gets an attribute value from a DOM node, compatible with both parsers.
# _hti_process_assets( $raw_html, $opts )
# Core of html_to_inline() and url_to_inline(): parses $raw_html, fetches all external
# assets, rewrites their URLs to cid: references, calls html() with the modified HTML,
# and attaches each asset via attach_inline(). Returns $self.
sub _hti_process_assets
{
    my( $self, $raw_html, $opts ) = @_;

    my $base_url  = $opts->{base_url};
    # By default, this is off, because mail readers ignore CSS anyway.
    my $embed_css = $opts->{embed_css} // 0;

    # NOTE: Parse the HTML
    my $dom = $self->_hti_parse_html( $raw_html ) ||
        return( $self->pass_error );

    # NOTE: Collect assets to embed
    # Each entry: { node => $node, attr => 'src'|'href', url => $abs_url }
    my @assets;
    my %seen_url;

    # <img src="...">
    my $imgs = $self->_hti_find_nodes( $dom, 'img' );
    foreach my $node ( @$imgs )
    {
        my $src = $self->_hti_attr( $node, 'src' ) // '';
        next unless( length( $src ) );
        my $abs = $self->_hti_resolve_url( $src, $base_url ) || next;
        push( @assets, { node => $node, attr => 'src', url => "$abs" } );
    }

    # <body background="...">
    my $bodies = $self->_hti_find_nodes( $dom, 'body' );
    foreach my $node ( @$bodies )
    {
        my $bg = $self->_hti_attr( $node, 'background' ) // '';
        next unless( length( $bg ) );
        my $abs = $self->_hti_resolve_url( $bg, $base_url ) || next;
        push( @assets, { node => $node, attr => 'background', url => "$abs" } );
    }

    # <link rel="stylesheet" href="..."> : only when embed_css is true
    if( $embed_css )
    {
        my $links = $self->_hti_find_nodes( $dom, 'link' );
        foreach my $node ( @$links )
        {
            my $rel  = lc( $self->_hti_attr( $node, 'rel' ) // '' );
            my $href = $self->_hti_attr( $node, 'href' ) // '';
            next unless( $rel eq 'stylesheet' && length( $href ) );
            my $abs = $self->_hti_resolve_url( $href, $base_url ) || next;
            push( @assets, { node => $node, attr => 'href', url => "$abs" } );
        }
    }

    # NOTE: Fetch each asset, assign a Content-ID, rewrite the HTML attribute
    $self->_load_class( 'Data::UUID' ) || return( $self->pass_error );
    my $ug       = Data::UUID->new;
    my $hostname = $self->_default_domain;

    my $attempts = 0;
    my $limit_warned = 0;
    foreach my $asset ( @assets )
    {
        my $url = $asset->{url};

        # Reuse Content-ID if the same URL appears more than once
        my $cid;
        if( exists( $seen_url{ $url } ) )
        {
            $cid = $seen_url{ $url };
            $self->_hti_set_attr( $asset->{node}, $asset->{attr}, "cid:${cid}" ) if( defined( $cid ) );
            next;
        }

        # Count failed attempts too, and never retry the same failed URL during this pass.
        if( $attempts >= $opts->{max_assets} )
        {
            warn( "The max_assets limit has been reached; additional resources are left unchanged.\n" ) if( !$limit_warned++ && $self->_is_warnings_enabled( 'Mail::Make' ) );
            next;
        }
        $attempts++;
        $seen_url{ $url } = undef;
        my $result = $self->_hti_fetch( $url, $opts );
        unless( defined( $result ) )
        {
            # Non-fatal: leave the URL unchanged and log a warning
            warn( "Could not fetch '$url': " . ( $self->error // 'unknown error' ) ) if( $self->_is_warnings_enabled( 'Mail::Make' ) );
            next;
        }

        my $data      = ref( $result->{data} ) ? "${\$result->{data}}" : $result->{data};
        my $mime_type = $result->{mime_type} // 'application/octet-stream';

        # Derive extension from mime type or URL
        my $ext = $self->_hti_ext_for( $url, $mime_type );

        $cid = lc( $ug->create_str ) . ( length( $ext ) ? ".${ext}" : '' ) . '@' . $hostname;
        $seen_url{ $url } = $cid;

        # Rewrite the src/href attribute to cid:...
        $self->_hti_set_attr( $asset->{node}, $asset->{attr}, "cid:${cid}" );

        # Attach the asset as an inline part
        $self->attach_inline(
            data => $data,
            type => $mime_type,
            cid  => $cid,
        ) || return( $self->pass_error );
    }

    # Serialise the modified DOM back to HTML
    my $modified_html = $self->_hti_serialise( $dom );

    # Set the HTML body part
    my %html_opts;
    $html_opts{charset}  = $opts->{charset}  if( exists( $opts->{charset} ) );
    $html_opts{encoding} = $opts->{encoding} if( exists( $opts->{encoding} ) );
    $self->html( $modified_html, %html_opts ) || return( $self->pass_error );

    return( $self );
}

# Reads a regular file without allowing its size to exceed the configured limit.
sub _hti_read_file
{
    my( $self, $path, $max ) = @_;
    return( $self->error( "File '$path' is not a regular file." ) ) if( !-f( $path ) );
    sysopen( my $fh, $path, Fcntl::O_RDONLY() | Fcntl::O_NONBLOCK() ) || return( $self->error( "Could not open '$path': $!" ) );
    return( $self->error( "File '$path' is not a regular file or exceeds max_bytes." ) ) if( !-f( $fh ) || -s( $fh ) > $max );
    binmode( $fh, ':raw' ) || return( $self->error( "Could not set binary mode for '$path': $!" ) );
    my $data = '';
    while(1)
    {
        my $remaining = $max - length( $data ) + 1;
        my $n = sysread( $fh, my $chunk, $remaining < 65536 ? $remaining : 65536 );
        return( $self->error( "Could not read '$path': $!" ) ) if( !defined( $n ) );
        last if( !$n );
        $data .= $chunk;
        return( $self->error( "File '$path' exceeds max_bytes." ) ) if( length( $data ) > $max );
    }
    close( $fh ) || return( $self->error( "Could not close '$path': $!" ) );
    return( $data );
}

# _hti_resolve_url( $url, $base_url )
# Resolves a potentially relative URL against base_url.
# Accepts file:// URIs. Returns the absolute URL string, or undef on error.
sub _hti_resolve_url
{
    my( $self, $url, $base_url ) = @_;
    return unless( defined( $url ) && length( $url ) );
    return( $self->error( "Invalid resource URL." ) ) if( $url =~ /[\x00-\x20\x7f\\]/ );
    # Already absolute (http://, https://, file:)
    if( $url =~ m{\A[a-z][a-z0-9+.-]*:}i )
    {
        return( $url );
    }
    unless( defined( $base_url ) && length( $base_url ) )
    {
        return( $self->error( "'base_url' is required to resolve relative URL '$url'." ) );
    }
    $self->_load_class( 'URI' ) || return( $self->pass_error );
    local $@;
    my $abs = eval
    {
        URI->new_abs( $url, $base_url )->as_string;
    };
    if( $@ || !defined( $abs ) )
    {
        return( $self->error( "Could not resolve '$url' against '$base_url': $@" ) );
    }
    return( $abs );
}

# _hti_serialise( $dom )
# Serialises a DOM object back to an HTML string.
sub _hti_serialise
{
    my( $self, $dom ) = @_;
    # HTML::Object::DOM
    if( $dom->can( 'as_string' ) )
    {
        return( $dom->as_string );
    }
    # HTML::TreeBuilder
    if( $dom->can( 'as_HTML' ) )
    {
        return( $dom->as_HTML( '', "	" ) );
    }
    return( '' );
}

# _hti_set_attr( $node, $attr, $value )
# Sets an attribute value on a DOM node, compatible with both parsers.
sub _hti_set_attr
{
    my( $self, $node, $attr, $value ) = @_;
    # Fallback to W3C setAttribute() with HTML::Object::DOM
    if( $node->can( 'setAttribute' ) )
    {
        return( $node->setAttribute( $attr, $value ) );
    }
    # HTML::Object::DOM and HTML::TreeBuilder both support attr( $name, $value )
    elsif( $node->can( 'attr' ) )
    {
        return( $node->attr( $attr, $value ) );
    }
    return;
}

# Parse a mailbox list, rejecting invalid entries before any SMTP transaction.
sub _parse_addresses
{
    my( $self, $raw ) = @_;
    return( $self->error( "No address list was provided." ) ) if( !defined( $raw ) || !length( $raw ) );
    $raw = "$raw";
    $raw =~ s/\r?\n[ \t]+/ /g;
    return( $self->error( "Invalid control character in address list." ) ) if( $raw =~ /[\x00-\x08\x0A-\x1F\x7F]/ );
    $self->_load_class( 'Email::Address::XS' ) || return( $self->pass_error );
    local $@;
    my @addresses = eval{ Email::Address::XS->parse( $raw ) };
    return( $self->error( "Unable to parse email address list: $@" ) ) if( $@ );
    foreach my $address ( @addresses )
    {
        return( $self->error( "Invalid mailbox in email address list." ) ) unless( $address->is_valid );
        my $spec = $address->address;
        return( $self->error( "Invalid mailbox in email address list." ) ) if( !defined( $spec ) || !length( $spec ) || $spec =~ /[\x00-\x1F\x7F]/ );
    }
    return( \@addresses );
}

# NOTE: STORABLE support
sub STORABLE_freeze { CORE::return( CORE::shift->FREEZE( @_ ) ); }

sub STORABLE_thaw   { CORE::return( CORE::shift->THAW( @_ ) ); }

1;
# NOTE: POD
__END__

=encoding utf-8

=head1 NAME

Mail::Make - Strict, Fluent MIME Email Builder

=head1 SYNOPSIS

    use Mail::Make;

    # Fluent API
    my $mail = Mail::Make->new
        ->from( 'hello@example.com' )
        ->to( 'jack@example.jp' )
        ->subject( "Q4 Report - Yamato, Inc." )
        ->plain( "Please find the report attached." )
        ->html( '<p>Please find the report <b>attached</b>.</p>' )
        ->attach_inline(
            path => '/var/www/images/Yamato,Inc-Logo.png',
            type => 'image/png',
            cid  => 'logo@yamato-inc',
        )
        # Positional shorthand; path, type, and filename are auto-detected
        ->attach( '/path/to/report.pdf' )
    
        # Explicit form, which overrides type and filename
        ->attach(
            path     => '/tmp/Q4-Report.pdf',
            type     => 'application/pdf',
            filename => 'Q4 Report 2025.pdf',
        );

    # Plain text only
    my $mail = Mail::Make->new
        ->from(    'hello@example.com' )
        ->to(      'jack@example.jp' )
        ->subject( 'Hello' )
        ->plain(   "Hello there.\n" )
        ->smtpsend( Host => 'smtp.example.com' );

    # HTML only
    Mail::Make->new
        ->from(    'hello@example.com' )
        ->to(      'jack@example.jp' )
        ->subject( 'Hello' )
        ->html(    '<p>Hello there.</p>' )
        ->smtpsend( Host => 'smtp.example.com' );

    # Plain text + HTML alternative
    Mail::Make->new
        ->from(    'hello@example.com' )
        ->to(      'jack@example.jp' )
        ->subject( 'Hello' )
        ->plain(   "Hello there.\n" )
        ->html(    '<p>Hello there.</p>' )
        ->smtpsend( Host => 'smtp.example.com' );

    # HTML with manually managed inline images (cid: already in your HTML)
    Mail::Make->new
        ->from(    'hello@example.com' )
        ->to(      'jack@example.jp' )
        ->subject( 'Hello' )
        ->plain(   "Hello there.\n" )
        ->related(
            html   => '<p><img src="cid:logo.png@example.com"> Hello.</p>',
            inline => [
                { path => '/var/www/images/logo.png', type => 'image/png', id => 'logo.png@example.com' },
            ],
        )
        ->smtpsend( Host => 'smtp.example.com' );

    # HTML with automatic asset embedding (URLs rewritten to cid: automatically) using
    # either HTML::Object::DOM or HTML::TreeBuilder, whichever is available.
    Mail::Make->new
        ->from(    'hello@example.com' )
        ->to(      'jack@example.jp' )
        ->subject( 'Hello' )
        ->plain(   "Hello there.\n" )
        ->html_to_inline(
            html     => '<p><img src="/images/logo.png"> Hello.</p>',
            base_url => 'https://www.example.com',
        )
        ->smtpsend( Host => 'smtp.example.com' );

    # Attachments with positional shorthand (path, type, filename auto-detected)
    Mail::Make->new
        ->from(    'hello@example.com' )
        ->to(      'jack@example.jp' )
        ->subject( 'Q4 Report' )
        ->plain(   "Please find the report attached.\n" )
        ->attach( '/path/to/report.pdf' )
        ->smtpsend( Host => 'smtp.example.com' );

    # Attachments with explicit form
    Mail::Make->new
        ->from(    'hello@example.com' )
        ->to(      'jack@example.jp' )
        ->subject( 'Q4 Report' )
        ->plain(   "Please find the report attached.\n" )
        ->attach(
            path     => '/tmp/Q4-Report.pdf',
            type     => 'application/pdf',
            filename => 'Q4 Report 2025.pdf',
        )
        ->smtpsend( Host => 'smtp.example.com' );

    # Full message: plain + HTML with inline images + attachment
    my $mail = Mail::Make->new
        ->from(    'hello@example.com' )
        ->to(      'jack@example.jp' )
        ->subject( "Q4 Report - Yamato, Inc." )
        ->plain(   "Please find the report attached.\n" )
        ->related(
            html   => '<p><img src="cid:logo@yamato-inc"> Please find the report <b>attached</b>.</p>',
            inline => [
                { path => '/var/www/images/logo.png', type => 'image/png', id => 'logo@yamato-inc' },
            ],
        )
        ->attach( '/tmp/Q4-Report.pdf' );

    my $raw = $mail->as_string || die( $mail->error );

    # Scalar-ref form with no string copy, useful for large messages
    my $raw_ref = $mail->as_string_ref || die( $mail->error );
    print $$raw_ref;

    # Write directly to a filehandle, so no in-memory buffering
    open( my $fh, '>', '/tmp/message.eml' ) or die( $! );
    $mail->print( $fh ) || die( $mail->error );

    # Hash-based alternative constructor
    my $mail2 = Mail::Make->build(
        from    => 'hello@example.com',
        to      => [ 'jack@example.jp' ],
        subject => 'Hello',
        plain   => "Hi there.\n",
        related => {
            html   => '<p><img src="cid:logo@example.com"> Hi there.</p>',
            inline => [
                { path => '/var/www/images/logo.png', type => 'image/png', id => 'logo@example.com' },
            ],
        },
        attach  => '/tmp/report.pdf',
    ) || die( Mail::Make->error );

    # Hash-based with automatic asset embedding
    my $mail3 = Mail::Make->build(
        from           => 'hello@example.com',
        to             => [ 'jack@example.jp' ],
        subject        => 'Hello',
        plain          => "Hi there.\n",
        html_to_inline => {
            html     => '<p><img src="/images/logo.png"> Hi there.</p>',
            base_url => 'https://www.example.com',
        },
    ) || die( Mail::Make->error );

    # Direct access to the envelope headers object
    my $h = $mail->headers;
    $h->set( 'X-Priority' => '1' );

=head1 VERSION

    v0.24.0

=head1 DESCRIPTION

C<Mail::Make> is a strict, validating MIME email builder with a fluent interface.

All RFC 2822 envelope fields (C<From>, C<To>, C<Cc>, C<Bcc>, C<Subject>, C<Date>, C<Message-ID>, C<In-Reply-To>, C<References>, C<Reply-To>, C<Sender>) are stored in a L<Mail::Make::Headers> instance accessible via L</headers>, eliminating any duplication between C<Mail::Make>'s own fields and the final entity's headers.

The MIME structure is assembled lazily when L</as_entity>, L</as_string>, or L</print> is called. Structure selection is automatic:

=over 4

=item * plain only → C<text/plain>

=item * html only → C<text/html>

=item * plain + html → C<multipart/alternative>

=item * above + inline parts → wrapped in C<multipart/related>

=item * above + attachments → wrapped in C<multipart/mixed>

=back

Non-ASCII display names in address fields and non-ASCII subjects are RFC 2047 encoded automatically.

L</as_string> returns a plain string, consistent with C<MIME::Entity::stringify>.

L</as_string_ref> returns a B<scalar reference> to avoid a string copy, useful for large messages. L</print> writes directly to a filehandle without buffering the message in memory at all, and is the recommended approach for very large messages.

When L</use_temp_file> is set, or the assembled message size would exceed L</max_body_in_memory_size>, L</as_string_ref> spools to a temporary file during serialisation and reads it back, keeping peak memory use to a single copy rather than two overlapping buffers.

=head1 CONSTRUCTOR

=head2 new( [%opts] )

Creates a new C<Mail::Make> object. Takes an hash or hash reference of options. Supported options are:

=over 4

=item * C<max_body_in_memory_size>

Sets the byte threshold above which L</as_string_ref> spools to a temporary file rather than building the message in RAM. Set to C<0> or C<undef> to disable the threshold entirely. Default: C<$Mail::Make::MAX_BODY_IN_MEMORY_SIZE> (1 MiB).

=item * C<use_temp_file>

When true, L</as_string_ref> always spools to a temporary file regardless of message size. Useful when you know the message will be large, or when you want to bound peak memory use unconditionally. Default: false.

=back

=head2 build( %params )

An alternate hash-based constructor.

Takes an hash or hash reference of options.

Recognised parameters are: L<from|/from>, L<to|/to>, L<cc|/cc>, L<bcc|/bcc>, L<date|/date>, L<reply_to|/reply_to>, L<sender|/sender>, L<subject|/subject>, L<in_reply_to|/in_reply_to>, L<message_id|/message_id>, L<references|/references>, L<plain|/plain>, L<html|/html>, C<plain_opts>, C<html_opts>, C<attach>, C<related>, C<html_to_inline>, C<url_to_inline>, C<headers>.

When using the standard mail envelop headers, C<build> will call each respective method, such as L<from|/from>, L<to|/to>, etc.

When passing the C<plain> parameter, it will call L<plain|/plain>, and passing it the optional hash reference of parameters provided with C<plain_opts>

Likewise when passing the C<html> parameter, it will call L<html|/html>, and passing it the optional hash reference of parameters provided with C<html_opts>

The C<attach> parameter accepts one of the following forms:

=over 4

=item * A plain scalar or stringifiable object resolving to an existing file; C<path>, C<type>, and C<filename> are auto-detected:

    attach => 'report.pdf'

=item * An array reference of plain scalars for multiple attachments; likewise C<path>, C<type>, and C<filename> are auto-detected:

    attach => [ 'report.pdf', 'log.pdf' ]

=item * An array reference of hash references for full control over each attachment:

    attach => [
        { path => 'report.pdf', filename => 'Q4 Report.pdf' },
        { path => 'log.pdf',    filename => 'Access Log.pdf' },
    ]

=item * A mix of both forms is also accepted:

    attach => [ 'report.pdf', { path => 'log.pdf', filename => 'Access Log.pdf' } ]

=back

If C<type> is not provided in any of the above forms, it is auto-detected from the file content using L<Module::Generic::File::Magic>.

Each element is forwarded to L</attach>, so all options supported by L</attach> are available in the hash reference form.

The C<related> parameter accepts a hash reference with at least a C<html> key, forwarded to L</related>:

    related => {
        html   => '<p><img src="cid:logo@example.com"> Hello.</p>',
        inline => [
            { path => '/var/www/images/logo.png', type => 'image/png', id => 'logo@example.com' },
        ],
    }

The C<html_to_inline> parameter accepts a hash reference with at least an C<html> key, forwarded to L</html_to_inline>:

    html_to_inline => {
        html     => '<p><img src="/images/logo.png"> Hello.</p>',
        base_url => 'https://www.example.com',
    }

The C<url_to_inline> parameter accepts a hash reference with at least a C<url> key, forwarded to L</url_to_inline>:

    url_to_inline => {
        url => 'https://www.example.com/newsletter/confirm.html',
    }

You can also provide additional mail envelop headers by providing the parameter C<headers> as an hash reference.

For each element of that hash reference, it will call L<header/header>

Returns the populated C<Mail::Make> object, or upon error, set an L<error object|Mail::Make::Exception>, and returns C<undef> in scalar context or an empty list in list context.

=head1 FLUENT METHODS

All setter methods return C<$self> to allow chaining. Called without arguments, they act as getters and return the stored value (delegating to the internal L<Mail::Make::Headers> object).

=head2 attach( %opts )

    # Positional shorthand: path, type, and filename are auto-detected
    $mail->attach( '/path/to/report.pdf' );

    # Explicit form
    $mail->attach(
        path     => $pdf_path,
        type     => 'application/pdf',
        filename => 'report.pdf',
    ); # returns $mail

Adds a downloadable attachment, and returns the current instance for chaining.

Takes either a single positional file path as a shorthand, or an hash or hash reference of parameters.

When a single plain scalar or stringifiable object is provided and it resolves to an existing file on disk, C<path>, C<type>, and C<filename> are set automatically. Additional named options may still be passed after the path:

    $mail->attach( '/path/to/report.pdf', encoding => 'base64' );

Requires either C<path> or C<data> when using the named-parameter form.

Options are:

=over 4

=item * C<charset>

The optional charset of the attachment.

=item * C<description>

A short description.

=item * C<encoding>

The encoding of the attachment, such as C<zip>, C<gzip>, C<bzip2>, etc..

=item * C<filename>

The attachment filename as displayed to the reader.

=item * C<type>

The attachment mime-type.

=back

All parameters are forwarded to L<Mail::Make::Entity/build>.

=head2 attach_inline( %opts )

    $mail->attach_inline(
        path     => $img_path,
        type     => 'image/png',
        filename => 'Yamato,Inc-Logo.png',
        cid      => 'logo@yamato-inc',
    ); # returns $mail

Adds an inline part (e.g. an embedded image referenced via C<cid:> in HTML), and returns the current instance for chaining.

Takes an hash or hash reference of parameters.

Requires either <path> or C<data> and either C<id> or C<cid>.

Supported parameters are:

=over 4

=item * C<boundary>

The boundary used.

=item * C<charset>

The optional charset of the attachment.

=item * C<cid> or C<id>

The attachment ID (C<Content-ID>)

=item * C<data>

The attachement raw data.

=item * C<debug>

An unsigned integer to enable debugging.

=item * C<description>

A short description.

See also C<path> for an alternative.

=item * C<disposition>

Can be either C<attachment> or C<inline>

=item * C<encoding>

The encoding of the attachment, such as C<zip>, C<gzip>, C<bzip2>, etc..

=item * C<filename>

The attachment filename as displayed to the reader.

=item * C<path>

The attachment file path.

See also C<data> for an alternative.

=item * C<type>

The attachment mime-type.

=back

=head2 bcc( @addresses )

    $mail->bcc( qw( hello@example.com john@example.jp ) );

    $mail->bcc( [qw( hello@example.com john@example.jp )] );

Accumulates one or more BCC addresses. May be called multiple times.

This takes either an array reference or a list of e-mail addresses, encode them if necessary, and add them to the C<Bcc> mail envelop header as a comma-separated value using L<Mail::Make::Headers/push_header>

When called as a mutator, it returns the current instance of L<Mail::Make::Headers>, otherwise, as an accessor, it returns the current value of the mail envelop header.

=head2 cc( @addresses )

    $mail->cc( qw( hello@example.com john@example.jp ) );

    $mail->cc( [qw( hello@example.com john@example.jp )] );

Accumulates one or more CC addresses.

This takes either an array reference or a list of e-mail addresses, encode them if necessary, and add them to the C<Cc> mail envelop header as a comma-separated value using L<Mail::Make::Headers/push_header>

When called as a mutator, it returns the current instance of L<Mail::Make::Headers>, otherwise, as an accessor, it returns the current value of the mail envelop header.

=head2 date( [$date_string_or_epoch] )

Gets or sets the C<Date> header.

Accepts a Unix epoch integer (converted to RFC 5322 format automatically) or a pre-formatted RFC 5322 string.

Delegates to L<Mail::Make::Headers/date>. If not set explicitly, the current date and time are used when L</as_entity> is first called.

When called as a mutator, it returns the current instance of L<Mail::Make::Headers>, otherwise, as an accessor, it returns the current value of the mail envelop header.

=head2 from( [$address] )

    $mail->from( 'hello@example.com' );

Gets or sets the C<From> header by calling L<Mail::Make::Headers/set>.

Non-ASCII display names are RFC 2047 encoded automatically.

When called as a mutator, it returns the current instance of L<Mail::Make>, otherwise, as an accessor, it returns the current value of the mail envelop header.

=head2 header( $name [, $value] )

    $mail->header( 'X-Mailer' => 'MySoft/v1.0.0' ); # returns $mail
    # or
    $mail->header( X_Mailer => 'MySoft/v1.0.0' ); # returns $mail

    my $software = $mail->header( 'X-Mailer' );

With two arguments: appends an arbitrary header to the envelope using L<push_header|Mail::Make::Headers/push_header> semantics (does not replace an existing field of the same name).

Returns the current instance of C<Mail::Make>

With one argument: returns the current value of the named header.

=head2 headers()

    my $headers = $mail->headers; # Mail::Make::Headers

Returns the internal L<Mail::Make::Headers> object. Use this for operations not covered by the fluent methods, such as setting C<X-*> headers or reading back any field.

=head2 html( $content [, %opts] )

    $mail->html( '<p>Hello world</p>', {
        charset     => 'utf-8',
        encoding    => 'quoted-printable',
    }); # returns $mail

Adds a C<text/html> body part, and returns the current instance for chaining.

If an error occurs, it sets an L<exception object|Mail::Make::Exception>, and returns C<undef> in scalar context, or an empty list in list context.

This takes an optional hash or hash reference of the following parameters:

=over 4

=item * C<charset>

The character set used for thise HTML data.

Defaults to C<utf-8>

=item * C<data>

The HTML data.

=item * C<encoding>

Can be C<quoted-printable> or C<base64>

Defaults to C<quoted-printable>

=back

=head2 html_to_inline( %opts )

    # Fluent form
    $mail->plain( "Hello.\n" )
         ->html_to_inline(
             html     => '<p><img src="/images/logo.png"> Hello.</p>',
             base_url => 'https://www.example.com',
         );

    # HTML only, no plain text alternative
    $mail->html_to_inline(
        html     => '<p><img src="/images/logo.png"> Hello.</p>',
        base_url => 'https://www.example.com',
    );

Parses the HTML, fetches authorised external assets (images, body background images, and optionally CSS), rewrites their URLs to C<cid:UUID.ext@hostname>, sets the HTML body via L</html>, and attaches each asset as an inline part via L</attach_inline>. Returns C<$self> for chaining.

Assets that cannot be fetched are left unchanged and a warning is emitted (suppressible with C<no warnings 'Mail::Make'>).

Supported options are:

=over 4

=item * C<base_url>

The base URL used to resolve relative and absolute-path URLs, such as C</images/logo.png>. Required for HTTP and HTTPS assets, even when their URLs are absolute. Only the same scheme, host and effective port are authorised by default. An explicit base URL is a trusted caller input. A C<file:///path> URI is accepted with C<file_root>.

=item * C<cache_dir>

Path to a directory for persistent caching. Each directly fetched HTTP resource is stored on disk as C<hti-v1-SHA256(url).ext>, with a sidecar C<hti-v1-SHA256(url).ext.json> file holding the C<ETag> and C<Last-Modified> values used for subsequent conditional requests (C<If-None-Match> or C<If-Modified-Since>). Old cache entries are not used. The directory must be trusted and not writable by untrusted users. Redirected responses and local files are not cached on disk. Duplicate asset URLs share a Content-ID during a single processing pass.

=item * C<charset>

Charset for the HTML part. Forwarded to L</html>. Default: C<utf-8>.

=item * C<embed_css>

Boolean. When true, C<< <link rel="stylesheet" href="..."> >> assets are also fetched and embedded as inline parts. Default: C<0>.

=item * C<encoding>

Content-Transfer-Encoding for the HTML part. Forwarded to L</html>. Default: C<quoted-printable>.

=item * C<allowed_origins>

Optional array reference of additional trusted HTTP or HTTPS origins (for example, C<["https://cdn.example.com"]>). A trusted HTTP or HTTPS base URL remains required. This option applies to assets, including their redirects, but does not expand the authorised origin of the initial page.

=item * C<file_root>

An existing local directory explicitly authorised by the caller. Local file URIs are disabled by default, including the initial page in C<url_to_inline()>. Files must resolve to regular files within this directory after resolving symbolic links and traversal components. File resources cannot be fetched from an HTTP or HTTPS base URL. The directory, resource paths within it and their ancestors must not be mutable by untrusted local users during processing.

=item * C<max_assets>

Maximum number of distinct asset URLs attempted per processing pass, including failed attempts. Default: C<32>. Additional URLs are left unchanged.

=item * C<max_bytes>

Maximum number of bytes per fetched page or asset, including cached resources. Default: C<5242880> (5 MiB). Both limits must be positive integers of at most nine digits.

=item * C<html>

Required. The raw HTML string to process.

=back

If an error occurs, it sets an L<exception object|Mail::Make::Exception>, and returns C<undef> in scalar context or an empty list in list context.

HTTP fetching requires L<LWP::UserAgent> (and L<LWP::Protocol::https> for HTTPS). Environment proxy settings are not imported. Up to five redirects are permitted, each within an authorised origin (the initial page may only redirect within its own origin). L<HTTP::Promise> v0.7.6 is not used for this operation because its C<max_size> option is not enforced during response body reads. It must enforce this limit before it can be used as a transport here. The caller must choose a trusted origin and must not derive C<url> or C<base_url> from untrusted input without independently authorising it. Same-origin checking compares the scheme, host and effective port, not the IP address obtained by DNS resolution. It is not a general network sandbox or a defence against DNS rebinding. If the origin can be influenced by an untrusted party, the caller must independently restrict the network destinations that can be reached. URLs left unchanged may still be loaded by a recipient's mail reader; these methods are not HTML sanitisers.

=head2 in_reply_to( [$mid] )

    $mail->in_reply_to( 'dave.null@example.com' ); # Returns $mail
    my $email = $mail->in_reply_to;

Gets or sets the C<In-Reply-To> header.

In mutator mode, this sets the C<In-Reply-To> mail envelop header using L<Mail::Make::Headers/set>, and returns the current instance of C<Mail::Make>, and in accessor mode, this returns the current value for the mail envelop header C<In-Reply-To>

If an error occurs, it sets an L<exception object|Mail::Make::Exception>, and returns C<undef> in scalar context, or an empty list in list context.

=head2 message_id( [$mid | \%opts] )

    $mail->message_id( '2adefb89-a26a-4cf1-91c7-1413b13cfd0f@local' ); # Returns $mail
    $mail->message_id( '2adefb89-a26a-4cf1-91c7-1413b13cfd0f@local', { strict => 1 } ); # Returns $mail
    $mail->message_id({ generate => 1, domain => 'example.com' });
    $mail->message_id( undef ); # remove the message ID
    my $msgid = $mail->message_id;

Gets or sets the C<Message-ID>. Auto-generated when L</as_entity> is called if not explicitly set.

Delegates to L<Mail::Make::Headers/message_id>.

If an error occurs, it sets an L<exception object|Mail::Make::Exception>, and returns C<undef> in scalar context, or an empty list in list context.

This takes an optional hash reference of the following parameters:

=over 4

=item * C<domain>

The domain name to use when generating the message ID.

=item * C<generate>

If set to true, then L<Mail::Make::Headers/message_id> will generate the message ID.

If the option C<domain> is not provided, it will use L<Sys::Hostname/hostname> to guess the domain name.

=item * C<strict>

A boolean value (C<1> or C<0>).

When this is set to true, L<message_id>|Mail::Make::Headers/message_id> will call C<_validate_message_id_value> in L<Mail::Make::Headers> to thoroughly validate the value provided. This means, it will reject the value if:

=over 8

=item 1. It contains any non-ASCII or spaces/control characters.

=item 2. It is not wrapped in angle brackets: C<< < >> and C<< > >>

=item 3. Does not have exactly one at-mark C<@>

=item 4. The local part (the part on the left of the at-mark) contains characters other than:

    [A-Za-z0-9.!#\$%&'\*\+\/=\?\^_`\{\|\}~\-]+

=item 5. The domain part (the part of the right of the at-mark) contains characters other than:

    [A-Za-z0-9](?:[A-Za-z0-9\-\.]*[A-Za-z0-9])?

=back

=back

If an error occurs, it sets an L<exception object|Mail::Make::Exception>, and returns C<undef> in scalar context, or an empty list in list context.

=head2 plain( $content [, %opts] )

    $mail->plain( 'Hello world', {
        charset     => 'utf-8',
        encoding    => 'quoted-printable',
    }); # returns $mail

Adds a C<text/plain> body part, and returns the current instance for chaining.

If an error occurs, it sets an L<exception object|Mail::Make::Exception>, and returns C<undef> in scalar context, or an empty list in list context.

This takes an optional hash or hash reference of the following parameters:

=over 4

=item * C<charset>

The character set used for thise HTML data.

Defaults to C<utf-8>

=item * C<data>

The HTML data.

=item * C<encoding>

Can be C<quoted-printable> or C<base64>

Defaults to C<quoted-printable>

=back

=head2 references( @mids )

    $mail->references( [ $msg_id1, $msg_id2 ] ); # Returns $mail
    $mail->references( $msg_id1, $msg_id2 );     # Returns $mail
    # Removes the header
    $mail->references( undef );                  # Returns $mail
    my @message_ids = $mail->references;
    my $comma_list  = $mail->references;

Accumulates one or more Message-IDs in the C<References> header.

In mutator mode, this returns the current instance of L<Mail::Make>

In accessor mode, this returns a list of message IDs, and in scalar mode, this returns a comma-separate list of message IDs.s

If an error occurs, it sets an L<exception object|Mail::Make::Exception>, and returns C<undef> in scalar context, or an empty list in list context.

=head2 related( %opts )

    # Fluent form with plain text alternative
    $mail->plain( "Hello.\n" )
         ->related(
             html   => '<p><img src="cid:logo@example.com"> Hello.</p>',
             inline => [
                 { path => '/var/www/images/logo.png', type => 'image/png', id => 'logo@example.com' },
             ],
         );

    # HTML only, no plain text alternative
    $mail->related(
        html   => '<p><img src="cid:logo@example.com"> Hello.</p>',
        inline => [
            { path => '/var/www/images/logo.png', type => 'image/png', id => 'logo@example.com' },
        ],
    );

Convenience method that sets the HTML body part and attaches all inline parts in one call. The HTML must already contain C<cid:ID> references matching the C<id> values in the C<inline> list. Returns C<$self> for chaining.

This method is suited to the case where you have already processed the HTML yourself and know the Content-IDs. For automatic URL-to-cid rewriting, use L</html_to_inline> instead.

Supported options are:

=over 4

=item * C<html>

Required. The HTML string, which must already contain C<cid:ID> references for each inline part.

=item * C<html_opts>

Optional hash reference of options forwarded to L</html> (such as C<charset> or C<encoding>).

=item * C<inline>

An array reference of hash references, each forwarded to L</attach_inline>. Each hash reference must supply at least C<id> (or C<cid>) and one of C<path> or C<data>.

=back

If an error occurs, it sets an L<exception object|Mail::Make::Exception>, and returns C<undef> in scalar context or an empty list in list context.

=head2 reply_to( [$address] )

    $mail->reply_to( 'hello@example.com' );

Gets or sets the C<Reply-To> header by calling L<Mail::Make::Headers/set>.

Non-ASCII display names are RFC 2047 encoded automatically.

When called as a mutator, it returns the current instance of L<Mail::Make>, otherwise, as an accessor, it returns the current value of the mail envelop header.

If an error occurs, it sets an L<exception object|Mail::Make::Exception>, and returns C<undef> in scalar context, or an empty list in list context.

=head2 return_path( [$address] )

    $mail->return_path( 'dave.null@example.com' );

Gets or sets the C<Return-Path> header by calling L<Mail::Make::Headers/set>.

Non-ASCII display names are RFC 2047 encoded automatically.

When called as a mutator, it returns the current instance of L<Mail::Make>, otherwise, as an accessor, it returns the current value of the mail envelop header.

If an error occurs, it sets an L<exception object|Mail::Make::Exception>, and returns C<undef> in scalar context, or an empty list in list context.

=head2 sender( [$address] )

    $mail->sender( 'hello@example.com' );

Gets or sets the C<Sender> header by calling L<Mail::Make::Headers/set>.

When called as a mutator, it returns the current instance of L<Mail::Make>, otherwise, as an accessor, it returns the current value of the mail envelop header.

If an error occurs, it sets an L<exception object|Mail::Make::Exception>, and returns C<undef> in scalar context, or an empty list in list context.

=head2 subject( [$string] )

    $mail->subject( '会議議事録' );  # Returns $mail
    $mail->subject;

Gets or sets the C<Subject> by calling L<Mail::Make::Headers/set>.

When called as a mutator, it returns the current instance of L<Mail::Make>, otherwise, as an accessor, it returns the current value of the mail envelop header.

Non-ASCII subjects are RFC 2047 encoded before being stored.

If an error occurs, it sets an L<exception object|Mail::Make::Exception>, and returns C<undef> in scalar context, or an empty list in list context.

=head2 to( @addresses )

    $mail->to( 'hello@example.com' );

Accumulates one or more To addresses. Multiple calls are merged into a single C<To:> field per RFC 5322 §3.6.3 by calling L<Mail::Make::Headers/set>.

Non-ASCII display names are RFC 2047 encoded automatically.

Note that it is up to you to ensure there are no duplicates.

When called as a mutator, it returns the current instance of L<Mail::Make>, otherwise, as an accessor, it returns the current value of the mail envelop header.

If an error occurs, it sets an L<exception object|Mail::Make::Exception>, and returns C<undef> in scalar context, or an empty list in list context.

=head2 url_to_inline( %opts )

    # Fluent form
    $mail->plain( "Hello.\n" )
         ->url_to_inline( url => 'https://www.example.com/newsletter/confirm.html' );

    # HTML only, no plain text alternative
    $mail->url_to_inline( url => 'https://www.example.com/newsletter/confirm.html' );

Fetches the HTML page at C<url>, then processes it exactly like L</html_to_inline>: external assets are fetched, their URLs rewritten to C<cid:> references, and each asset is attached as an inline part via L</attach_inline>. Returns C<$self> for chaining.

The C<base_url> for resolving relative asset URLs defaults to the final page URL after permitted same-origin redirects. The caller may explicitly override the asset origin with a trusted C<base_url>. The initial C<url> must itself be trusted.

Supported options are:

=over 4

=item * C<url>

Required. The URL of the HTML page to fetch and process. C<file:///path> URIs require an explicit C<file_root>.

=item * C<base_url>

Overrides the base URL used to resolve relative asset URLs. When omitted, it is the final page URL.

=item * C<cache_dir>

Same as L</html_to_inline>. Path to a directory for persistent HTTP caching of fetched assets.

=item * C<charset>

Charset for the HTML part. Forwarded to L</html>. Default: C<utf-8>.

=item * C<embed_css>

Boolean. When true, C<< <link rel="stylesheet" href="..."> >> assets are also fetched and embedded. Default: C<0>.

=item * C<encoding>

Content-Transfer-Encoding for the HTML part. Forwarded to L</html>. Default: C<quoted-printable>.

=item * C<allowed_origins>, C<file_root>, C<max_assets>, C<max_bytes>

Same as C<html_to_inline()>. The initial HTML page is also subject to C<max_bytes> and local file restrictions.

=back

If an error occurs, it sets an L<exception object|Mail::Make::Exception>, and returns C<undef> in scalar context or an empty list in list context.

=head1 OUTPUT METHODS

=head2 as_entity

    my $entity = $mail->as_entity; # Returns a Mail::Make::Entity object

Assembles and returns the top-level L<Mail::Make::Entity> based on the various content that has been specified, such as plain text, html mail, attachments, or inline attachments.

The MIME structure is selected automatically (see L</DESCRIPTION>). Envelope headers are merged into the entity using C<init_header> semantics: fields already set on the entity (C<Content-Type>, C<MIME-Version>, etc.) are never overwritten.

If no C<Message-ID> is set yet, it will compute one.

C<MIME-Version> will be set to C<1.0> no matter what value may have been set previously.

The computed value is cached, so repetitive calls will return the cached value.

If an error occurs, it sets an L<exception object|Mail::Make::Exception>, and returns C<undef> in scalar context, or an empty list in list context.

=head2 as_string

    my $string = $mail->as_string;

Assembles the message and returns it as a plain string, consistent with C<MIME::Entity::stringify>. This is the form suitable for direct printing, string interpolation, and most downstream consumers.

For large messages, prefer L</print> (no buffering) or L</as_string_ref> (no copy on return).

This method calls L</as_entity>, and returns the value returned by L<Mail::Make::Entity/as_string>, passing it whatever value was provided.

If an error occurs, it sets an L<exception object|Mail::Make::Exception>, and returns C<undef> in scalar context, or an empty list in list context.

=head2 as_string_ref

    my $scalar_ref = $mail->as_string_ref;

Assembles the message and returns it as a B<scalar reference> (or a L<Module::Generic::Scalar> object, which stringifies as needed). No extra string copy is made during the fast path.

When L</use_temp_file> is true, B<or> the serialised entity size returned by L<Mail::Make::Entity/length> exceeds L</max_body_in_memory_size>, the message is written to a C<Module::Generic::Scalar> buffer via its in-memory filehandle.
This keeps peak RAM use to a single copy of the assembled message.

If an error occurs, it sets an L<exception object|Mail::Make::Exception>, and returns C<undef> in scalar context, or an empty list in list context.

=head2 max_body_in_memory_size( [$bytes] )

Gets or sets the byte threshold above which L</as_string_ref> spools to a temporary file rather than building the message in RAM. Set to C<0> or C<undef> to disable the threshold entirely. Default: C<$Mail::Make::MAX_BODY_IN_MEMORY_SIZE> (1 MiB).

=head2 print( $fh )

    $mail->print( $fh ) || die( $mail->error );

Writes the fully assembled message to a filehandle without buffering it in memory. This is the recommended approach for very large messages: the MIME tree is serialised part by part directly to C<$fh>, keeping memory use proportional to the largest single part rather than the total message size.

This returns the current instance of L<Mail::Make> for chaining.

If an error occurs, it sets an L<exception object|Mail::Make::Exception>, and returns C<undef> in scalar context, or an empty list in list context.

=head2 smtpsend( %opts )

    my @recipients = $mail->smtpsend( Host => $smtp );

    my $rv = $mail->smtpsend(
        Host  => '127.0.0.1',
        Port  => $port,
        Hello => 'test.local',
    );

    my $recipients_array_ref = $mail->smtpsend(
        Host     => '127.0.0.1',
        Port     => $port,
        Hello    => 'test.local',
        MailFrom => 'bounce@example.com',
    );

Assembles the message and submits it to an SMTP server via L<Net::SMTP>, which is a core perl module, and loaded only when this method is called.

This takes a hash or hash reference of options.

Credential and recipient validation is performed B<before> any network connection is attempted, so configuration errors are reported immediately without consuming network resources.

Recognised options:

=over 4

=item C<AuthMechanisms>

Space-separated list of SASL mechanism names in preference order.

Defaults to C<"PLAIN LOGIN">, which are safe and universally supported over an encrypted channel (STARTTLS or SSL).

The actual mechanism used is the intersection of this list and what the server advertises. If no intersection exists, deprecated challenge-response mechanisms (C<DIGEST-MD5>, C<CRAM-MD5>, C<GSSAPI>) are excluded and the remainder of the server's list is tried.

=item C<Debug>

Boolean. Enables L<Net::SMTP> debug output.

=item C<Hello>

The FQDN sent in the EHLO/HELO greeting.

=item C<Host>

Hostname, IP address, or an already-connected L<Net::SMTP> object. If an existing object is passed, it is used as-is and B<not> quit on completion (the caller retains ownership of the connection).

If omitted, the colon-separated list in C<$ENV{SMTPHOSTS}> is tried first, then C<mailhost> and C<localhost> in that order.

=item C<MailFrom>

The envelope sender address (C<MAIL FROM>). Defaults to the bare addr-spec extracted from the C<From:> header.

=item C<Password>

Password for SMTP authentication. May be:

=over 4

=item * A plain string.

=item * A C<CODE> reference called with no arguments at authentication time.

Useful for reading credentials from a keyring or secrets manager without storing them in memory until needed:

    Password => sub { MyKeyring::get('smtp') }

=back

=item C<Port>

SMTP port number. Common values:

=over 4

=item * C<25>  - plain SMTP (default when C<SSL> is false)

=item * C<465> - SMTPS, direct SSL/TLS (use with C<< SSL => 1 >>)

=item * C<587> - submission, usually STARTTLS (use with C<< StartTLS => 1 >>)

=back

=item C<SSL>

Boolean. When true, the connection is wrapped in SSL/TLS from the start (SMTPS, typically port 465).

Requires L<IO::Socket::SSL>.

=item C<StartTLS>

Boolean. When true, a plain connection is established first and then upgraded to TLS via the SMTP C<STARTTLS> extension (typically port 587).

Requires L<IO::Socket::SSL>. Ignored when C<Host> is a pre-built L<Net::SMTP> object.

=item C<SSL_opts>

Hash reference of additional options passed to L<IO::Socket::SSL> during the SSL/TLS handshake. For example:

    SSL_opts => { SSL_verify_mode => 0 }           # disable peer cert check
    SSL_opts => { SSL_ca_file => '/etc/ssl/ca.pem' }

=item C<Timeout>

Connection and command timeout in seconds, passed directly to L<Net::SMTP>.

=item C<To>, C<Cc>, C<Bcc>

Override the RCPT TO list. Each may be a string or an array reference of addresses. When omitted, the corresponding message headers are used.

C<Bcc:> is always stripped from the outgoing message headers before transmission, per RFC 2822 §3.6.3. Bcc recipients remain in the SMTP envelope. Address lists are parsed with L<Email::Address::XS>; malformed mailbox lists are rejected. Angle brackets within an addr-spec itself are rejected at the SMTP boundary because a pre-connected L<Net::SMTP> object may otherwise reparse them incorrectly.

=item C<Username>

Login name for SMTP authentication (SASL). Requires L<Authen::SASL>.

Must be combined with C<Password>. Validated before any connection is made.

=back

B<Typical usage examples:>

    # Plain SMTP, no auth (LAN relay)
    $mail->smtpsend( Host => 'mail.example.com' );

    # SMTPS (direct TLS, port 465)
    $mail->smtpsend(
        Host     => 'smtp.example.com',
        Port     => 465,
        SSL      => 1,
        Username => 'jack@example.com',
        Password => 'secret',
    );

    # Submission with STARTTLS (port 587) and password callback
    $mail->smtpsend(
        Host     => 'smtp.example.com',
        Port     => 587,
        StartTLS => 1,
        Username => 'jack@example.com',
        Password => sub { MyKeyring::get('smtp_pass') },
    );

Returns the list of accepted recipient addresses in list context, or a reference to that list in scalar context.

If an error occurs, it sets an L<exception object|Mail::Make::Exception>, and returns C<undef> in scalar context, or an empty list in list context.

=head2 use_temp_file( [$bool] )

When true, L</as_string_ref> always spools to a temporary file regardless of message size. Useful when you know the message will be large, or when you want to bound peak memory use unconditionally. Default: false.

=head1 GPG METHODS

These methods delegate to L<Mail::Make::GPG>, which requires L<IPC::Run> and a working C<gpg> (or C<gpg2>) installation. All three methods produce RFC 3156-compliant messages and return a new L<Mail::Make> object suitable for passing directly to C<smtpsend()>.

=head2 gpg_encrypt( %opts )

Encrypts this message for one or more recipients and returns a new L<Mail::Make> object whose entity is an RFC 3156 C<multipart/encrypted; protocol="application/pgp-encrypted"> message.

Required options:

=over 4

=item Recipients => \@addrs_or_key_ids

Array reference of recipient e-mail addresses or key fingerprints. Each recipient's public key must already be present in the local GnuPG keyring, unless C<AutoFetch> is enabled.

=back

Optional options:

=over 4

=item C<< AutoFetch => $bool >>

When true and C<KeyServer> is set, calls C<gpg --locate-keys> for each recipient before encryption. Default: C<0>.

=item C<< Digest => $algorithm >>

Hash algorithm for the signature embedded in the encrypted payload.
Default: C<SHA256>.

=item C<< GpgBin => $path >>

Full path to the C<gpg> executable. Defaults to searching C<gpg2> then C<gpg> in C<PATH>.

=item C<< KeyServer => $url >>

Keyserver URL for auto-fetching recipient public keys (e.g. C<'keys.openpgp.org'>). Only consulted when C<AutoFetch> is true.

=back

=head2 gpg_sign( %opts )

Signs this message and returns a new L<Mail::Make> object whose entity is an RFC 3156 C<multipart/signed; protocol="application/pgp-signature"> message with a detached, ASCII-armoured signature.

Required options:

=over 4

=item C<< KeyId => $fingerprint_or_id >>

Signing key fingerprint or short ID (e.g. C<'35ADBC3AF8355E845139D8965F3C0261CDB2E752'>).

=back

Optional options:

=over 4

=item C<< Digest => $algorithm >>

Hash algorithm. Default: C<SHA256>.

Valid values: C<SHA256>, C<SHA384>, C<SHA512>, C<SHA1>.

=item C<< GpgBin => $path >>

Full path to the C<gpg> executable.

=item C<< Passphrase => $string_or_coderef >>

Passphrase to unlock the secret key. May be a plain string or a C<CODE> reference called with no arguments at signing time. When omitted, GnuPG's agent handles passphrase prompting.

=back

=head2 gpg_sign_encrypt( %opts )

Signs then encrypts this message. Returns a new L<Mail::Make> object whose entity is an RFC 3156 C<multipart/encrypted> message containing a signed and encrypted OpenPGP payload.

Accepts all options from both L</gpg_sign> and L</gpg_encrypt>.

B<Note:> C<KeyId> and C<Recipients> are both required.

B<Typical usage:>

    # Sign only
    my $signed = $mail->gpg_sign(
        KeyId      => '35ADBC3AF8355E845139D8965F3C0261CDB2E752',
        Passphrase => 'my-passphrase',   # or: sub { MyKeyring::get('gpg') }
    ) || die( $mail->error );
    $signed->smtpsend( Host => 'smtp.example.com' );

    # Encrypt only
    my $encrypted = $mail->gpg_encrypt(
        Recipients => [ 'alice@example.com' ],
    ) || die( $mail->error );

    # Sign then encrypt
    my $protected = $mail->gpg_sign_encrypt(
        KeyId      => '35ADBC3AF8355E845139D8965F3C0261CDB2E752',
        Passphrase => sub { MyKeyring::get_passphrase() },
        Recipients => [ 'alice@example.com', 'bob@example.com' ],
    ) || die( $mail->error );

=head1 S/MIME METHODS

These methods delegate to L<Mail::Make::SMIME>, which requires L<Crypt::SMIME> (an XS module wrapping OpenSSL C<libcrypto>). All certificates and keys must be supplied in PEM format, either as file paths or as PEM strings.

=head2 Memory usage

All three methods load the complete serialised message into memory before performing any cryptographic operation. This is a fundamental constraint imposed by two factors: the L<Crypt::SMIME> API accepts only Perl strings (no filehandle or streaming interface), and the underlying protocols themselves require the entire content to be available before the result can be emitted, thus signing requires a complete hash before the signature can be appended, and PKCS#7 encryption requires the total payload length to be declared in the ASN.1 DER header before any ciphertext is written.

For typical email messages this is not a concern. If you anticipate very large attachments, consider L<Mail::Make::GPG> instead, which delegates to the C<gpg> command-line tool via L<IPC::Run> and can handle arbitrary message sizes through temporary files. A future C<v0.2.0> of L<Mail::Make::SMIME> may add a similar C<openssl smime> backend.

See L<Mail::Make::SMIME/"MEMORY USAGE AND LIMITATIONS"> for a full discussion.

=head2 smime_encrypt( %opts )

    $encrypted = $mail->smime_encrypt(
        RecipientCert => $smime_rec_cert,
    );

Encrypts this message for one or more recipients and returns a new C<Mail::Make> object whose entity is an RFC 5751 C<application/pkcs7-mime; smime-type=enveloped-data> message.

Takes an hash or hash reference of options.

Required options:

=over 4

=item C<< RecipientCert => $pem_string_or_path >>

Recipient certificate in PEM format (for encryption). May also be an array reference of PEM strings or file paths for multi-recipient encryption.

=back

Optional options:

=over 4

=item C<< CACert => $pem_string_or_path >>

CA certificate to include for chain verification.

=back

=head2 smime_sign( %opts )

    my $signed = $mail->smime_sign(
        Cert   => $smime_cert,
        Key    => $smime_key,
        CACert => $smime_ca, # optional
    );

Signs this message with a detached S/MIME signature and returns a new C<Mail::Make> object whose entity is an RFC 5751 C<multipart/signed> message.

The signature is always detached, which allows non-S/MIME-aware clients to read the message body.

Required options:

=over 4

=item C<< Cert => $pem_string_or_path >>

Signer certificate in PEM format.

=item C<< Key => $pem_string_or_path >>

Private key in PEM format.

=back

Optional options:

=over 4

=item C<< KeyPassword => $string_or_coderef >>

Passphrase for an encrypted private key, or a CODE ref that returns one.

=item C<< CACert => $pem_string_or_path >>

CA certificate to include in the signature for chain verification.

=back

=head2 smime_sign_encrypt( %opts )

    my $result = $mail->smime_sign_encrypt(
        Cert          => $smime_cert,
        Key           => $smime_key,
        RecipientCert => $smime_rec_cert,
        CACert        => $smime_ca, # optional
    );

Signs this message then encrypts the signed result. Returns a new C<Mail::Make> object whose entity is an RFC 5751 enveloped message containing a signed payload.

Accepts all options from both L</smime_sign> and L</smime_encrypt>.

B<Note:> C<Cert>, C<Key>, and C<RecipientCert> are all required.

B<Typical usage:>

    # Sign only
    my $signed = $mail->smime_sign(
        Cert   => '/path/to/my.cert.pem',
        Key    => '/path/to/my.key.pem',
        CACert => '/path/to/ca.crt',
    ) || die( $mail->error );
    $signed->smtpsend( Host => 'smtp.example.com' );

    # Encrypt only
    my $encrypted = $mail->smime_encrypt(
        RecipientCert => '/path/to/recipient.cert.pem',
    ) || die( $mail->error );

    # Sign then encrypt
    my $protected = $mail->smime_sign_encrypt(
        Cert          => '/path/to/my.cert.pem',
        Key           => '/path/to/my.key.pem',
        RecipientCert => '/path/to/recipient.cert.pem',
    ) || die( $mail->error );

=head1 PRIVATE METHODS

=head2 _default_domain

Returns a FQDN for auto-generated C<Message-ID> values. Uses L<Sys::Hostname> and appends C<.local> when the hostname contains no dot.

Falls back to C<mail.make.local>.

=head2 _encode_address( $addr_string )

Encodes the display-name portion of an RFC 2822 address using RFC 2047 when the display name contains non-ASCII characters. 
Invalid address lists are rejected. Valid address lists and groups retain their original representation.

=head2 _encode_header( $string )

Encodes an arbitrary header string for the wire using RFC 2047 encoded-words.

Delegates to L<Mail::Make::Headers::Subject>.

=head2 _format_date

Returns the current local date and time as an RFC 2822 string.

=head2 _parse_addresses( $address_list )

Parses an RFC 5322 mailbox list using L<Email::Address::XS>, returning an array reference of validated mailbox objects. Invalid addresses set an exception and return failure. An empty group contains no mailboxes.

=head1 AUTHOR

Jacques Deguest E<lt>F<jack@deguest.jp>E<gt>

=head1 SEE ALSO

RFC 2045, RFC 2046, RFC 2047, RFC 2183, RFC 2231, RFC 2822

L<Mail::Make::Entity>, L<Mail::Make::Headers>, L<Mail::Make::Headers::ContentType>, L<Mail::Make::Headers::ContentDisposition>, L<Mail::Make::Headers::ContentTransferEncoding>, L<Mail::Make::Body::InCore>, L<Mail::Make::Body::File>, L<Mail::Make::Stream::Base64>, L<Mail::Make::Stream::QuotedPrint>, L<Mail::Make::Exception>, L<Net::SMTP>

=head1 COPYRIGHT & LICENSE

Copyright(c) 2026 DEGUEST Pte. Ltd.

All rights reserved.

This program is free software; you can redistribute it and/or modify it under the same terms as Perl itself.

=cut
