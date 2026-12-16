##----------------------------------------------------------------------------
## Cookies API for Server & Client - ~/lib/Cookie/Jar.pm
## Version v0.5.1
## Copyright(c) 2025 DEGUEST Pte. Ltd.
## Author: Jacques Deguest <jack@deguest.jp>
## Created 2019/10/08
## Modified 2026/12/16
## You can use, copy, modify and  redistribute  this  package  and  associated
## files under the same terms as Perl itself.
##----------------------------------------------------------------------------
package Cookie::Jar;
BEGIN
{
    use strict;
    use warnings;
    warnings::register_categories( 'Cookie' );
    use parent qw( Module::Generic );
    use vars qw( $VERSION $COOKIES_DEBUG $MOD_PERL $MOD_PERL_VERSION $LIVE_JARS );
    our( $MOD_PERL, $MOD_PERL_VERSION );
    if( exists( $ENV{MOD_PERL} )
        &&
        ( $MOD_PERL = $ENV{MOD_PERL} =~ /^mod_perl\/(\d+\.[\d\.]+)/ ) )
    {
        $MOD_PERL_VERSION = $1;
        select( ( select( STDOUT ), $| = 1 )[0] );
        require Apache2::Const;
        Apache2::Const->import( compile => qw( :common :http OK DECLINED ) );
        require APR::Pool;
        require APR::Table;
        require Apache2::RequestUtil;
        require APR::Request::Apache2;
        require APR::Request::Cookie;
    }
    use Cookie;
    use Cookie::Domain;
    use DateTime::Lite;
    use DateTime::Format::Lite;
    use Fcntl qw( O_WRONLY O_CREAT O_EXCL S_ISREG );
    use JSON;
    use Module::Generic::HeaderValue;
    use Scalar::Util;
    use URI::Escape ();
    our $VERSION = 'v0.5.1';
    # This flag to allow extensive debug message to be enabled
    our $COOKIES_DEBUG = 0;
    # Global registry of cookies stored with a weak reference to avoid interfering with their destruction.
    # This is used to autosave cookie jars during the END phase, before global destruction.
    our $LIVE_JARS = {};
    use constant CRYPTX_VERSION => '0.074';
};

use strict;
use warnings;

sub init
{
    my $self = shift( @_ );
    # Apache2::RequestRec object
    my $req;
    $req = shift( @_ ) if( @_ && ( @_ % 2 ) );
    # For decryption and encryption
    $self->{algo} = undef;
    # If a cookie file is provided, yes, we'll automatically load and save from and to it.
    $self->{autosave} = 1;
    # For decryption and encryption
    $self->{encrypt} = 0;
    $self->{file} = '';
    $self->{host} = '';
    # For decryption and encryption
    $self->{iv} = undef;
    # For decryption and encryption
    $self->{secret}  = undef;
    # Cookie file type; can also be 'lwp' or 'netscape'
    $self->{type} = 'json';
    $self->{_init_strict_use_sub} = 1;
    $self->SUPER::init( @_ );
    $self->{request} = $req if( $req );
    # Flag to ensure we are ready to autosave cookies, when the init phase has succeeded.
    $self->{_autosave_ready} = 0;
    # Only the process that created the jar may autosave it.
    $self->{_autosave_pid} = $$;
    # Flag to avoid repeat of autosave upon global destruction.
    $self->{_autosaved}      = 0;
    # Repository of all objects
    $self->{_cookies} = [];
    # Index by host, path, name
    $self->{_index} = {};
    my $file = $self->file;
    return( $self->error( "Encryption is supported only for JSON and LWP cookie jars." ) ) if( $self->encrypt && $self->type !~ /\A(?:json|lwp)\z/ );
    if( $file && $file->exists && !$file->is_empty )
    {
        my $encrypt = $self->encrypt;
        my $type = $self->type;
        my $type2sub = 
        {
            json => \&load,
            lwp  => \&load_as_lwp,
            netscape => \&load_as_netscape,
        };
        return( $self->error( "Unknown cookie jar type '$type'. This can be either json, lwp or netscape" ) ) if( !CORE::exists( $type2sub->{ $type } ) );
        my $loader = $type2sub->{ $type };

        if( $encrypt )
        {
            $loader->( $self, $file,
                decrypt => 1,
                algo => $self->algo,
                key  => $self->secret,
            ) || return( $self->pass_error );
        }
        else
        {
            $loader->( $self, $file ) || return( $self->pass_error );
        }
    }
    # Cookies are now safe to autosave. Without this protection, the autosave would
    # potentially overwrite the file with an empty jar.
    $self->{_autosave_ready} = 1;
    my $addr = Scalar::Util::refaddr( $self );
    $LIVE_JARS->{ $addr } = $self;
    Scalar::Util::weaken( $LIVE_JARS->{ $addr } );
    return( $self );
}

sub add
{
    my $self = shift( @_ );
    my $this;
    if( scalar( @_ ) == 1 )
    {
        $this = shift( @_ );
    }
    elsif( scalar( @_ ) )
    {
        $this = $self->_get_args_as_hash( @_ );
    }
    else
    {
        return( $self->error( "No data was provided to add a cookie in the repository." ) );
    }

    if( ref( $this ) eq 'HASH' )
    {
        $this = $self->make( $this );
        return( $self->pass_error ) if( !defined( $this ) );
    }
    # A string ?
    elsif( !ref( $this ) )
    {
        my $hv = Module::Generic::HeaderValue->new_from_header( $this, decode => 0, debug => $self->debug ) ||
            return( $self->error( Module::Generic::HeaderValue->error ) );
        my $ref = {};
        $ref->{name} = $hv->value->first;
        $ref->{value} = URI::Escape::uri_unescape( $hv->value->second // '' );
        return( $self->error( "Invalid cookie name." ) ) if( !Cookie->_valid_name( $ref->{name} ) );
        $hv->params->foreach(sub
        {
            my( $n, $v ) = @_;
            $ref->{ $n } = $v;
            return(1);
        });
        $ref->{secure} = 1 if( CORE::exists( $ref->{secure} ) );
        # In case those were provided too in the cookie line
        $ref->{samesite} = 1 if( CORE::exists( $ref->{samesite} ) );
        $ref->{httponly} = 1 if( CORE::exists( $ref->{httponly} ) );
        $this = $self->make( %$ref );
        return( $self->pass_error ) if( !defined( $this ) );
    }
    elsif( !$self->_is_object( $this ) || 
           ( $self->_is_object( $this ) && !$this->isa( 'Cookie' ) ) )
    {
        return( $self->error( "I was expecting an hash reference or a Cookie object, but instead I got '$this'." ) );
    }
    my $ref = $self->_cookies;
    my $idx = $self->_index;
    return( $self->error( "No cookie name was set in this cookie." ) ) if( !$this->name->length );
    my $key = $self->key( $this );
    return( $self->pass_error ) if( !defined( $key ) );
    $ref->push( $this );
    $idx->{ $key } = [] if( !CORE::exists( $idx->{ $key } ) );
    push( @{$idx->{ $key }}, $this );
    return( $this );
}

sub add_cookie_header { return( shift->add_request_header( @_ ) ); }

sub add_request_header
{
    my $self = shift( @_ );
    my $req  = shift( @_ ) || return( $self->error( "No request object was provided." ) );
    return( $self->error( "Request object provided is not an object." ) ) if( !Scalar::Util::blessed( $req ) );
    return( $self->error( "Request object provided does not support the uri or header methods." ) ) if( !$req->can( 'uri' ) || !$req->can( 'header' ) );
    my $uri = $req->uri || return( $self->error( "No uri set in the request object." ) );
    my $scheme = $uri->scheme;
    unless( $scheme =~ /^https?\z/ )
    {
        return( '' );
    }
    my( $host, $port, $path ) = ( lc( $uri->host ), $uri->port );
    my $is_secure = ( $scheme eq 'https' ? 1 : 0 );
    # URI::URL method
    if( $uri->can( 'epath' ) )
    {
        $path = $uri->epath;
    }
    else
    {
        # URI::_generic method
        $path = $uri->path;
    }
    $path = '/' unless( CORE::length( $path ) );
    $port = $uri->port if( !defined( $port ) || !CORE::length( $port ) );
    # my $now = time();
    my $now = DateTime::Lite->now;
    # rfc6265, section 5.4
    # "Either:
    # The cookie's host-only-flag is true and the canonicalized request-host is identical to the cookie's domain.
    # Or:
    # The cookie's host-only-flag is false and the canonicalized request-host domain-matches the cookie's domain."
    # <https://datatracker.ietf.org/doc/html/rfc6265#section-5.4>
    # cookie values for the "Cookie" header
    my @values = ();
    my @ok_cookies = ();
    # Get cookies for the exact request host and applicable parent domains.
    my $cookies = $self->get_by_domain( $host, with_subdomain => 1 );
    # Ref: rfc6265, section 5.4
    # <https://datatracker.ietf.org/doc/html/rfc6265#section-5.4>
    foreach my $c ( @$cookies )
    {
        unless( ( $c->host_only  && $host eq $c->domain ) ||
                ( !$c->host_only && $self->_domain_match( $host, $c->domain ) ) )
        {
            next;
        }
        if( !$self->_path_match( $path, $c->path ) )
        {
            next;
        }
        elsif( !$is_secure && $c->secure )
        {
            next;
        }
        # elsif( $c->expires && $c->expires->epoch < $now )
        elsif( $c->expires && $c->expires <= $now )
        {
            next;
        }
        elsif( $c->port && $c->port != $port )
        {
            next;
        }
        push( @ok_cookies, $c );
    }

    # sort cookies by path and by creation date.
    # Ref: rfc6265, section 5.4.2:
    # "Cookies with longer paths are listed before cookies with shorter paths."
    # "Among cookies that have equal-length path fields, cookies with earlier creation-times are listed before cookies with later creation-times."
    # <https://datatracker.ietf.org/doc/html/rfc6265#section-5.4>
    # The OR here actually means AND, since the <=> comparison returns false when 2 elements are equal
    # So when 2 path are the same, we differentiate them by their creation date
    foreach my $c ( sort{ $b->path->length <=> $a->path->length || $a->created_on <=> $b->created_on } @ok_cookies )
    {
        my $value = $c->as_string({ is_request => 1 });
        return( $self->pass_error( $c->error ) ) if( !defined( $value ) );
        push( @values, $value );
        # rfc6265, section 5.4.3
        # <https://datatracker.ietf.org/doc/html/rfc6265#section-5.4>
        # "Update the last-access-time of each cookie in the cookie-list to the current date and time."
        $c->accessed_on( time() );
    }

    if( @values )
    {
        if( my $old = $req->header( 'Cookie' ) )
        {
            unshift( @values, $old );
        }
        $req->header( Cookie => join( '; ', @values ) );
    }
    return( $req );
}

sub add_response_header
{
    my $self = shift( @_ );
    my $resp = shift( @_ );
    my $r = $self->request;
    if( $resp )
    {
        return( $self->error( "Request object provided is not an object." ) ) if( !$self->_is_object( $resp ) );
        return( $self->error( "Request object provided does not support the header methods." ) ) if( !$resp->can( 'header' ) );
    }
    my @values = ();
    my $ref = $self->_cookies;
    foreach my $c ( sort{ $a->path->length <=> $b->path->length } @$ref )
    {
        $c->debug( $self->debug );
        if( $c->discard )
        {
            next;
        }

        my $value = $c->as_string;
        return( $self->pass_error( $c->error ) ) if( !defined( $value ) );
        if( $resp )
        {
            $resp->headers->push_header( 'Set-Cookie' => $value );
        }
        elsif( $r )
        {
            # APR::Table
            # We use 'add' and not 'set'
            $r->err_headers_out->add( 'Set-Cookie' => $value );
        }
        else
        {
            push( @values, "Set-Cookie: $value" );
        }
    }
    if( @values )
    {
        return( wantarray() ? @values : join( "\015\012", @values ) );
    }
    # We return our object only if a response object or an Apache2::RequestRec was set
    # because otherwise if the user is expecting the cookie as a returned string, 
    # we do not want to return our object instead when there is no cookie to return.
    return( $self ) if( $r || $resp );
    return( '' );
}

# NOTE: the algorithm used, if any, to decrypt or encrypt the cookie jar file
sub algo { return( shift->_set_get_scalar( 'algo', @_ ) ); }

sub autosave { return( shift->_set_get_boolean( 'autosave', @_ ) ); }

sub delete
{
    my $self = shift( @_ );
    no overloading;
    my $ref = $self->_cookies;
    my $idx = $self->_index;
    if( scalar( @_ ) == 1 && $self->_is_a( $_[0], 'Cookie' ) )
    {
        my $c = shift( @_ );
        my $addr = Scalar::Util::refaddr( $c );
        my $removed = $self->new_array;
        for( my $i = 0; $i < scalar( @$ref ); $i++ )
        {
            my $this = $ref->[$i];
            if( Scalar::Util::refaddr( $this ) eq $addr )
            {
                my $key = $self->key( $this );
                if( CORE::exists( $idx->{ $key } ) )
                {
                    # if( !$self->_is_array( $idx->{ $key } ) )
                    if( Scalar::Util::reftype( $idx->{ $key } ) ne 'ARRAY' )
                    {
                        return( $self->error( "I was expecting an array for key '$key', but got '", overload::StrVal( $idx->{ $key } // 'undef' ), "' (", ref( $idx->{ $key } ), ")" ) );
                    }
                    for( my $j = 0; $j < scalar( @{$idx->{ $key }} ); $j++ )
                    {
                        if( Scalar::Util::refaddr( $idx->{ $key }->[$j] ) eq $addr )
                        {
                            CORE::splice( @{$idx->{ $key }}, $j, 1 );
                            $j--;
                        }
                    }
                    # Cleanup
                    CORE::delete( $idx->{ $key } ) if( scalar( @{$idx->{ $key }} ) == 0 );
                }
                CORE::splice( @$ref, $i, 1 );
                $i--;
                $removed->push( $c );
            }
        }
        return( $removed );
    }
    else
    {
        my( $name, $host, $path ) = @_;
        $host ||= $self->host || '';
        $path //= '';
        return( $self->error( "No cookie object provided nor any cookie name either." ) ) if( !defined( $name ) || !CORE::length( "$name" ) );
        my $key = $self->key( $name => $host, $path );
        my $removed = $self->new_array;
        return( $removed ) if( !CORE::exists( $idx->{ $key } ) );
        return( $self->error( "I was expecting an array for key '$key', but got '", overload::StrVal( $idx->{ $key } // 'undef' ), "'" ) ) if( !$self->_is_array( $idx->{ $key } ) );
        $removed->push( @{$idx->{ $key }} );
        foreach my $c ( @$removed )
        {
            next if( !ref( $c ) || !$self->_is_a( $c, 'Cookie' ) );
            my $addr = Scalar::Util::refaddr( $c );
            for( my $i = 0; $i < scalar( @$ref ); $i++ )
            {
                if( Scalar::Util::refaddr( $ref->[$i] ) eq $addr )
                {
                    CORE::splice( @$ref, $i, 1 );
                    last;
                }
            }
        }
        # Remove cookie and return the previous entry
        CORE::delete( $idx->{ $key } );
        return( $removed );
    }
}

sub do
{
    my $self = shift( @_ );
    my $code = shift( @_ ) || return( $self->error( "No callback code was provided." ) );
    return( $self->error( "Callback code provided is not a code." ) ) if( ref( $code ) ne 'CODE' );
    my $ref = $self->_cookies->clone;
    my $all = $self->new_array;
    foreach my $c ( @$ref )
    {
        next if( !ref( $c ) || !$self->_is_a( $c, 'Cookie' ) );
        # try-catch
        local $@;
        my $rv;
        my $ok = eval
        {
            local $_ = $c;
            $rv = $code->( $c );
            1;
        };
        if( !$ok )
        {
            my $exception = $@;
            return( $self->error( "An unexpected error occurred while calling code reference on cookie named \"", $c->name, "\": $exception" ) );
        }
        last if( !defined( $rv ) );
        $all->push( $c ) if( $rv );
    }
    return( $all );
}

# NOTE: Should we decrypt or encrypt the cookie jar file?
sub encrypt { return( shift->_set_get_boolean( 'encrypt', @_ ) ); }

sub exists
{
    my $self = shift( @_ );
    my( $name, $host, $path ) = @_;
    $host ||= $self->host || '';
    $path //= '';
    return( $self->error( "No cookie name was provided to check if it exists." ) ) if( !defined( $name ) || !CORE::length( $name ) );
    my $c = $self->get( $name => $host, $path );
    return( defined( $c ) ? 1 : 0 );
}

# From http client point of view
sub extract
{
    my $self = shift( @_ );
    my $resp = shift( @_ ) || return( $self->error( "No response object was provided." ) );
    return( $self->error( "Response object provided is not an object." ) ) if( !Scalar::Util::blessed( $resp ) );
    my $uri;
    if( $self->_is_a( $resp, 'HTTP::Response' ) )
    {
        my $req = $resp->request;
        return( $self->error( "No HTTP::Request object is set in this HTTP::Response." ) ) if( !$resp->request );
        $uri = $resp->request->uri;
    }
    elsif( $resp->can( 'uri' ) && $resp->can( 'header' ) )
    {
        $uri = $resp->uri;
    }
    else
    {
        return( $self->error( "Response object provided does not support the uri or scheme methods and is not a class or subclass of HTTP::Response either." ) );
    }
    my $all = Module::Generic::HeaderValue->new_from_multi( [$resp->header( 'Set-Cookie' )], debug => $self->debug, decode => 0 ) ||
        return( $self->pass_error( Module::Generic::HeaderValue->error ) );
    return( $resp ) unless( $all->length );
    $uri || return( $self->error( "No uri set in the response object." ) );
    # The response and request Host headers are not authoritative for cookie scope.
    my( $host, $port, $path ) = ( lc( $uri->host ), $uri->port );
    my $is_secure = lc( $uri->scheme ) eq 'https';

    # URI::URL method
    if( $uri->can( 'epath' ) )
    {
        $path = $uri->epath;
    }
    else
    {
        # URI::_generic method
        $path = $uri->path;
    }
    $path = '/' unless( CORE::length( $path ) );
    $port = $uri->port if( !defined( $port ) || !CORE::length( $port ) );
    my $root;
    if( $self->_is_ip( $host ) )
    {
        $root = $host;
    }
    else
    {
        my $dom = Cookie::Domain->new || return( $self->pass_error( Cookie::Domain->error ) );
        my $res = $dom->stat( $host );
        if( !defined( $res ) )
        {
            return( $self->pass_error( $dom->error ) );
        }
        # Possibly empty
        $root = $res ? $res->domain : '';
    }

    foreach my $o ( @$all )
    {
        my( $name, $value ) = $o->value->list;
        next if( !Cookie->_valid_name( $name ) || !defined( $value ) );
        $value = URI::Escape::uri_unescape( $value );
        # Prefix requirements apply to the received attributes, not to inferred defaults.
        next if( $name =~ /\A__(?:Secure|Host)-/i && ( !$is_secure || !CORE::exists( $o->params->{secure} ) ) );
        next if( $name =~ /\A__Host-/i && ( CORE::exists( $o->params->{domain} ) || !defined( $o->param( 'path' ) ) || $o->param( 'path' ) ne '/' ) );
        my $c = Cookie->new( name => $name, value => $value ) || 
            return( $self->pass_error( Cookie->error ) );
        my $max_age = $o->param( 'max-age' );
        if( defined( $max_age ) && $max_age =~ /\A-?[0-9]+\z/ )
        {
            my $rv = $c->max_age( $max_age );
            return( $self->pass_error( $c->error ) ) if( !defined( $rv ) );
        }
        elsif( CORE::length( $o->param( 'expires' ) ) )
        {
            my $dt = $self->_parse_timestamp( $o->param( 'expires' ) );
            $c->expires( $dt ) if( $dt );
        }
        
        if( $o->param( 'domain' ) )
        {
            # rfc6265, section 5.2.3:
            # "If the first character of the attribute-value string is %x2E ("."): Let cookie-domain be the attribute-value without the leading %x2E (".") character."
            # Ref: <https://datatracker.ietf.org/doc/html/rfc6265#section-5.2.3>
            my $c_dom = $o->param( 'domain' );
            # Remove leading dot as per rfc specifications
            $c_dom =~ s/^\.//g;
            # "Convert the cookie-domain to lower case."
            $c_dom = lc( $c_dom );
            # Check the domain name is legitimate, i.e. sent from a host that has authority
            # "The user agent will reject cookies unless the Domain attribute specifies a scope for the cookie that would include the origin server.  For example, the user agent will accept a cookie with a Domain attribute of "example.com" or of "foo.example.com" from foo.example.com, but the user agent will not accept a cookie with a Domain attribute of "bar.example.com" or of "baz.foo.example.com"."
            # <https://tools.ietf.org/html/rfc6265#section-4.1.2.3>
            if( CORE::length( $root ) && CORE::length( $c_dom ) >= CORE::length( $root ) &&
                $self->_domain_match( $host, $c_dom ) )
            {
                $c->domain( $c_dom );
            }
            else
            {
                next;
            }
        }
        # If Domain is omitted, RFC 6265 binds the cookie to the exact request host.
        else
        {
            $c->domain( $host );
            $c->implicit(1);
        }

        # rfc6265: "If the server omits the Path attribute, the user agent will use the "directory" of the request-uri's path component as the default value."
        if( defined( $o->param( 'path' ) ) && $o->param( 'path' ) =~ m,\A/, )
        {
            $c->path( $o->param( 'path' ) );
        }
        else
        {
            $c->path( $self->_default_path( $path ) );
        }
        $c->port( $port ) if( defined( $port ) );
        $c->http_only(1) if( CORE::exists( $o->params->{httponly} ) );
        $c->secure(1) if( CORE::exists( $o->params->{secure} ) );
        $c->same_site( $o->param( 'samesite' ) ) if( defined( $o->param( 'samesite' ) ) );

        # Replacement requires an exact name, domain and path match, not a scope lookup.
        my $key = $self->key( $c );
        return( $self->pass_error ) if( !defined( $key ) );
        my $idx = $self->_index;
        my @old = CORE::exists( $idx->{ $key } ) ? @{$idx->{ $key }} : ();
        # An expired replacement deletes the old cookie without storing a new one.
        my $expired = $c->is_expired;
        return( $self->pass_error( $c->error ) ) if( !defined( $expired ) );
        if( scalar( @old ) )
        {
            $c->created_on( $old[0]->created_on ) if( $old[0]->created_on );
            # $self->replace( $c );
            for( @old )
            {
                my $arr = $self->delete( $_ ) || return( $self->pass_error );
            }
        }
        next if( $expired );
        $self->message( 3, "Adding cookie name '", $c->name, "'." ) if( $COOKIES_DEBUG );        
        $self->add( $c ) || return( $self->pass_error );
    }
    return( $self );
}

sub extract_cookies { return( shift->extract( @_ ) ); }

sub extract_one
{
    my $self = shift( @_ );
    my $str = shift( @_ );
    my $opts = $self->_get_args_as_hash( @_ );
    $opts->{path} //= '/';
    return( $self->error( "No cookie data was provided." ) ) if( !length( "$str" ) );

    my( $host, $root );
    if( defined( $opts->{host} ) && CORE::length( $opts->{host} ) )
    {
        $host = lc( $opts->{host} );
        if( $self->_is_ip( $host ) )
        {
            $root = $host;
        }
        else
        {
            my $dom = Cookie::Domain->new || return( $self->pass_error( Cookie::Domain->error ) );
            my $res = $dom->stat( $host );
            if( !defined( $res ) )
            {
                return( $self->pass_error( $dom->error ) );
            }
            # Possibly empty
            $root = $res ? $res->domain : '';
        }
    }

    my $o = Module::Generic::HeaderValue->new_from_header( "$str", decode => 0 ) ||
        return( $self->pass_error( Module::Generic::HeaderValue->error ) );
    my( $name, $value ) = $o->value->list;
    return( $self->error( "Invalid cookie name or missing value." ) ) if( !Cookie->_valid_name( $name ) || !defined( $value ) );
    $value = URI::Escape::uri_unescape( $value );
    my $c = Cookie->new( name => $name, value => $value ) || 
        return( $self->pass_error( Cookie->error ) );
    my $max_age = $o->param( 'max-age' );
    if( defined( $max_age ) && $max_age =~ /\A-?[0-9]+\z/ )
    {
        my $rv = $c->max_age( $max_age );
        return( $self->pass_error( $c->error ) ) if( !defined( $rv ) );
    }
    elsif( CORE::length( $o->param( 'expires' ) ) )
    {
        my $dt = $self->_parse_timestamp( $o->param( 'expires' ) );
        $c->expires( $dt ) if( $dt );
    }
    
    if( $o->param( 'domain' ) )
    {
        # rfc6265, section 5.2.3:
        # "If the first character of the attribute-value string is %x2E ("."): Let cookie-domain be the attribute-value without the leading %x2E (".") character."
        # Ref: <https://datatracker.ietf.org/doc/html/rfc6265#section-5.2.3>
        my $c_dom = $o->param( 'domain' );
        # Remove leading dot as per rfc specifications
        $c_dom =~ s/^\.//g;
        # "Convert the cookie-domain to lower case."
        $c_dom = lc( $c_dom );
        return( $self->error( "Cookie domain does not match the supplied host." ) ) if( defined( $host ) && ( !CORE::length( $root ) || CORE::length( $c_dom ) < CORE::length( $root ) || !$self->_domain_match( $host, $c_dom ) ) );
        $c->domain( $c_dom );
    }
    # If Domain is omitted, use the exact host when one was supplied.
    # <https://developer.mozilla.org/en-US/docs/Web/HTTP/Headers/Set-Cookie>
    elsif( defined( $host ) )
    {
        $c->domain( $host );
        $c->implicit(1);
    }

    # rfc6265: "If the server omits the Path attribute, the user agent will use the "directory" of the request-uri's path component as the default value."
    if( defined( $o->param( 'path' ) ) && $o->param( 'path' ) =~ m,\A/, )
    {
        $c->path( $o->param( 'path' ) );
    }
    else
    {
        $c->path( $self->_default_path( $opts->{path} ) );
    }
    $c->port( $opts->{port} ) if( defined( $opts->{port} ) && $self->_is_integer( $opts->{port} ) );
    $c->http_only(1) if( CORE::exists( $o->params->{httponly} ) );
    $c->secure(1) if( CORE::exists( $o->params->{secure} ) );
    $c->same_site( $o->param( 'samesite' ) ) if( defined( $o->param( 'samesite' ) ) );
    return( $c );
}

# From server point of view
sub fetch
{
    my $self = shift( @_ );
    my $opts = $self->_get_args_as_hash( @_ );
    $opts->{string} //= '';
    $opts->{store} = 1 if( !CORE::exists( $opts->{store} ) );
    my $host = $opts->{host} || $self->host || '';
    my $cookie_header;
    my $r = $self->request;
    my $cookies = [];
    if( $r )
    {
        # try-catch
        local $@;
        eval
        {
            my $pool = $r->pool;
            # my $o = APR::Request::Apache2->handle( $r->pool );
            my $o = APR::Request::Apache2->handle( $r );
            if( $o->jar_status =~ /^(?:Missing input data|Success)$/ )
            {
                # all cookie names in order of appearance in the Cookie request header
                my @all = $o->jar;
                foreach my $cookie_name ( @all )
                {
                    my @values = $o->jar( $cookie_name );
                    foreach my $v ( @values )
                    {
                        # And of course, Apache/modperl does not uri decode the cookie value...
                        $v = URI::Escape::uri_unescape( $v );
                        next if( !Cookie->_valid_name( $cookie_name ) );
                        my $c = $self->make( name => $cookie_name, value => $v );
                        push( @$cookies, $c ) if( defined( $c ) );
                    }
                }
            }
            else
            {
                # Malformed cookie found:
            }
        };
        if( $@ )
        {
            # An error occurred while trying to get cookies using APR::Request::Apache2, reverting to Cookie header.
        }
        $cookie_header = $r->headers_in->get( 'Cookie' );
    }
    elsif( $opts->{request} && $self->_is_object( $opts->{request} ) && $opts->{request}->can( 'header' ) )
    {
        $cookie_header = $opts->{request}->header( 'Cookie' );
    }
    elsif( CORE::length( $opts->{string} ) )
    {
        $cookie_header = $opts->{string};
    }
    else
    {
        $cookie_header = $ENV{HTTP_COOKIE} // '';
    }
    if( !scalar( @$cookies ) )
    {
        my $ref = $self->parse( $cookie_header );
        foreach my $def ( @$ref )
        {
            next if( !Cookie->_valid_name( $def->{name} ) );
            my $c = $self->make( name => $def->{name}, value => $def->{value} );
            push( @$cookies, $c ) if( defined( $c ) );
        }
    }
    # We are called in void context like $jar->fetch which means we fetch the cookies and add them to our stack internally
    if( $opts->{store} )
    {
        foreach my $c ( @$cookies )
        {
            $self->add( $c ) || return( $self->pass_error );
        }
    }
    return( $self->new_array( $cookies ) );
}

# NOTE: the location of the cookie jar file
sub file { return( shift->_set_get_file( 'file', @_ ) ); }

sub get
{
    my $self = shift( @_ );
    # If called on the server side, $host and $path would likely be undefined
    # my( $name, $host, $path ) = @_;
    my( $name, $host, $path );
    if( scalar( @_ ) == 1 && $self->_is_a( $_[0], 'Cookie' ) )
    {
        my $c = shift( @_ );
        $name = $c->name;
        $host = $c->host;
        $path = $c->path;
    }
    elsif( scalar( @_ ) == 1 && ref( $_[0] ) eq 'HASH' )
    {
        my $this = shift( @_ );
        ( $name, $host, $path ) = @$this{qw( name host path )};
    }
    elsif( scalar( @_ ) > 0 && scalar( @_ ) <= 3 )
    {
        ( $name, $host, $path ) = @_;
    }
    else
    {
        return( $self->error( "Error calling get: I was expecting either a Cookie object, or a list or hash reference of parameters." ) );
    }
    return( $self->error( "No cookie name was provided to get its object." ) ) if( !defined( $name ) || !CORE::length( $name ) );
    $host //= $self->host || '';
    $path //= '';
    my $ref = $self->_cookies;
    my $idx = $self->_index;
    my $key = $self->key( $name => $host, $path );
    # Return immediately if we found a perfect match
    if( CORE::exists( $idx->{ $key } ) )
    {
        return( wantarray() ? @{$idx->{ $key }} : $idx->{ $key }->[0] );
    }
    # If it does not exist, we check each of our cookie to see if it is a higher level cookie.
    # For example, $host is www.example.org and our cookie key host part is example.org
    # In this case, example.org would match, because the cookie would apply also to sub domains.
    my @found = ();
    foreach my $c ( @$ref )
    {
        my $c_name = $c->name;
        my $c_host = $c->domain;
        my $c_path = $c->path;

        next unless( $c_name eq $name );


        if( !defined( $host ) || !CORE::length( $host ) )
        {
            push( @found, $c );
            next;
        }

        if( defined( $c_host ) && 
            ( $host eq $c_host || ( !$c->host_only && $self->_domain_match( $host, $c_host ) ) ) )
        {
            if( defined( $path ) && CORE::length( "$path" ) )
            {
                if( $self->_path_match( $path, $c_path ) )
                {
                    push( @found, $c );
                }
            }
            else
            {
                push( @found, $c );
            }
        }
    }

    if( scalar( @found ) )
    {
        return( wantarray() ? @found : $found[0] );
    }

    # Ultimately, check if there is a cookie entry with just the cookie name and no host
    # which happens for cookies repository on server side
    if( CORE::exists( $idx->{ $name } ) )
    {
        return( wantarray() ? @{$idx->{ $name }} : $idx->{ $name }->[0] );
    }
    return;
}

sub get_by_domain
{
    my $self = shift( @_ );
    my $host = shift( @_ );
    my $opts = $self->_get_args_as_hash( @_ );
    $opts->{with_subdomain} //= 0;
    $opts->{sort} = 1 if( !CORE::exists( $opts->{sort} ) );
    my $all  = $self->new_array;
    return( $all ) if( !defined( $host ) || !CORE::length( $host ) );
    $host = lc( $host );
    my $ref = $self->_cookies;
    foreach my $c ( @$ref )
    {
        my $dom = $c->domain; 
        $all->push( $c ) if( $dom eq $host || ( $opts->{with_subdomain} && !$c->host_only && $self->_domain_match( $host, $dom ) ) );
    }
    my $new = [];
    if( $opts->{sort} )
    {
        $new = [sort{ $a->path cmp $b->path } @$all];
    }
    else
    {
        $new = [sort{ $b->path cmp $a->path } @$all];
    }
    return( $self->new_array( $new ) );
}

sub host { return( shift->_set_get_scalar_as_object( 'host', @_ ) ); }

sub iv { return( shift->_initialisation_vector( @_ ) ); }

sub key
{
    my $self = shift( @_ );
    my( $name, $host, $path );
    if( scalar( @_ ) == 1 && $self->_is_a( $_[0], 'Cookie' ) )
    {
        my $c = shift( @_ );
        $name = $c->name;
        $host = $c->domain;
        $path = $c->path;
    }
    else
    {
        ( $name, $host, $path ) = @_;
        return( $self->error( "Received cookie object '", overload::StrVal( $name // 'undef' ), "' along with cookie host '$host' and path '$path' while I was expecting cookie name, host and path. If you want to call key() with a cookie object, pass it with no other argument." ) ) if( ref( $name ) && $self->_is_a( $name, ref( $self ) ) );
    }
    return( $self->error( "No cookie name was provided to get its key." ) ) if( !CORE::length( $name ) );
    return( join( ';', $host, $path, $name ) ) if( defined( $host ) && CORE::length( $host ) );
    return( $name );
}

sub length { return( shift->repo->length ); }

# Load cookie data from json cookie file
sub load
{
    my $self = shift( @_ );
    my $file = shift( @_ ) || return( $self->error( "No filename was provided." ) );
    my $opts = $self->_get_args_as_hash( @_ );
    $opts->{host} //= '';
    $opts->{decrypt} //= $self->encrypt;
    $opts->{algo} //= '';
    my $host = $opts->{host} || $self->host || '';
    my $f = $self->new_file( $file ) || return( $self->pass_error );
    my $json = $f->load;
    return( $self->pass_error( $f->error ) ) if( !defined( $json ) );
    # No need to go further
    if( !CORE::length( $json ) )
    {
        return( $self );
    }

    if( $opts->{decrypt} )
    {
        $json = $self->_crypt_data( 'unseal', $json, $opts, 'json' );
        return( $self->pass_error ) if( !defined( $json ) );
    }

    my $j = JSON->new->relaxed->utf8;
    my $hash;
    # try-catch
    local $@;
    $hash = eval
    {
        $j->decode( $json );
    };
    if( $@ )
    {
        return( $self->error( "Unable to decode ", CORE::length( $json ), " bytes of json data to perl: $@" ) );
    }
    if( ref( $hash ) ne 'HASH' )
    {
        return( $self->error( "Data retrieved from json cookie file \"$file\" does not contain an hash as expected, but instead I got '$hash'." ) );
    }
    my $last_update = CORE::delete( $hash->{last_update} );
    my $repo = CORE::delete( $hash->{cookies} );
    return( $self->error( "I was expecting the JSON cookies properties to be an array, but instead I got '$repo'" ) ) if( ref( $repo ) ne 'ARRAY' );
    foreach my $def ( @$repo )
    {
        if( !CORE::exists( $def->{name} ) ||
            !CORE::exists( $def->{value} ) )
        {
            next;
        }
        elsif( !defined( $def->{name} ) || !CORE::length( $def->{name} ) )
        {
            next:
        }
        my $c = $self->make( $def ) || do
        {
            next;
        };
        $self->add( $c ) || return( $self->pass_error );
    }
    return( $self );
}

sub load_as_lwp
{
    my $self = shift( @_ );
    my $file = shift( @_ ) || return( $self->error( "No filename was provided." ) );
    my $opts = $self->_get_args_as_hash( @_ );
    $opts->{decrypt} //= $self->encrypt;
    $opts->{algo} //= '';
    my $f = $self->new_file( $file );
    my $host = $opts->{host} || $self->host || '';
    $f->open( '<', { binmode => ( $opts->{decrypt} ? 'raw' : 'utf-8' ) }) || return( $self->pass_error( $f->error ) );
    my $error;
    local $/ = "\n";
    my $code = sub
    {
        return if( defined( $error ) );
        if( /^Set-Cookie3:[[:blank:]\h]*(.*?)$/ )
        {
            my $hv = Module::Generic::HeaderValue->new_from_header( $1, decode => 0 );
            if( !defined( $hv ) )
            {
                $error = Module::Generic::HeaderValue->error;
                return;
            }
            my( $name, $value ) = $hv->value->list;
            my $ref = { %{$hv->params}, name => $name, value => $value };
            # LWP uses a leading dot to mark cookies that apply to subdomains.
            if( defined( $ref->{domain} ) )
            {
                $ref->{implicit} = $ref->{domain} =~ s/^\.// ? 0 : 1;
            }
            $ref->{secure}    = 1 if( CORE::exists( $ref->{secure} ) );
            $ref->{http_only} = 1 if( CORE::exists( $ref->{httponly} ) );
            $ref->{discard}   = 1 if( CORE::exists( $ref->{discard} ) );
            $error = $self->error if( !defined( $self->add( $ref ) ) );
        }
        else
        {
            # Line does not match the regular expression.
        }
    };

    if( $opts->{decrypt} )
    {
        my $raw = $f->load;
        return( $self->pass_error( $f->error ) ) if( !defined( $raw ) );
        $f->close;
        my $data = $self->_crypt_data( 'unseal', $raw, $opts, 'lwp' );
        return( $self->pass_error ) if( !defined( $data ) );
        require Encode;
        local $@;
        $data = eval { Encode::decode( 'UTF-8', $data, Encode::FB_CROAK() ) };
        return( $self->error( "Invalid UTF-8 in decrypted cookie jar: $@" ) ) if( $@ );
        my $scalar = $self->new_scalar( \$data );
        my $io = $scalar->open || return( $self->pass_error( $! ) );
        $io->line( $code, chomp => 1, auto_next => 1 ) || return( $self->pass_error( $f->error ) );
        $io->close;
    }
    else
    {
        $f->line( $code, chomp => 1, auto_next => 1 ) || return( $self->pass_error( $f->error ) );
        $f->close;
    }
    return( $self->pass_error( $error ) ) if( defined( $error ) );
    return( $self );
}

sub load_as_mozilla
{
    my $self = shift( @_ );
    my $file = shift( @_ ) || return( $self->error( "No filename was provided." ) );
    my $f = $self->new_file( $file ) || return( $self->pass_error );
    my $opts = $self->_get_args_as_hash( @_ );
    return( $self->error( "This cookie jar format does not support encryption." ) ) if( $opts->{decrypt} // $self->encrypt );
    $opts->{use_dbi} //= 0;
    $opts->{sqlite} //= '';
    my $requires_dbi = $opts->{use_dbi} ? 1 : 0;
    return( $self->error( "Options 'use_dbi' and 'sqlite' are mutually exclusive." ) ) if( $requires_dbi && CORE::length( $opts->{sqlite} ) );
    # First, we copy the file, because Firefox locks it. Reserve a private directory
    # before copying any data, so SQLite auxiliary files are protected as well.
    my $tmpdir = $self->new_tempdir( mode => 0700, auto_remove => 1, debug => $self->debug ) || return( $self->pass_error );
    my @st = CORE::stat( "$tmpdir" );
    return( $self->error( "Unable to stat private SQLite directory '$tmpdir': $!" ) ) if( !@st );
    return( $self->error( "Unsafe private SQLite directory '$tmpdir'." ) ) if( !-d _ || $st[4] != $> || ( $st[2] & 0777 ) != 0700 );
    my $sqldb = $tmpdir->child( 'cookies.sqlite' ) || return( $self->pass_error( $tmpdir->error ) );
    # The temporary directory is automatically removed on early returns.
    local $@;
    my $fh;
    my $result = eval
    {
        # Create a private database file before copying, even inside the private directory.
        sysopen( $fh, "$sqldb", O_WRONLY | O_CREAT | O_EXCL, 0600 );
    };
    if( !$result || $@ )
    {
        return( $self->error( "Unable to create SQLite copy '$sqldb': ", ( $@ || $! ) ) );
    }

    $result = eval
    {
        close( $fh );
    };
    if( !$result || $@ )
    {
        return( $self->error( "Unable to close SQLite copy '$sqldb': ", ( $@ || $! ) ) );
    }
    $f->copy( $sqldb, overwrite => 1 ) || return( $self->pass_error( $f->error ) );
    # Now, try to load DBI and DBD::SQLite
    my $dbi_error;
    my $sqlite_bin;
    my $cookies = [];
    my $dbi_read = 0;
    $self->_load_class( 'version' ) || return( $self->pass_error );
    my $sql = <<EOT;
SELECT
   name
  ,value
  ,host AS "domain"
  ,path
  ,expiry AS "expires"
  ,isSecure AS "secure"
  ,sameSite AS "same_site"
  ,isHttpOnly AS "http_only"
  ,CAST( ( lastAccessed / 1000000 ) AS "INTEGER" ) AS "accessed"
  ,CAST( ( creationTime / 1000000 ) AS "INTEGER" ) AS "created"
FROM moz_cookies
EOT

    # If the user explicitly required the use of DBI/DBD::SQLite; or
    # the user has not explicitly required the use of DBI/DBD::SQLite nor of sqlite3 binary
    if( $requires_dbi || !CORE::length( $opts->{sqlite} ) )
    {
        # An unavailable optional backend must not trigger the caller's error callbacks.
        local $@;
        my $dbi_ok = eval{ require DBI; 1 };
        if( !$dbi_ok )
        {
            $dbi_error = "Unable to load DBI: $@";
            return( $self->error( $dbi_error ) ) if( $requires_dbi );
            warn( $dbi_error ) if( $self->_is_warnings_enabled( 'Cookie' ) );
        }
        else
        {
            $dbi_ok = eval{ require DBD::SQLite; 1 };
            if( !$dbi_ok )
            {
                $dbi_error = "Unable to load DBD::SQLite: $@";
                return( $self->error( $dbi_error ) ) if( $requires_dbi );
                warn( $dbi_error ) if( $self->_is_warnings_enabled( 'Cookie' ) );
            }
        }
        if( $dbi_ok )
        {
            my( $dbh, $tbl_check, $sth );
            my $cleanup = sub
            {
                my( $owner, $exception ) = @_;
                local $@;
                my @errors;
                $owner->_remove_error_callback( 'load_as_mozilla' );
                for( $tbl_check, $sth )
                {
                    if( $_ )
                    {
                        if( $_->{Active} )
                        {
                            my $rv = eval{ $_->finish };
                            push( @errors, "Unable to finish SQLite statement: " . ( $@ || $_->errstr || 'Unknown error' ) ) if( $@ || !$rv );
                        }
                        undef( $_ );
                    }
                }
                if( $dbh )
                {
                    if( $dbh->{Active} )
                    {
                        my $rv = eval{ $dbh->disconnect };
                        push( @errors, "Unable to disconnect from SQLite database ${sqldb}: " . ( $@ || $dbh->errstr || 'Unknown error' ) ) if( $@ || !$rv );
                    }
                    undef( $dbh );
                }
                if( $exception && @errors )
                {
                }
                return( \@errors );
            };
            $self->_register_error_callback( load_as_mozilla => $cleanup );
            DBI_READ:
            {
                # As of Firefox 106.0.5 (2022-11-06), the cookie table structure is:
                # CREATE TABLE moz_cookies(
                #   id INTEGER PRIMARY KEY,
                #   originAttributes TEXT NOT NULL DEFAULT '',
                #   name TEXT,
                #   value TEXT,
                #   host TEXT,
                #   path TEXT,
                #   expiry INTEGER,
                #   lastAccessed INTEGER,
                #   creationTime INTEGER,
                #   isSecure INTEGER,
                #   isHttpOnly INTEGER,
                #   inBrowserElement INTEGER DEFAULT 0,
                #   sameSite INTEGER DEFAULT 0,
                #   rawSameSite INTEGER DEFAULT 0,
                #   schemeMap INTEGER DEFAULT 0,
                #   CONSTRAINT moz_uniqueid UNIQUE(name, host, path, originAttributes)
                # );
                # 'expiry' is a unix timestamp
                # 'lastAccessed' and 'creationTime' are in microseconds
                # try-catch
                local $@;
                $dbh = eval
                {
                    DBI->connect( "dbi:SQLite:dbname=${sqldb}", '', '', { RaiseError => 1, PrintError => 0 } );
                };
                if( $@ || !$dbh )
                {
                    if( $requires_dbi )
                    {
                        return( $self->error( "Unable to connect to SQLite database file ${sqldb}: ", ( $@ || $DBI::errstr ) ) );
                    }
                    else
                    {
                        $dbi_error = join( '', "Non-fatal error occurred while trying to connect to SQLite database file ${sqldb}: ", ( $@ || $DBI::errstr ) );
                        warn( $dbi_error ) if( $self->_is_warnings_enabled( 'Cookie' ) );
                        last DBI_READ;
                    }
                }

                $tbl_check = eval
                {
                    $dbh->table_info( undef, undef, 'moz_cookies', 'TABLE' );
                };
                if( $@ || !$tbl_check )
                {
                    if( $requires_dbi )
                    {
                        return( $self->error( "Error checking for the existence of table 'moz_cookies' in SQLite database file ${sqldb}: ", ( $@ || $dbh->errstr ) ) );
                    }
                    else
                    {
                        $dbi_error = join( '', "Non-fatal error occurred while trying to check for the existence of table 'moz_cookies' in SQLite database file ${sqldb}: ", ( $@ || $dbh->errstr ) );
                        warn( $dbi_error ) if( $self->_is_warnings_enabled( 'Cookie' ) );
                        last DBI_READ;
                    }
                }

                my $rv = eval
                {
                    $tbl_check->execute;
                };
                if( $@ || !$rv )
                {
                    if( $requires_dbi )
                    {
                        return( $self->error( "Error executing a query to check existence of table 'moz_cookies': ", ( $@ || $tbl_check->errstr ) ) );
                    }
                    else
                    {
                        $dbi_error = join( '', "Non-fatal error occurred while trying to execute a query to check existence of table 'moz_cookies': ", ( $@ || $tbl_check->errstr ) );
                        warn( $dbi_error ) if( $self->_is_warnings_enabled( 'Cookie' ) );
                        last DBI_READ;
                    }
                }

                my $found = eval{ $tbl_check->fetchrow };
                if( $@ || $tbl_check->err )
                {
                    if( $requires_dbi )
                    {
                        return( $self->error( "Error fetching table information from SQLite mozilla cookies database ${sqldb}: ", ( $@ || $tbl_check->errstr ) ) );
                    }
                    else
                    {
                        $dbi_error = join( '', "Non-fatal error occurred while trying to fetch table information from SQLite mozilla cookies database ${sqldb}: ", ( $@ || $tbl_check->errstr ) );
                        warn( $dbi_error ) if( $self->_is_warnings_enabled( 'Cookie' ) );
                        last DBI_READ;
                    }
                }

                $rv = eval
                {
                    $tbl_check->finish;
                };
                if( $@ || !$rv )
                {
                    if( $requires_dbi )
                    {
                        return( $self->error( "Error finishing the query checking table 'moz_cookies': ", ( $@ || $tbl_check->errstr ) ) );
                    }
                    else
                    {
                        $dbi_error = join( '', "Non-fatal error occurred while trying to finish the query checking table 'moz_cookies': ", ( $@ || $tbl_check->errstr ) );
                        warn( $dbi_error ) if( $self->_is_warnings_enabled( 'Cookie' ) );
                        last DBI_READ;
                    }
                }
                undef( $tbl_check );

                if( !$found )
                {
                    if( $requires_dbi )
                    {
                        return( $self->error( "No table 'moz_cookies' found in SQLite mozilla cookies database ${sqldb}" ) );
                    }
                    else
                    {
                        $dbi_error = join( '', "Non-fatal error, but no table 'moz_cookies' found in SQLite mozilla cookies database ${sqldb}" );
                        warn( $dbi_error ) if( $self->_is_warnings_enabled( 'Cookie' ) );
                        last DBI_READ;
                    }
                }

                $sth = eval
                {
                    $dbh->prepare( $sql );
                };
                if( $@ || !$sth )
                {
                    if( $requires_dbi )
                    {
                        return( $self->error( "Error preparing the sql query to get all mozilla cookies from SQLite mozilla cookies database ${sqldb}: ", ( $@ || $dbh->errstr ), "\nSQL query was: ${sql}" ) );
                    }
                    else
                    {
                        $dbi_error = join( '', "Non-fatal error occurred while trying to prepare the sql query to get all mozilla cookies from SQLite mozilla cookies database ${sqldb}: ", ( $@ || $dbh->errstr ) );
                        warn( $dbi_error ) if( $self->_is_warnings_enabled( 'Cookie' ) );
                        last DBI_READ;
                    }
                }
                $rv = eval{ $sth->execute };
                if( $@ || !$rv )
                {
                    if( $requires_dbi )
                    {
                        return( $self->error( "Error executing the sql query to get all mozilla cookies from SQLite mozilla cookies database ${sqldb}: ", ( $@ || $sth->errstr ), "\nSQL query was: ${sql}" ) );
                    }
                    else
                    {
                        $dbi_error = join( '', "Non-fatal error occurred while trying to execute the sql query to get all mozilla cookies from SQLite mozilla cookies database ${sqldb}: ", ( $@ || $sth->errstr ) );
                        warn( $dbi_error ) if( $self->_is_warnings_enabled( 'Cookie' ) );
                        last DBI_READ;
                    }
                }
                $cookies = eval{ $sth->fetchall_arrayref };
                if( $@ || !defined( $cookies ) || $sth->err )
                {
                    if( $requires_dbi )
                    {
                        return( $self->error( "Error retrieving SQL data from SQLite mozilla cookies database ${sqldb}: ", ( $@ || $sth->errstr ) ) );
                    }
                    else
                    {
                        $dbi_error = join( '', "Non-fatal error occurred while trying to retrieve SQL data from SQLite mozilla cookies database ${sqldb}: ", ( $@ || $sth->errstr ) );
                        warn( $dbi_error ) if( $self->_is_warnings_enabled( 'Cookie' ) );
                        last DBI_READ;
                    }
                }
                $rv = eval{ $sth->finish };
                return( $self->error( "Unable to finish the Mozilla cookie query: ", ( $@ || $sth->errstr || 'Unknown error' ) ) ) if( $@ || !$rv );
                undef( $sth );
                $rv = eval{ $dbh->disconnect };
                return( $self->error( "Unable to disconnect from SQLite database ${sqldb}: ", ( $@ || $dbh->errstr || 'Unknown error' ) ) ) if( $@ || !$rv );
                undef( $dbh );
                $dbi_read = 1;
            }
            my $errors = $cleanup->( $self );
            return( $self->error( join( "\n", @$errors ) ) ) if( @$errors );
        }
    }

    # Use sqlite3 if DBI was not requested or did not complete the read.
    # A successful DBI read of an empty table must not trigger a fallback.
    if( !$dbi_read && !$requires_dbi )
    {
        my $fallback_context = defined( $dbi_error ) ? "\nDBI diagnostic: $dbi_error" : '';
        # If the user required specific sqlite3 binary
        if( exists( $opts->{sqlite} ) && defined( $opts->{sqlite} ) && CORE::length( $opts->{sqlite} ) )
        {
            if( !-e( $opts->{sqlite} ) )
            {
                return( $self->error( "sqlite3 binary path provided \"$opts->{sqlite}\" does not exist." ) );
            }
            elsif( !-x( $opts->{sqlite} ) )
            {
                return( $self->error( "sqlite3 binary path provided \"$opts->{sqlite}\" is not executable by user id $>" ) );
            }
            $sqlite_bin = $opts->{sqlite};
        }
        else
        {
            $self->_load_class( 'File::Which' ) || return( $self->pass_error );
            my $bin = File::Which::which( 'sqlite3' );
            if( !defined( $bin ) )
            {
                return( $self->error( "DBI could not read the Mozilla cookie database and I could not find the sqlite3 binary anywhere.", $fallback_context ) );
            }
            $sqlite_bin = $bin;
        }

        # Hexadecimal text columns cannot contain the separator or a line break.
        # SQLite's dynamic typing requires an explicit cast for numeric columns as well.
        # Ignore the user's SQLite startup file, which can change the output format or run commands.
        my $cli_sql = "SELECT hex(name), hex(value), hex(domain), hex(path), CAST(expires AS INTEGER), CAST(secure AS INTEGER), CAST(same_site AS INTEGER), CAST(http_only AS INTEGER), CAST(accessed AS INTEGER), CAST(created AS INTEGER) FROM ($sql)";
        $cli_sql =~ s/\n/ /gs;
        $cookies = [];
        open( my $fh, '-|', $sqlite_bin, '-batch', '-init', Module::Generic::File->devnull, '-noheader', '-list', '-separator', '|', "${sqldb}", $cli_sql ) ||
            return( $self->error( "Failed to execute sqlite3 binary with sql query to get all mozilla cookies from database ${sqldb}: $!", $fallback_context ) );
        while( defined( my $line = <$fh> ) )
        {
            chomp( $line );
            my @row = split( /\|/, $line, -1 );
            if( @row != 10 || grep( !/\A(?:[0-9a-fA-F]{2})*\z/, @row[0..3] ) || grep( !/\A(?:-?[0-9]+)?\z/, @row[4..9] ) )
            {
                close( $fh );
                return( $self->error( "Invalid cookie row returned by sqlite3.", $fallback_context ) );
            }
            @row[0..3] = map( pack( 'H*', $_ ), @row[0..3] );
            @row[4..9] = map( CORE::length( $_ ) ? $_ : undef(), @row[4..9] );
            push( @$cookies, \@row );
        }
        close( $fh ) || return( $self->error( "sqlite3 failed to read the Mozilla cookie database (status $?).", $fallback_context ) );
    }

    foreach my $ref ( @$cookies )
    {
        my( $name, $value, $domain, $path, $expires, $secure, $same_site, $http_only, $accessed, $created ) = @$ref;
        # Firefox distinguishes domain cookies by a leading dot.
        my $implicit = $domain =~ s/^\.// ? 0 : 1;
        $self->add({
            name    => $name,
            value   => $value,
            domain  => $domain,
            implicit => $implicit,
            path    => $path,
            expires => $expires,
            secure  => $secure,
            http_only => $http_only,
            same_site => $same_site,
            accessed_on => $accessed,
            created_on => $created,
        }) || return( $self->pass_error );
    }

    # Remove the private directory explicitly on success; early returns use auto_remove.
    if( !$tmpdir->rmtree || $tmpdir->exists )
    {
        return( $self->error( "Unable to remove private SQLite directory '$tmpdir'." ) );
    }
    $tmpdir->auto_remove(0);
    return( $self );
}

sub load_as_netscape
{
    my $self = shift( @_ );
    my $file = shift( @_ ) || return( $self->error( "No filename was provided." ) );
    my $f = $self->new_file( $file ) || return( $self->pass_error );
    my $opts = $self->_get_args_as_hash( @_ );
    return( $self->error( "This cookie jar format does not support encryption." ) ) if( $opts->{decrypt} // $self->encrypt );
    my $host = $opts->{host} || $self->host || '';
    $f->open || return( $self->pass_error( $f->error ) );
    $f->line(sub
    {
        return(1) if( /^#/ || !CORE::length( $_ ) );
        my @fields = split( /\t/, $_, -1 );
        return(1) if( scalar( @fields ) != 7 );
        my( $domain, $sub_too, $path, $secure, $expires, $name, $value ) = @fields;
        $secure = ( lc( $secure ) eq 'true' ? 1 : 0 );
        # rfc6265 makes obsolete domains prepended with a dot.
        $domain =~ s/^\.//;
        $self->add({
            name    => $name,
            value   => $value,
            domain  => $domain,
            implicit => ( lc( $sub_too // '' ) eq 'true' ? 0 : 1 ),
            path    => $path,
            expires => $expires,
            secure  => $secure,
        });
    }, chomp => 1, auto_next => 1 ) || return( $self->pass_error( $f->error ) );
    return( $self );
}

sub make
{
    my $self = shift( @_ );
    my $opts = $self->_get_args_as_hash( @_ );
    no overloading;
    return( $self->error( "Cookie name was not provided." ) ) if( !defined( $opts->{name} ) || !CORE::length( $opts->{name} ) );
    $opts->{debug} = $self->debug;
    my $c = Cookie->new( debug => $self->debug );
    return( $self->pass_error( Cookie->error ) ) if( !defined( $c ) );
    $c->apply( $opts ) || return( $self->pass_error( $c->error ) );
    return( $c );
}

sub merge
{
    my $self = shift( @_ );
    my $jar  = shift( @_ ) || return( $self->error( "No Cookie::Jar object was provided to merge." ) );
    my $opts = $self->_get_args_as_hash( @_ );
    return( $self->error( "Cookie::Jar object provided (", overload::StrVal( $jar // 'undef' ), ") is not a Cookie::Jar object." ) ) if( !$self->_is_a( $jar, 'Cookie::Jar' ) );
    # We require the do method on purpose, because the scan method is from the old HTTP::Cookies api which does not send an object, but a list of cookie property value
    return( $self->error( "Cookie::Jar object provided does not have a method \"do\"." ) ) if( !$jar->can( 'do' ) );
    $opts->{overwrite} //= 0;
    $opts->{host} //= $self->host || '';
    $opts->{die} //= 0;
    my $n = 0;
    my $error;
    $jar->do(sub
    {
        # Skip the rest if we already found an error
        return if( defined( $error ) );
        my $c = shift( @_ );
        if( $self->_is_object( $c ) )
        {
            if( $self->_is_a( $c, 'Cookie' ) )
            {
                if( $opts->{overwrite} )
                {
                    $self->replace( $c );
                }
                else
                {
                    $self->add( $c );
                }
                $n++;
            }
            elsif( $c->can( 'name' ) && 
                   $c->can( 'value' ) && 
                   $c->can( 'domain' ) &&
                   $c->can( 'path' ) && 
                   $c->can( 'expires' ) && 
                   $c->can( 'max_age' ) && 
                   $c->can( 'port' ) && 
                   $c->can( 'secure' ) && 
                   $c->can( 'same_site' ) && 
                   $c->can( 'http_only' ) )
            {
                my $new = $jar->make(
                    name => $c->name,
                    value => $c->value,
                    domain => $c->domain,
                    path => $c->path,
                    expires => $c->expires,
                    max_age => $c->max_age,
                    http_only => $c->http_only,
                    same_site => $c->same_site,
                    secure => $c->secure,
                );
                if( !defined( $new ) )
                {
                    $error = $jar->error;
                    die( $error ) if( $opts->{die} );
                }
                else
                {
                    if( $opts->{overwrite} )
                    {
                        $self->replace( $new );
                    }
                    else
                    {
                        $self->add( $new );
                    }
                    $n++;
                }
            }
            else
            {
                $error = "Cookie object received (" . overload::StrVal( $c // 'undef' ) . ") is not a Cookie object and does not support the methods name, value, domain, path, port, expires, max_age, secure, same_site and http_only";
                die( $error ) if( $opts->{die} );
            }
        }
    });
    return( $self->error( $error ) ) if( defined( $error ) );
    return( $self );
}

# Swell:
# "if the Cookie header field contains two cookies with the same name (e.g., that were set with different Path or Domain attributes), servers SHOULD NOT rely upon the order in which these cookies appear in the header field."
# <https://datatracker.ietf.org/doc/html/rfc6265#section-4.2.2>
sub parse
{
    my $self = shift( @_ );
    my $raw  = shift( @_ );
    my $ref = $self->new_array;
    return( $ref ) unless( defined( $raw ) && CORE::length( $raw ) );
    my @pairs = grep( /=/, split( /; ?/, $raw ) );
    foreach my $pair ( @pairs )
    {
        # Remove leading and trailing whitespaces
        $pair =~ s/^[[:blank:]\h]+|[[:blank:]\h]+$//g;
        my( $k, $v ) = split( '=', $pair, 2 );
        # Only the value is decoded; the name must remain a literal HTTP token.
        $k =~ s/[ \t]+\z//;
        next if( !Cookie->_valid_name( $k ) );
        $v = '' unless( defined( $v ) );
        $v =~ s/\A"(.*)"\z/$1/;
        $v = URI::Escape::uri_unescape( $v );
        $ref->push( { name => $k, value => $v } );
    }
    return( $ref );
}

sub purge
{
    my $self = shift( @_ );
    my $ref  = $self->_cookies;
    my $removed = $self->new_array;
    for( my $i = 0; $i < scalar( @$ref ); $i++ )
    {
        my $c = $ref->[$i];
        if( $c->is_expired )
        {
            $self->delete( $c ) || return( $self->pass_error );
            $removed->push( $c );
        }
    }
    return( $removed );
}

sub repo { return( shift->_set_get_array_as_object( '_cookies', @_ ) ); }

sub replace
{
    my $self = shift( @_ );
    my( $c, $old ) = @_;
    my $idx = $self->_index;
    my $ref = $self->_cookies;
    return( $self->error( "No cookie object was provided." ) ) if( !defined( $c ) );
    return( $self->error( "Cookie object provided is not a Cookie object." ) ) if( !$self->_is_a( $c, 'Cookie' ) );
    my $replaced = $self->new_array;
    if( defined( $old ) )
    {
        return( $self->error( "Old cookie object to be replaced is not a Cookie object." ) ) if( !$self->_is_a( $old, 'Cookie' ) );
        if( $c->name ne $old->name ||
            $c->domain ne $old->domain ||
            $c->path ne $old->path )
        {
            return( $self->error( "New cookie name '", $c->name, "' with host '", $c->domain, "' and path '", $c->path, "' does not match old cookie name '", $old->name, "' with host '", $old->host, "' and path '", $old->path, "'" ) );
        }
        my $key = $self->key( $old ) || return( $self->pass_error );
        my $addr = Scalar::Util::refaddr( $old );
        if( CORE::exists( $idx->{ $key } ) )
        {
            for( my $i = 0; $i < scalar( @{$idx->{ $key }} ); $i++ )
            {
                if( Scalar::Util::refaddr( $idx->{ $key }->[$i] ) eq $addr )
                {
                    $idx->{ $key }->[$i] = $c;
                    last;
                }
            }
        }
        for( my $i = 0; $i < scalar( @$ref ); $i++ )
        {
            if( Scalar::Util::refaddr( $ref->[$i] ) eq $addr )
            {
                $replaced->push( $ref->[$i] );
                $ref->[$i] = $c;
                last;
            }
        }
    }
    else
    {
        my $key = $self->key( $c ) || return( $self->pass_error );
        $replaced->push( CORE::exists( $idx->{ $key } ) ? @{$idx->{ $key }} : () );
        foreach my $old ( @$replaced )
        {
            my $addr = Scalar::Util::refaddr( $old );
            for( my $j = 0; $j < scalar( @$ref ); $j++ )
            {
                if( Scalar::Util::refaddr( $ref->[$j] ) eq $addr )
                {
                    CORE::splice( @$ref, $j, 1 );
                    $j--;
                    last;
                }
            }
        }
        $idx->{ $key } = [ $c ];
    }
    return( $replaced );
}

sub request { return( shift->_set_get_object_without_init( 'request', 'Apache2::RequestRec', @_ ) ); }

sub save
{
    my $self = shift( @_ );
    my $file = shift( @_ ) || return( $self->error( "No filename was provided." ) );
    my $opts = $self->_get_args_as_hash( @_ );
    $opts->{encrypt} //= $self->encrypt;
    $opts->{algo} //= '';
    $opts->{format} //= '';
    return( $self->save_as_lwp( $file, $opts ) ) if( $opts->{format} eq 'lwp' );
    my $all = [];
    my $ref = $self->_cookies;
    foreach my $c ( @$ref )
    {
        push( @$all, $c->as_hash );
    }
    my $tz;
    # DateTime::Lite::TimeZone::Local will return an error if the local timezone is not set.
    # try-catch
    local $@;
    eval
    {
        $tz = DateTime::Lite::TimeZone->new( name => 'local' );
    };
    if( $@ || !defined( $tz ) )
    {
        $tz = DateTime::Lite::TimeZone->new( name => 'UTC' );
    }
    my $today = DateTime::Lite->now( time_zone => $tz );
    my $dt_fmt = DateTime::Format::Lite->new(
        pattern => '%FT%T%z',
        # Unnecessary
        # locale => 'en_GB',
        time_zone => $tz->name,
    );
    $today->set_formatter( $dt_fmt );
    my $data = { cookies => $all, updated_on => "$today" };

    my $f = $self->new_file( $file ) || return( $self->pass_error );
    my $j = JSON->new->allow_nonref->pretty->canonical->convert_blessed->utf8;
    my $json;
    # try-catch
    $json = eval
    {
        $j->encode( $data );
    };
    if( $@ )
    {
        return( $self->error( "Unable to encode data to json: $@" ) );
    }

    if( $opts->{encrypt} )
    {
        $json = $self->_crypt_data( 'seal', $json, $opts, 'json' );
        return( $self->pass_error ) if( !defined( $json ) );
    }
    return( $self->_save_atomic( $f, $json ) );
}

sub save_as_lwp
{
    my $self = shift( @_ );
    my $file = shift( @_ ) || return( $self->error( "No filename was provided." ) );
    my $opts = $self->_get_args_as_hash( @_ );
    $opts->{encrypt} //= $self->encrypt;
    $opts->{algo} //= '';
    $opts->{skip_discard} //= 0;
    $opts->{skip_expired} //= 0;
    return( $self->error( "No file to write cookies was specified." ) ) if( !$file );
    my $f = $self->new_file( $file ) || return( $self->pass_error );

    my $raw = "#LWP-Cookies-1.0\n";
    my $now = DateTime::Lite->now;
    my $scanned = $self->scan(sub
    {
        my $c = shift( @_ );
        return(1) if( $c->discard && $opts->{skip_discard} );
        return(1) if( $c->expires && $c->expires < $now && $opts->{skip_expired} );
        my $vals = $c->as_hash;
        # HeaderValue does not safely round-trip arbitrary quotes, delimiters or line breaks.
        # Skip only records which cannot be represented safely in this legacy format.
        if( !Cookie->_valid_name( $vals->{name} ) )
        {
            return(0);
        }
        foreach my $field ( qw( name value path domain port comment commentURL same_site ) )
        {
            if( defined( $vals->{ $field } ) && $vals->{ $field } =~ /[\x00-\x1f\x7f";\\]/ )
            {
                return(0);
            }
        }
        $vals->{path_spec} = 1 if( CORE::length( $vals->{path} ) );
        # In HTTP::Cookies logic, version 1 is rfc2109, version 2 is rfc6265
        $vals->{version} = 2;
        my $hv = Module::Generic::HeaderValue->new( [CORE::delete( @$vals{qw( name value )} )] );
        if( !defined( $hv ) )
        {
            return(0);
        }
        $hv->param( path => sprintf( '"%s"', $vals->{path} ) );
        $hv->param( domain => ( $c->host_only ? $c->domain->scalar : '.' . $c->domain->scalar ) );
        $hv->param( port => $vals->{port} ) if( defined( $vals->{port} ) && CORE::length( $vals->{port} ) );
        $hv->param( path_spec => undef() ) if( defined( $vals->{path_spec} ) && $vals->{path_spec} );
        $hv->param( secure => undef() ) if( defined( $vals->{secure} ) && $vals->{secure} );
        $hv->param( expires => sprintf( '"%s"', "$vals->{expires}" ) ) if( $vals->{expires} );
        $hv->param( httponly => undef() ) if( $c->http_only );
        $hv->param( samesite => $c->same_site->scalar ) if( $c->same_site->defined );
        $hv->param( discard => undef() ) if( defined( $vals->{discard} ) && $vals->{discard} );
        if( defined( $vals->{comment} ) && CORE::length( $vals->{comment} ) )
        {
            $vals->{comment} =~ s/(?<!\\)\"/\\\"/g;
            $hv->param( comment => sprintf( '"%s"', $vals->{comment} ) );
        }
        $hv->param( commentURL => $vals->{commentURL} ) if( defined( $vals->{commentURL} ) && CORE::length( $vals->{commentURL} ) );
        $hv->param( version => $vals->{version} );
        my $line = $hv->as_string;
        if( !defined( $line ) || $line =~ /[\r\n]/ )
        {
            return(0);
        }
        $raw .= "Set-Cookie3: $line\n";
        return(1);
    });
    return( $self->pass_error ) if( !defined( $scanned ) );
    require Encode;
    local $@;
    $raw = eval { Encode::encode( 'UTF-8', $raw, Encode::FB_CROAK() ) };
    return( $self->error( "Unable to encode cookie jar as UTF-8: $@" ) ) if( $@ );
    if( $opts->{encrypt} )
    {
        $raw = $self->_crypt_data( 'seal', $raw, $opts, 'lwp' );
        return( $self->pass_error ) if( !defined( $raw ) );
    }
    return( $self->_save_atomic( $f, $raw ) );
}

sub save_as_mozilla
{
    my $self = shift( @_ );
    my $file = shift( @_ ) || return( $self->error( "No database file to write cookies was specified." ) );
    my $opts = $self->_get_args_as_hash( @_ );
    return( $self->error( "This cookie jar format does not support encryption." ) ) if( $opts->{encrypt} // $self->encrypt );
    $opts->{log_sql} //= '';
    $opts->{overwrite} //= 0;
    $opts->{rollback} //= 0;
    $opts->{skip_discard} //= 0;
    $opts->{skip_expired} //= 0;
    $opts->{sqlite} //= '';
    $opts->{use_dbi} //= 0;
    my $sqldb = $self->new_file( $file ) || return( $self->pass_error );
    my $dbi_error;
    my $dbi_write_attempted = 0;
    my $sqlite_bin;
    my $requires_dbi = ( CORE::exists( $opts->{use_dbi} ) && defined( $opts->{use_dbi} ) && $opts->{use_dbi} ) ? 1 : 0;
    return( $self->error( "Options 'use_dbi' and 'sqlite' are mutually exclusive." ) ) if( $requires_dbi && CORE::length( $opts->{sqlite} ) );
    $self->_load_class( 'version' ) || return( $self->pass_error );
    my $db_file_exists = $sqldb->exists;
    my $table_moz_cookies_exists = 0;
    # As of Firefox 106.0.5 (2022-11-06), the cookie table structure is:
    # 'expiry' is a unix timestamp
    # 'lastAccessed' and 'creationTime' are in microseconds
    my $create_table_sql = <<EOT;
CREATE TABLE moz_cookies(
  id INTEGER PRIMARY KEY,
  originAttributes TEXT NOT NULL DEFAULT '',
  name TEXT,
  value TEXT,
  host TEXT,
  path TEXT,
  expiry INTEGER,
  lastAccessed INTEGER,
  creationTime INTEGER,
  isSecure INTEGER,
  isHttpOnly INTEGER,
  inBrowserElement INTEGER DEFAULT 0,
  sameSite INTEGER DEFAULT 0,
  rawSameSite INTEGER DEFAULT 0,
  schemeMap INTEGER DEFAULT 0,
  CONSTRAINT moz_uniqueid UNIQUE(name, host, path, originAttributes)
)
EOT
    my $core_fields = 
    {
        name            => { type => 'TEXT',    constant => 'SQL_VARCHAR' },
        value           => { type => 'TEXT',    constant => 'SQL_VARCHAR' },
        host            => { type => 'TEXT',    constant => 'SQL_VARCHAR' },
        path            => { type => 'TEXT',    constant => 'SQL_VARCHAR' },
        expiry          => { type => 'INTEGER', constant => 'SQL_INTEGER' },
        isSecure        => { type => 'INTEGER', constant => 'SQL_INTEGER' },
        sameSite        => { type => 'INTEGER', constant => 'SQL_INTEGER' },
        isHttpOnly      => { type => 'INTEGER', constant => 'SQL_INTEGER' },
        lastAccessed    => { type => 'INTEGER', constant => 'SQL_INTEGER' },
        creationTime    => { type => 'INTEGER', constant => 'SQL_INTEGER' },
    };
    # To hold the cookies data to be saved
    my $cookies = [];
    my $now = DateTime::Lite->now;
    my $can_do_upsert = 0;
    my $get_cookies = sub
    {
        my $c = shift( @_ );
        return(1) if( $c->discard && $opts->{skip_discard} );
        return(1) if( $c->expires && $c->expires < $now && $opts->{skip_expired} );
        # Offset 0 is the value, offset 1 is the data type for DBI and offset 2 is the field name used for the sqlite3 binary method
        my $row = 
        [
            [$c->name->scalar, $core_fields->{name}->{constant}, 'name'],
            [$c->value->scalar, $core_fields->{value}->{constant}, 'value'],
            [( $c->host_only ? $c->domain->scalar : '.' . $c->domain->scalar ), $core_fields->{host}->{constant}, 'host'],
            [$c->path->scalar, $core_fields->{path}->{constant}, 'path'],
            [( $c->expires ? $c->expires->epoch : undef ), $core_fields->{expiry}->{constant}, 'expiry'],
            [( $c->secure ? 1 : 0 ), $core_fields->{isSecure}->{constant}, 'isSecure'],
            [( $c->same_site->lc eq 'strict' ? 1 : 0 ), $core_fields->{sameSite}->{constant}, 'sameSite'],
            [( $c->http_only ? 1 : 0 ), $core_fields->{isHttpOnly}->{constant}, 'isHttpOnly'],
            [( $c->accessed_on ? ( $c->accessed_on->epoch * 1000000 ) : undef ), $core_fields->{lastAccessed}->{constant}, 'lastAccessed'],
            [( $c->created_on ? ( $c->created_on->epoch * 1000000 ) : undef ), $core_fields->{creationTime}->{constant}, 'creationTime'],
        ];
        if( $can_do_upsert )
        {
            push( @$row, [$c->value->scalar, $core_fields->{value}->{constant}, 'value'] );
            push( @$row, [( $c->expires ? $c->expires->epoch : undef ), $core_fields->{expiry}->{constant}, 'expiry'] );
            push( @$row, [( $c->secure ? 1 : 0 ), $core_fields->{isSecure}->{constant}, 'isSecure'] );
            push( @$row, [( $c->same_site->lc eq 'strict' ? 1 : 0 ), $core_fields->{sameSite}->{constant}, 'sameSite'] );
            push( @$row, [( $c->http_only ? 1 : 0 ), $core_fields->{isHttpOnly}->{constant}, 'isHttpOnly'] );
            push( @$row, [( $c->accessed_on ? ( $c->accessed_on->epoch * 1000000 ) : undef ), $core_fields->{lastAccessed}->{constant}, 'lastAccessed'] );
            push( @$row, [( $c->created_on ? ( $c->created_on->epoch * 1000000 ) : undef ), $core_fields->{creationTime}->{constant}, 'creationTime'] );
        }
        push( @$cookies, $row );
    };

    # From SQLite version 3.24.0
    # update if there is a constraint violation on 'moz_uniqueid', i.e. name, host, path, originAttributes
    my $upsert_sql = <<EOT;
INSERT INTO moz_cookies (name, value, host, path, expiry, isSecure, sameSite, isHttpOnly, lastAccessed, creationTime)
VALUES(?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
ON CONFLICT(name, host, path, originAttributes)
DO UPDATE SET value = ?, expiry = ?, isSecure = ?, sameSite = ?, isHttpOnly = ?, lastAccessed = ?, creationTime = ?
EOT
    my $insert_ignore_sql = <<EOT;
INSERT OR IGNORE INTO moz_cookies (name, value, host, path, expiry, isSecure, sameSite, isHttpOnly, lastAccessed, creationTime)
VALUES(?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
EOT
    my $insert_replace_sql = <<EOT;
INSERT OR REPLACE INTO moz_cookies (name, value, host, path, expiry, isSecure, sameSite, isHttpOnly, lastAccessed, creationTime)
VALUES(?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
EOT

    # Required version for upsert
    my $req_v = version->parse( '3.24.0' );
    my $log_file;
    if( $opts->{log_sql} )
    {
        $log_file = $self->new_file( $opts->{log_sql} ) ||
            return( $self->pass_error );
    }

    # If the user explicitly required the use of DBI/DBD::SQLite; or
    # the user has not explicitly required the use of DBI/DBD::SQLite nor of sqlite3 binary
    if( $requires_dbi || !CORE::length( $opts->{sqlite} ) )
    {
        local $@;
        # Optional modules must not trigger the error callbacks merely because
        # they are unavailable. No imports are needed by this method.
        my $dbi_ok = eval{ require DBI; 1 };
        if( !$dbi_ok )
        {
            $dbi_error = "Unable to load DBI: $@";
            return( $self->error( $dbi_error ) ) if( $requires_dbi );
            warn( $dbi_error ) if( $self->_is_warnings_enabled( 'Cookie' ) );
        }
        else
        {
            $dbi_ok = eval{ require DBD::SQLite; 1 };
            if( !$dbi_ok )
            {
                $dbi_error = "Unable to load DBD::SQLite: $@";
                return( $self->error( $dbi_error ) ) if( $requires_dbi );
                warn( $dbi_error ) if( $self->_is_warnings_enabled( 'Cookie' ) );
            }
        }
        if( $dbi_ok )
        {
            my( $dbh, $version_sth, $tbl_check, $drop_sth, $tbl_info_sth, $create_table_sth, $insert_sth );
            my $transaction = 0;
            my $cleanup = sub
            {
                my( $owner, $exception ) = @_;
                local $@;
                my @errors;
                # Remove the callback before releasing resources, so cleanup cannot recurse.
                $owner->_remove_error_callback( 'save_as_mozilla' );
                for( $version_sth, $tbl_check, $drop_sth, $tbl_info_sth, $create_table_sth, $insert_sth )
                {
                    if( $_ )
                    {
                        if( $_->{Active} )
                        {
                            my $rv = eval{ $_->finish };
                            push( @errors, "Error finishing SQLite statement: " . ( $@ || $_->errstr || 'Unknown error' ) ) if( $@ || !$rv );
                        }
                        undef( $_ );
                    }
                }
                if( $dbh )
                {
                    if( $transaction )
                    {
                        my $rv = eval{ $dbh->rollback };
                        push( @errors, "Error rolling back SQLite transaction: " . ( $@ || $dbh->errstr || 'Unknown error' ) ) if( $@ || !$rv );
                        $transaction = 0;
                    }
                    my $rv = eval{ $dbh->disconnect };
                    push( @errors, "Error disconnecting from SQLite database ${sqldb}: " . ( $@ || $dbh->errstr || 'Unknown error' ) ) if( $@ || !$rv );
                    undef( $dbh );
                }
                if( $log_file && $log_file->opened )
                {
                    my $rv = eval{ $log_file->close };
                    push( @errors, "Error closing SQL log file ${log_file}: " . ( $@ || $log_file->error || 'Unknown error' ) ) if( $@ || !$rv );
                }
                my $error = join( "\n", @errors );
                return( $error );
            };
            $self->_register_error_callback( save_as_mozilla => $cleanup );
            DBI_WRITE:
            {
                foreach my $f ( keys( %$core_fields ) )
                {
                    my $code = DBI->can( $core_fields->{ $f }->{constant} );
                    if( !$code )
                    {
                        $dbi_error = join( '', "DBI has no data type '", $core_fields->{ $f }->{constant}, "'." );
                        return( $self->error( $dbi_error ) ) if( $requires_dbi || ( $dbi_write_attempted && !$transaction ) );
                        warn( $dbi_error ) if( $self->_is_warnings_enabled( 'Cookie' ) );
                        last DBI_WRITE;
                    }
                    $core_fields->{ $f }->{constant} = $code->();
                }

                local $@;
                $dbh = eval
                {
                    DBI->connect( "dbi:SQLite:dbname=${sqldb}", '', '', { RaiseError => 1, PrintError => 0, AutoCommit => 1 } );
                };
                if( $@ || !$dbh )
                {
                    $dbi_error = join( '', "Unable to connect to SQLite database file ${sqldb}: ", ( $@ || $DBI::errstr ) );
                    return( $self->error( $dbi_error ) ) if( $requires_dbi || ( $dbi_write_attempted && !$transaction ) );
                    warn( $dbi_error ) if( $self->_is_warnings_enabled( 'Cookie' ) );
                    last DBI_WRITE;
                }
                if( $opts->{log_sql} )
                {
                    if( !$log_file->open( '>>', { binmode => 'utf-8', autoflush => 1 } ) )
                    {
                        return( $self->error( "Unable to append to log file ${log_file}: ", $log_file->error->message ) );
                    }
                    my $trace_ok = eval
                    {
                        $dbh->sqlite_trace(sub
                        {
                            my $sql = shift( @_ );
                            $log_file->print( $sql, "\n" );
                        });
                        1;
                    };
                    return( $self->error( "Unable to enable SQLite tracing for ${sqldb}: $@" ) ) if( !$trace_ok );
                }
                my $rv;
                my $version_sql = q{SELECT sqlite_version()};
                $version_sth = eval{ $dbh->prepare( $version_sql ) };
                if( $@ || !$version_sth )
                {
                    $dbi_error = join( '', "Error preparing a sql query to get the SQLite driver version: ", ( $@ || $dbh->errstr ), "\nSQL query was ${version_sql}" );
                    return( $self->error( $dbi_error ) ) if( $requires_dbi || ( $dbi_write_attempted && !$transaction ) );
                    warn( $dbi_error ) if( $self->_is_warnings_enabled( 'Cookie' ) );
                    last DBI_WRITE;
                }
                $rv = eval{ $version_sth->execute };
                if( $@ || !$rv )
                {
                    $dbi_error = join( '', "Error executing a sql query to get the SQLite driver version: ", ( $@ || $version_sth->errstr ), "\nSQL query was ${version_sql}" );
                    return( $self->error( $dbi_error ) ) if( $requires_dbi || ( $dbi_write_attempted && !$transaction ) );
                    warn( $dbi_error ) if( $self->_is_warnings_enabled( 'Cookie' ) );
                    last DBI_WRITE;
                }
                my $sqlite_version = eval{ $version_sth->fetchrow };
                if( $@ || !defined( $sqlite_version ) )
                {
                    $dbi_error = join( '', "Error retrieving the SQLite driver version: ", ( $@ || $version_sth->errstr ) );
                    return( $self->error( $dbi_error ) ) if( $requires_dbi || ( $dbi_write_attempted && !$transaction ) );
                    warn( $dbi_error ) if( $self->_is_warnings_enabled( 'Cookie' ) );
                    last DBI_WRITE;
                }

                $rv = eval
                {
                    $version_sth->finish;
                };
                if( $@ || !$rv )
                {
                    $dbi_error = join( '', "Error finishing the query to retrieve the SQLite driver version: ", ( $@ || $version_sth->errstr ) );
                    return( $self->error( $dbi_error ) ) if( $requires_dbi || ( $dbi_write_attempted && !$transaction ) );
                    warn( $dbi_error ) if( $self->_is_warnings_enabled( 'Cookie' ) );
                    last DBI_WRITE;
                }
                undef( $version_sth );
                my $sql_v = eval{ version->parse( $sqlite_version ) };
                if( $@ || !defined( $sql_v ) )
                {
                    $dbi_error = "Invalid SQLite driver version '${sqlite_version}': " . ( $@ || 'Unknown error' );
                    return( $self->error( $dbi_error ) ) if( $requires_dbi );
                    warn( $dbi_error ) if( $self->_is_warnings_enabled( 'Cookie' ) );
                    last DBI_WRITE;
                }

                if( $opts->{rollback} )
                {
                    $rv = eval{ $dbh->begin_work };
                    if( $@ || !$rv )
                    {
                        $dbi_error = "Unable to begin SQLite transaction for ${sqldb}: " . ( $@ || $dbh->errstr || 'Unknown error' );
                        return( $self->error( $dbi_error ) ) if( $requires_dbi );
                        warn( $dbi_error ) if( $self->_is_warnings_enabled( 'Cookie' ) );
                        last DBI_WRITE;
                    }
                    $transaction = 1;
                }

                if( $db_file_exists )
                {
                    # my $tbl_check = $dbh->table_info( undef, undef, 'moz_cookies', 'TABLE' ) ||
                    $tbl_check = eval{ $dbh->prepare( q{SELECT name FROM sqlite_master WHERE type IN ('table') AND name IS 'moz_cookies'} ) };
                    if( $@ || !$tbl_check )
                    {
                        $dbi_error = join( '', "Error preparing a sql query to check for existence of table 'moz_cookies' in SQLite database file ${sqldb}: ", ( $@ || $dbh->errstr ) );
                        return( $self->error( $dbi_error ) ) if( $requires_dbi || ( $dbi_write_attempted && !$transaction ) );
                        warn( $dbi_error ) if( $self->_is_warnings_enabled( 'Cookie' ) );
                        last DBI_WRITE;
                    }
                    $rv = eval{ $tbl_check->execute };
                    if( $@ || !$rv )
                    {
                        $dbi_error = join( '', "Error executing a query to check existence of table 'moz_cookies': ", ( $@ || $tbl_check->errstr ) );
                        return( $self->error( $dbi_error ) ) if( $requires_dbi || ( $dbi_write_attempted && !$transaction ) );
                        warn( $dbi_error ) if( $self->_is_warnings_enabled( 'Cookie' ) );
                        last DBI_WRITE;
                    }
                    $table_moz_cookies_exists = eval{ $tbl_check->fetchrow };
                    if( $@ )
                    {
                        $dbi_error = join( '', "Error checking for the existence of table moz_cookies in SQLite database ${sqldb}: $@" );
                        return( $self->error( $dbi_error ) ) if( $requires_dbi || ( $dbi_write_attempted && !$transaction ) );
                        warn( $dbi_error ) if( $self->_is_warnings_enabled( 'Cookie' ) );
                        last DBI_WRITE;
                    }

                    $rv = eval
                    {
                        $tbl_check->finish;
                    };
                    if( $@ || !$rv )
                    {
                        $dbi_error = join( '', "Error finishing the query to check for the existence of table moz_cookies: ", ( $@ || $tbl_check->errstr ) );
                        return( $self->error( $dbi_error ) ) if( $requires_dbi || ( $dbi_write_attempted && !$transaction ) );
                        warn( $dbi_error ) if( $self->_is_warnings_enabled( 'Cookie' ) );
                        last DBI_WRITE;
                    }
                    undef( $tbl_check );

                    if( $table_moz_cookies_exists )
                    {
                        # Drop the table altogether
                        if( $opts->{overwrite} )
                        {
                            my $drop_sql = q{DROP TABLE moz_cookies};
                            $drop_sth = eval{ $dbh->prepare( $drop_sql ) };
                            if( $@ || !$drop_sth )
                            {
                                $dbi_error = join( '', "Error preparing a query to drop existing table moz_cookies in SQLite database file ${sqldb}: ", ( $@ || $dbh->errstr ), "\nSQL query was ${drop_sql}" );
                                return( $self->error( $dbi_error ) ) if( $requires_dbi || ( $dbi_write_attempted && !$transaction ) );
                                warn( $dbi_error ) if( $self->_is_warnings_enabled( 'Cookie' ) );
                                last DBI_WRITE;
                            }
                            $dbi_write_attempted = 1;
                            $rv = eval{ $drop_sth->execute };
                            if( $@ || !$rv )
                            {
                                $dbi_error = join( '', "Error executing a query to drop existing table moz_cookies in SQLite database file ${sqldb}: ", ( $@ || $drop_sth->errstr ), "\nSQL query was ${drop_sql}" );
                                return( $self->error( $dbi_error ) ) if( $requires_dbi || ( $dbi_write_attempted && !$transaction ) );
                                warn( $dbi_error ) if( $self->_is_warnings_enabled( 'Cookie' ) );
                                last DBI_WRITE;
                            }
                            undef( $drop_sth );
                            $table_moz_cookies_exists = 0;
                        }
                        else
                        {
                            # PRAGMA table_info() returns cid, name, type, notnull, dflt_value, pk
                            my $tbl_info_sql = q{PRAGMA TABLE_INFO(moz_cookies)};
                            $tbl_info_sth = eval{ $dbh->prepare( $tbl_info_sql ) };
                            if( $@ || !$tbl_info_sth )
                            {
                                $dbi_error = join( '', "Error while trying to prepare query to get the existing table 'moz_cookies' information: ", ( $@ || $dbh->errstr ), "\nSQL query is: ${tbl_info_sql}" );
                                return( $self->error( $dbi_error ) ) if( $requires_dbi || ( $dbi_write_attempted && !$transaction ) );
                                warn( $dbi_error ) if( $self->_is_warnings_enabled( 'Cookie' ) );
                                last DBI_WRITE;
                            }
                            $rv = eval{ $tbl_info_sth->execute };
                            if( $@ || !$rv )
                            {
                                $dbi_error = join( '', "Error while trying to execute a query to get the existing table 'moz_cookies' information: ", ( $@ || $tbl_info_sth->errstr ), "\nSQL query is: ${tbl_info_sql}" );
                                return( $self->error( $dbi_error ) ) if( $requires_dbi || ( $dbi_write_attempted && !$transaction ) );
                                warn( $dbi_error ) if( $self->_is_warnings_enabled( 'Cookie' ) );
                                last DBI_WRITE;
                            }
                            my $all = eval{ $tbl_info_sth->fetchall_arrayref({}) };
                            if( $@ || !defined( $all ) )
                            {
                                $dbi_error = join( '', "Error retrieving the existing table 'moz_cookies' information from SQLite mozilla cookies database ${sqldb}: ", ( $@ || $tbl_info_sth->errstr ) );
                                return( $self->error( $dbi_error ) ) if( $requires_dbi || ( $dbi_write_attempted && !$transaction ) );
                                warn( $dbi_error ) if( $self->_is_warnings_enabled( 'Cookie' ) );
                                last DBI_WRITE;
                            }

                            $rv = eval{ $tbl_info_sth->finish };
                            if( $@ || !$rv )
                            {
                                $dbi_error = join( '', "Error finishing the query to retrieve the existing table 'moz_cookies' information from SQLite mozilla cookies database ${sqldb}: ", ( $@ || $tbl_info_sth->errstr ) );
                                return( $self->error( $dbi_error ) ) if( $requires_dbi || ( $dbi_write_attempted && !$transaction ) );
                                warn( $dbi_error ) if( $self->_is_warnings_enabled( 'Cookie' ) );
                                last DBI_WRITE;
                            }
                            undef( $tbl_info_sth );

                            # Check existing table field for missing fields
                            my $fields = {};
                            foreach my $this ( @$all )
                            {
                                $fields->{ $this->{name} } = $this;
                            }
                            my $missing = [];
                            my $bad_datatype = [];
                            foreach my $f ( keys( %$core_fields ) )
                            {
                                if( !CORE::exists( $fields->{ $f } ) )
                                {
                                    push( @$missing, $f );
                                }
                                elsif( $core_fields->{ $f }->{type} ne uc( $fields->{ $f }->{type} ) )
                                {
                                    push( @$bad_datatype, $f );
                                }
                            }
                            if( scalar( @$missing ) || scalar( @$bad_datatype ) )
                            {
                                $dbi_error = join( '', sprintf( "Found an existing SQLite database file ${sqldb} with a table 'moz_cookies', but found %d missing fields (%s) and %d fields with inappropriate data type (%s)", scalar( @$missing ), join( ', ', @$missing ), scalar( @$bad_datatype ), join( ', ', @$bad_datatype ) ) );
                                return( $self->error( $dbi_error ) );
                            }
                        }
                    }
                }

                my $insert_sql;
                # Create the table if it does not exist
                if( !$table_moz_cookies_exists )
                {
                    $create_table_sth = eval{ $dbh->prepare( $create_table_sql ) };
                    if( $@ || !$create_table_sth )
                    {
                        $dbi_error = join( '', "Error preparing a query to create table moz_cookies in SQLite database file ${sqldb}: ", ( $@ || $dbh->errstr ), "\nSQL query was: ${create_table_sql}" );
                        return( $self->error( $dbi_error ) ) if( $requires_dbi || ( $dbi_write_attempted && !$transaction ) );
                        warn( $dbi_error ) if( $self->_is_warnings_enabled( 'Cookie' ) );
                        last DBI_WRITE;
                    }
                    $dbi_write_attempted = 1;
                    $rv = eval{ $create_table_sth->execute };
                    if( $@ || !$rv )
                    {
                        $dbi_error = join( '', "Error executing a query to create table moz_cookies in SQLite database file ${sqldb}: ", ( $@ || $create_table_sth->errstr ), "\nSQL query was: ${create_table_sql}" );
                        return( $self->error( $dbi_error ) ) if( $requires_dbi || ( $dbi_write_attempted && !$transaction ) );
                        warn( $dbi_error ) if( $self->_is_warnings_enabled( 'Cookie' ) );
                        last DBI_WRITE;
                    }

                    $rv = eval{ $create_table_sth->finish };
                    if( $@ || !$rv )
                    {
                        $dbi_error = join( '', "Error finishing the query to create table moz_cookies in SQLite database file ${sqldb}: ", ( $@ || $create_table_sth->errstr ), "\nSQL query was: ${create_table_sql}:" );
                        return( $self->error( $dbi_error ) ) if( $requires_dbi || ( $dbi_write_attempted && !$transaction ) );
                        warn( $dbi_error ) if( $self->_is_warnings_enabled( 'Cookie' ) );
                        last DBI_WRITE;
                    }

                    $insert_sql = $insert_ignore_sql;

                    $insert_sth = eval{ $dbh->prepare( $insert_sql ) };
                    if( $@ || !$insert_sth )
                    {
                        $dbi_error = join( '', "Error preparing the sql query to add/ignore cookies to 'moz_cookies' in SQLite database file ${sqldb}: ", ( $@ || $dbh->errstr ), "\nSQL query was: ${insert_ignore_sql}" );
                        return( $self->error( $dbi_error ) ) if( $requires_dbi || ( $dbi_write_attempted && !$transaction ) );
                        warn( $dbi_error ) if( $self->_is_warnings_enabled( 'Cookie' ) );
                        last DBI_WRITE;
                    }
                }
                # or update the data
                else
                {
                    $can_do_upsert = ( $sql_v >= $req_v ) ? 1 : 0;
                    # if version is greater or equal to 3.24.0 we can do upsert, otherwise we do insert replace
                    if( $can_do_upsert )
                    {
                        $insert_sql = $upsert_sql;
                        $insert_sth = eval{ $dbh->prepare( $insert_sql ) };
                        if( $@ || !$insert_sth )
                        {
                            $dbi_error = join( '', "Error preparing the sql query to add cookies to 'moz_cookies' in SQLite database file ${sqldb}: ", ( $@ || $dbh->errstr ), "\nSQL query was: ${upsert_sql}" );
                            return( $self->error( $dbi_error ) ) if( $requires_dbi || ( $dbi_write_attempted && !$transaction ) );
                            warn( $dbi_error ) if( $self->_is_warnings_enabled( 'Cookie' ) );
                            last DBI_WRITE;
                        }
                    }
                    else
                    {
                        $insert_sql = $insert_replace_sql;
                        $insert_sth = eval{ $dbh->prepare( $insert_sql ) };
                        if( $@ || !$insert_sth )
                        {
                            $dbi_error = join( '', "Error preparing the sql query to add/replace cookies to 'moz_cookies' in SQLite database file ${sqldb}: ", ( $@ || $dbh->errstr ), "\nSQL query was: ${insert_replace_sql}" );
                            return( $self->error( $dbi_error ) ) if( $requires_dbi || ( $dbi_write_attempted && !$transaction ) );
                            warn( $dbi_error ) if( $self->_is_warnings_enabled( 'Cookie' ) );
                            last DBI_WRITE;
                        }
                    }
                }

                # NOTE: call to scan() must be after setting $can_do_upsert
                return( $self->pass_error ) if( !defined( $self->scan( $get_cookies ) ) );

                foreach my $c ( @$cookies )
                {
                    for( my $i = 0; $i < scalar( @$c ); $i++ )
                    {
                        $rv = eval{ $insert_sth->bind_param( $i + 1, $c->[$i]->[0], $c->[$i]->[1] ) };
                        if( $@ || !$rv )
                        {
                            $dbi_error = join( '', "Error binding parameter No. ", ( $i + 1 ), " for field '", $c->[$i]->[2], "': ", ( $@ || $insert_sth->errstr ) );
                            return( $self->error( $dbi_error ) ) if( $requires_dbi || ( $dbi_write_attempted && !$transaction ) );
                            warn( $dbi_error ) if( $self->_is_warnings_enabled( 'Cookie' ) );
                            last DBI_WRITE;
                        }
                    }
                    $dbi_write_attempted = 1;
                    $rv = eval{ $insert_sth->execute };
                    if( $@ || !$rv )
                    {
                        $dbi_error = join( '', "Failed to execute a query to insert cookie '", $c->[0]->[0], "' -> ", ( $@ || $insert_sth->errstr ), "\nQuery was ${insert_sql}" );
                        return( $self->error( $dbi_error ) ) if( $requires_dbi || ( $dbi_write_attempted && !$transaction ) );
                        warn( $dbi_error ) if( $self->_is_warnings_enabled( 'Cookie' ) );
                        last DBI_WRITE;
                    }
                }

                $rv = eval{ $insert_sth->finish };
                if( $@ || !$rv )
                {
                    $dbi_error = join( '', "Error finishing the query insert cookie: ", ( $@ || $insert_sth->errstr ) );
                    return( $self->error( $dbi_error ) ) if( $requires_dbi || ( $dbi_write_attempted && !$transaction ) );
                    warn( $dbi_error ) if( $self->_is_warnings_enabled( 'Cookie' ) );
                    last DBI_WRITE;
                }
                undef( $insert_sth );
                if( $transaction )
                {
                    $rv = eval{ $dbh->commit };
                    return( $self->error( "Unable to commit SQLite transaction for ${sqldb}: ", ( $@ || $dbh->errstr || 'Unknown error' ) ) ) if( $@ || !$rv );
                    $transaction = 0;
                }
            } # End of DBI_WRITE block
            # A fallback must not run until all statements and the connection have
            # been released and any active transaction has been rolled back.
            my $cleanup_error = $cleanup->( $self );
            return( $self->error( join( "\n", grep{ defined( $_ ) && CORE::length( $_ ) } ( $dbi_error, $cleanup_error ) ) ) ) if( CORE::length( $cleanup_error ) );
        } # End of $dbi_ok
    }

    # Use sqlite3 when explicitly selected or when DBI failed without leaving
    # changes that cannot be rolled back.
    if( !$requires_dbi && ( defined( $dbi_error ) || CORE::length( $opts->{sqlite} ) ) )
    {
        my $fallback_context = defined( $dbi_error ) ? "\nPrevious DBI failure: $dbi_error" : '';
        # If the user required specific sqlite3 binary
        if( exists( $opts->{sqlite} ) && defined( $opts->{sqlite} ) && CORE::length( $opts->{sqlite} ) )
        {
            if( !-e( $opts->{sqlite} ) )
            {
                return( $self->error( "sqlite3 binary path provided \"$opts->{sqlite}\" does not exist.", $fallback_context ) );
            }
            elsif( !-x( $opts->{sqlite} ) )
            {
                return( $self->error( "sqlite3 binary path provided \"$opts->{sqlite}\" is not executable by user id $>", $fallback_context ) );
            }
            $sqlite_bin = $opts->{sqlite};
        }
        else
        {
            $self->_load_class( 'File::Which' ) || return( $self->pass_error );
            my $bin = File::Which::which( 'sqlite3' );
            if( !defined( $bin ) )
            {
                return( $self->error( "Unable to find the sqlite3 binary after DBI failed: ", ( $dbi_error // 'Unknown error' ) ) );
            }
            $sqlite_bin = $bin;
        }

        # Discard any rows collected by a failed DBI attempt.
        $cookies = [];
        $can_do_upsert = 0;
        my $fh;
        # Get SQLite version
        # open( $fh, '-|', $sqlite_bin, "SELECT sqlite_version()" ) ||
        open( $fh, '-|', $sqlite_bin, '-batch', '-init', Module::Generic::File->devnull, '--version' ) ||
            return( $self->error( "Failed to execute sqlite3 binary ${sqlite_bin} to get its version number: $!", $fallback_context ) );
        my $sqlite_version = <$fh>;
        close( $fh ) || return( $self->error( "sqlite3 failed to report its version (status $?).", $fallback_context ) );
        # SQLite releases before 3.9.0 could have a fourth version component.
        return( $self->error( "Invalid sqlite3 version output.", $fallback_context ) ) if( !defined( $sqlite_version ) || $sqlite_version !~ /\A([0-9]+(?:\.[0-9]+){2,3})(?:\s|\z)/ );
        my $version_string = $1;
        local $@;
        my $sql_v = eval{ version->parse( $version_string ) };
        return( $self->error( "Invalid sqlite3 version '${version_string}': ", ( $@ || 'Unknown error' ), $fallback_context ) ) if( $@ || !defined( $sql_v ) );

        # Check if table moz_cookies exists, independently of the user's SQLite startup file.
        open( $fh, '-|', $sqlite_bin, '-batch', '-init', Module::Generic::File->devnull, '-noheader', '-list', "${sqldb}", "SELECT name FROM sqlite_master WHERE type IN ('table') AND name IS 'moz_cookies'" ) ||
            return( $self->error( "Failed to execute sqlite3 binary ${sqlite_bin} to check if table moz_cookies exists: $!", $fallback_context ) );
        # chomp( $table_moz_cookies_exists = <$fh> );
        $table_moz_cookies_exists = <$fh>;
        $table_moz_cookies_exists //= '';
        chomp( $table_moz_cookies_exists );
        close( $fh ) || return( $self->error( "sqlite3 failed to check the Mozilla cookie database (status $?).", $fallback_context ) );

        # Prepare and validate the SQL before starting the SQLite writer.
        my $template;
        if( !$table_moz_cookies_exists || $opts->{overwrite} )
        {
            $template = $insert_ignore_sql;
        }
        else
        {
            $can_do_upsert = ( defined( $sql_v ) && $sql_v >= $req_v ) ? 1 : 0;
            # if version is greater or equal to 3.24.0 we can do upsert, otherwise we do insert replace
            if( $can_do_upsert )
            {
                $template = $upsert_sql;
            }
            else
            {
                $template = $insert_replace_sql;
            }
        }
        chomp( $template );
        # This stores the data in $cookies array reference
        # NOTE: call to scan() must be after setting $can_do_upsert
        return( $self->pass_error ) if( !defined( $self->scan( $get_cookies ) ) );
        $template =~ s/\?/%s/g;
        $self->_load_class( 'Encode' ) || return( $self->pass_error );
        my @statements;
        foreach my $row ( @$cookies )
        {
            my @values;
            foreach my $ref ( @$row )
            {
                my( $value, undef, $field ) = @$ref;
                if( !defined( $value ) )
                {
                    push( @values, 'NULL' );
                }
                elsif( $core_fields->{ $field }->{type} eq 'INTEGER' )
                {
                    return( $self->error( "Invalid integer for SQLite field '$field'.", $fallback_context ) ) if( $value !~ /\A-?[0-9]+\z/ );
                    push( @values, $value );
                }
                else
                {
                    # Encode text as a hexadecimal SQL literal, never as shell input.
                    $value = Encode::encode_utf8( $value ) if( utf8::is_utf8( $value ) );
                    push( @values, "CAST(X'" . unpack( 'H*', $value ) . "' AS TEXT)" );
                }
            }
            push( @statements, sprintf( $template, @values ) );
        }

        # Now, write the validated data to the database
        local $SIG{PIPE} = 'IGNORE';
        open( $fh, '|-', $sqlite_bin, '-batch', '-init', Module::Generic::File->devnull, '-bail', "${sqldb}" ) ||
            return( $self->error( "Failed to execute sqlite3 binary ${sqlite_bin} to save all mozilla cookies to database ${sqldb}: $!", $fallback_context ) );
        $fh->autoflush;
        if( $opts->{log_sql} )
        {
            print( $fh ".trace ${log_file}\n" ) ||
                return( $self->error( "Failed to print sqlite command to enable logging to file ${log_file}: $!", $fallback_context ) );
        }
        if( $opts->{rollback} )
        {
            print( $fh "BEGIN TRANSACTION;\n" ) ||
                return( $self->error( "Failed to print sql commands to sqlite3 binary ${sqlite_bin} to save all mozilla cookies to database ${sqldb}: $!", $fallback_context ) );
        }
        if( $table_moz_cookies_exists && $opts->{overwrite} )
        {
            print( $fh "DROP TABLE IF EXISTS moz_cookies;\n" ) ||
                return( $self->error( "Failed to print sql commands to sqlite3 binary ${sqlite_bin} to save all mozilla cookies to database ${sqldb}: $!", $fallback_context ) );
            $table_moz_cookies_exists = 0;
        }

        if( !$table_moz_cookies_exists )
        {
            chomp( $create_table_sql );
            print( $fh "${create_table_sql};\n" ) ||
                return( $self->error( "Failed to print sql commands to create moz_cookies in database ${sqldb}: $!", $fallback_context ) );
        }
        foreach my $sql ( @statements )
        {
            print( $fh "${sql};\n" ) || do
            {
                my $err = $!;
                if( $opts->{rollback} )
                {
                    print( $fh "ROLLBACK TRANSACTION;\n" );
                }
                return( $self->error( "Failed to print sql commands to sqlite3 binary ${sqlite_bin} to save all mozilla cookies to database ${sqldb}: ${err}", $fallback_context ) );
            };
        }

        if( $opts->{rollback} )
        {
            print( $fh "END TRANSACTION;\n" ) ||
                return( $self->error( "Failed to print sql commands to sqlite3 binary ${sqlite_bin} to save all mozilla cookies to database ${sqldb}: $!", $fallback_context ) );
        }
        close( $fh ) || return( $self->error( "sqlite3 failed to save the Mozilla cookie database (status $?).", $fallback_context ) );
    }

    if( $opts->{log_sql} && 
        defined( $log_file ) &&
        $log_file->opened )
    {
        $log_file->close || return( $self->pass_error( $log_file->error ) );
    }
    return( $self );
}

sub save_as_netscape
{
    my $self = shift( @_ );
    my $opts = $self->_get_args_as_hash( @_ );
    return( $self->error( "This cookie jar format does not support encryption." ) ) if( $opts->{encrypt} // $self->encrypt );
    $opts->{file} //= '';
    $opts->{skip_discard} //= 0;
    $opts->{skip_expired} //= 0;
    return( $self->error( "No file to write cookies was specified." ) ) if( !$opts->{file} );
    # A Netscape record occupies one line with tab-separated fields.
    foreach my $c ( @{$self->_cookies} )
    {
        foreach my $field ( qw( domain path name value ) )
        {
            return( $self->error( "Cookie field '$field' cannot be safely represented in a Netscape cookie file." ) ) if( $c->$field->defined && $c->$field =~ /[\x00-\x1f\x7f]/ );
        }
    }
    my $f = $self->new_file( $opts->{file} ) || return( $self->pass_error );
    my $io = $f->open( '>', { binmode => 'utf-8' }) || 
        return( $self->error( "Unable to write cookies to file \"$opts->{file}\": ", $f->error ) );
    $io->print( "# Netscape HTTP Cookie File:\n" );
    my $now = DateTime::Lite->now;
    $self->scan(sub
    {
        my $c = shift( @_ );
        return(1) if( $c->discard && $opts->{skip_discard} );
        return(1) if( $c->expires && $c->expires < $now && $opts->{skip_expired} );
        my @temp = ( $c->host_only ? $c->domain->scalar : '.' . $c->domain->scalar );
        push( @temp, $c->host_only ? 'FALSE' : 'TRUE' );
        push( @temp, $c->path );
        push( @temp, $c->secure ? 'TRUE' : 'FALSE' );
        push( @temp, $c->expires->epoch );
        push( @temp, $c->name );
        push( @temp, $c->value );
        $io->print( join( "\t", @temp ), "\n" );
    });
    $io->close;
    return( $self );
}

# For backward compatibility with HTTP::Cookies
sub scan { return( shift->do( @_ ) ); }

# NOTE: the secret key to be used to decrypt or encrypt the cookie jar file
sub secret { return( shift->_set_get_scalar( 'secret', @_ ) ); }

sub set
{
    my $self = shift( @_ );
    my $c    = shift( @_ );
    my $opts = $self->_get_args_as_hash( @_ );
    return( $self->error( "No cookie name was provided to set." ) ) if( !$c->name->length );
    return( $self->error( "Cookie value should be an object." ) ) if( !Scalar::Util::blessed( $c ) );
    return( $self->error( "Cookie object does not have any as_string method." ) ) if( !$c->can( 'as_string' ) );
    my $value = $c->as_string;
    return( $self->pass_error( $c->error ) ) if( !defined( $value ) );
    $opts->{response} //= '';
    my $r = $self->request;
    if( $r )
    {
        $r->err_headers_out->add( 'Set-Cookie', $value );
    }
    elsif( $opts->{response} && $self->_is_object( $opts->{response} ) && $opts->{response}->can( 'header' ) )
    {
        $opts->{response}->header( 'Set-Cookie' => $value );
    }
    else
    {
        return( "Set-Cookie: " . $value );
    }
    return( $self );
}

# NOTE: cookie jar file type, e.g.: json, lwp or netscape
sub type { return( shift->_set_get_scalar( 'type', @_ ) ); }

# This is used to autosave cookie jar when called before global destruction phase in END.
sub _autosave
{
    my $self = shift( @_ );
    return if( $self->{_autosaved} || !$self->{_autosave_ready} || !defined( $self->{_autosave_pid} ) || $self->{_autosave_pid} != $$ );
    my $file = $self->file;
    if( $self->autosave && $file )
    {
        my $encrypt = $self->encrypt;
        my $type = $self->type;
        my $type2sub =
        {
            json     => \&save,
            lwp      => \&save_as_lwp,
            mozilla  => \&save_as_mozilla,
            netscape => \&save_as_netscape,
        };
        if( !CORE::exists( $type2sub->{ $type } ) )
        {
            warn( "Unknown cookie jar type '$type'. This can be either json, lwp or netscape\n" ) if( $self->_warnings_is_enabled );
            return;
        }

        my $unloader = $type2sub->{ $type };
        my $saved;
        if( $encrypt )
        {
            return( $self->error( "Encryption is supported only for JSON and LWP cookie jars." ) ) if( $type !~ /\A(?:json|lwp)\z/ );
            $saved = $unloader->( $self, $file,
                encrypt => 1,
                algo => $self->algo,
                key  => $self->secret,
            );
        }
        else
        {
            $saved = $unloader->( $self, $file );
        }
        if( !$saved )
        {
            warn( $self->error, "\n" ) if( $self->_warnings_is_enabled );
            return;
        }
        # Mark it as saved to prevent DESTROY from saving it again.
        $self->{_autosaved} = 1;
    }
    return( $self );
}

sub _cookies { return( shift->_set_get_array_as_object( '_cookies', @_ ) ); }

# The same authenticated encryption format is used for cookies and cookie jars.
sub _crypt_data
{
    my( $self, $operation, $data, $opts, $format ) = @_;
    my $key = $opts->{key} // $self->secret;
    my $algo = $opts->{algo} || $self->algo || 'AES';
    $self->_load_class( 'Cookie::Crypto' ) || return( $self->pass_error );
    my $result = $operation eq 'seal'
        ? Cookie::Crypto->seal( $data, $key, $algo, "jar:$format" )
        : Cookie::Crypto->unseal( $data, $key, $algo, "jar:$format" );
    return( $self->pass_error( Cookie::Crypto->error ) ) if( !defined( $result ) );
    return( $result );
}

# RFC 6265 section 5.1.4 defines the default path without URI decoding.
sub _default_path
{
    my( $self, $path ) = @_;
    return( '/' ) if( !defined( $path ) || $path !~ m,\A/, );
    my $last = rindex( $path, '/' );
    return( $last > 0 ? substr( $path, 0, $last ) : '/' );
}

sub _domain_match
{
    my $self   = shift( @_ );
    my $host   = lc( shift( @_ ) // '' );
    my $domain = lc( shift( @_ ) // '' );
    return(0) if( !CORE::length( $host ) || !CORE::length( $domain ) );
    return(1) if( $host eq $domain );
    return(0) if( $self->_is_ip( $host ) );
    return(1) if( $host =~ /\.\Q$domain\E\z/ );
    return(0);
}

sub _index { return( shift->_set_get_hash_as_mix_object( '_index', @_ ) ); }

# For cookies file encryption
sub _initialisation_vector { return( shift->_set_get_scalar_as_object( '_initialisation_vector', @_ ) ); }

# RFC 6265 path matching compares literal octets and requires a path boundary.
sub _path_match
{
    my( $self, $path, $cookie_path ) = @_;
    $cookie_path = '/' if( !CORE::length( $cookie_path ) );
    return(1) if( $path eq $cookie_path );
    return(0) if( CORE::index( $path, $cookie_path ) != 0 );
    return( substr( $cookie_path, -1 ) eq '/' || substr( $path, CORE::length( $cookie_path ), 1 ) eq '/' ? 1 : 0 );
}

# Publish a complete snapshot from a private file on the same filesystem.
sub _save_atomic
{
    my( $self, $file, $data ) = @_;
    my @st = lstat( "$file" );
    return( $self->error( "Cookie jar target is not a regular file." ) ) if( @st && !S_ISREG( $st[2] ) );
    my $tmp = $self->new_tempfile( dir => $file->parent ) || return( $self->pass_error );
    sysopen( my $fh, "$tmp", O_WRONLY | O_CREAT | O_EXCL, 0600 ) || return( $self->error( "Unable to create cookie jar temporary file: $!" ) );
    $tmp->auto_remove(1);
    if( !binmode( $fh, ':raw' ) || !print( $fh $data ) )
    {
        my $err = $!;
        close( $fh );
        return( $self->error( "Unable to write cookie jar: $err" ) );
    }
    close( $fh ) || return( $self->error( "Unable to close cookie jar: $!" ) );
    CORE::rename( "$tmp", "$file" ) || return( $self->error( "Unable to replace cookie jar: $!" ) );
    $tmp->auto_remove(0);
    return( $self );
}

sub DESTROY
{
    my $self = shift( @_ );
    # <https://perldoc.perl.org/perlobj#Destructors>
    local( $., $@, $!, $^E, $? );
    # Remove the entry, so the registry does not grow indefinitely especially under mod_perl.
    CORE::delete( $LIVE_JARS->{ Scalar::Util::refaddr( $self ) } ) if( $LIVE_JARS );
    return if( Module::Generic::_in_global_destruction() );
    $self->_autosave;
};

# NOTE: END
END
{
    # Save live jars before global destruction, without keeping them alive in the registry.
    foreach my $jar ( values( %$LIVE_JARS ) )
    {
        next unless( defined( $jar ) );
        $jar->_autosave;
    }
}

1;
# NOTE: POD
__END__

=encoding utf8

=head1 NAME

Cookie::Jar - Cookie Jar Class for Server & Client

=head1 SYNOPSIS

    use Cookie::Jar;
    my $jar = Cookie::Jar->new( request => $r ) ||
        die( "An error occurred while trying to get the cookie jar:", Cookie::Jar->error );
    # set the default host
    $jar->host( 'www.example.com' );
    $jar->fetch;
    # or using a HTTP::Request object
    # Retrieve cookies from Cookie header sent from client
    $jar->fetch( request => $http_request );
    if( $jar->exists( 'my-cookie' ) )
    {
        # do something
    }
    # get the cookie
    my $sid = $jar->get( 'my-cookie' );
    # get all cookies
    my @all = $jar->get( 'my-cookie', 'example.com', '/' );
    # set a new Set-Cookie header
    $jar->set( 'my-cookie' => $cookie_object );
    # Remove cookie from jar
    $jar->delete( 'my-cookie' );
    # or using the object itself:
    $jar->delete( $cookie_object );

    # Create and add cookie to jar
    $jar->add(
        name => 'session',
        value => 'lang=en-GB',
        path => '/',
        secure => 1,
        same_site => 'Lax',
    ) || die( $jar->error );
    # or add an existing cookie
    $jar->add( $some_cookie_object );

    my $c = $jar->make({
        name => 'my-cookie',
        domain => 'example.com',
        value => 'sid1234567',
        path => '/',
        expires => '+10D',
        # or alternatively
        maxage => 864000
        # to make it exclusively accessible by regular http request and not ajax
        http_only => 1,
        # should it be used under ssl only?
        secure => 1,
    });

    # Add the Set-Cookie headers
    $jar->add_response_header;
    # Alternatively, using a HTTP::Response object or equivalent
    $jar->add_response_header( $http_response );
    $jar->delete( 'some_cookie' );
    $jar->do(sub
    {
        # cookie object is available as $_ or as first argument in @_
    });

    # For client side
    # Takes a HTTP::Response object or equivalent
    # Extract cookies from Set-Cookie headers received from server
    $jar->extract( $http_response );
    # get by domain; by default sort it
    my $all = $jar->get_by_domain( 'example.com' );
    # Reverse sort
    $all = $jar->get_by_domain( 'example.com', sort => 0 );

    # Save cookies repository as json
    $jar->save( '/some/where/mycookies.json' ) || die( $jar->error );
    # Load cookies into jar
    $jar->load( '/some/where/mycookies.json' ) || die( $jar->error );

    # Save encrypted
    $jar->save( '/some/where/mycookies.json',
    {
        encrypt => 1,
        key => $key,
        algo => 'AES',
    }) || die( $jar->error );
    # Load cookies from encrypted file
    $jar->load( '/some/where/mycookies.json',
    {
        decrypt => 1,
        key => $key,
        algo => 'AES'
    }) || die( $jar->error );

    # Merge repository
    $jar->merge( $jar2 ) || die( $jar->error );

    # For autosave
    my $jar = Cookie::Jar->new(
        file => '/some/where/cookies.json',
        # True by default
        autosave => 1,
        encrypt => 1,
        secret => $key,
        algo => 'AES',
    ) || die( Cookie::Jar->error );

    say "There are ", $jar->length, " cookies in the repository.";

    # Take a string from a Set-Cookie header and get a Cookie object
    my $c = $jar->extract_one( $cookie_string );

=head1 VERSION

    v0.5.1

=head1 DESCRIPTION

This is a module to handle L<cookies|Cookie>, according to the latest standard as set by L<rfc6265|https://datatracker.ietf.org/doc/html/rfc6265>, both by the http server and the client. Most modules out there are either antiquated, i.e. they do not support latest cookie L<rfc6265|https://datatracker.ietf.org/doc/html/rfc6265>, or they focus only on http client side.

For example, Apache2::Cookie does not work well in decoding cookies, and L<Cookie::Baker> C<Set-Cookie> timestamp format is wrong. They use Mon-09-Jan 2020 12:17:30 GMT where it should be, as per rfc 6265 Mon, 09 Jan 2020 12:17:30 GMT

Also L<APR::Request::Cookie> and L<Apache2::Cookie> which is a wrapper around L<APR::Request::Cookie> return a cookie object that returns the value of the cookie upon stringification instead of the full C<Set-Cookie> parameters. Clearly they designed it with a bias leaned toward collecting cookies from the browser.

This module supports modperl and uses a L<Apache2::RequestRec> if provided, or can use package objects that implement similar interface as L<HTTP::Request> and L<HTTP::Response>, or if none of those above are available or provided, this module returns its results as a string.

This module is also compatible with L<LWP::UserAgent>, so you can use like this:

    use LWP::UserAgent;
    use Cookie::Jar;

    my $ua = LWP::UserAgent->new(
        cookie_jar => Cookie::Jar->new
    );

It is also compatible with L<HTTP::Promise>, such as:

    use HTTP::Promise;
    my $ua = HTTP::Promise->new( cookie_jar => Cookie::Jar->new );

This module does not die upon error, but instead sets an L<error|Module::Generic/error> and returns C<undef> in scalar context or an empty list in list context, so you should always check the return value of a method.

=head1 METHODS

=head2 new

This instantiates a new package object and accepts the following options:

=over 4

=item * C<request>

This is an optional parameter to provide a L<Apache2::RequestRec> object. When provided, it will be used in various methods to get or set cookies from or onto http headers.

    package MyApacheHandler;
    use Apache2::Request ();
    use Cookie::Jar;

    sub handler : method
    {
        my( $class, $r ) = @_;
        my $jar = Cookie::Jar->new( $r );
        # Load cookies;
        $jar->fetch;
        $r->log_error( "$class: Found ", $jar->repo->length, " cookies." );
        $jar->add(
            name => 'session',
            value => 'lang=en-GB',
            path => '/',
            secure => 1,
            same_site => 'Lax',
        );
        # Will use Apache2::RequestRec object to set the Set-Cookie headers
        $jar->add_response_header || do
        {
            $r->log_reason( "Unable to add Set-Cookie to response header: ", $jar->error );
            return( Apache2::Const::HTTP_INTERNAL_SERVER_ERROR );
        };
        # Do some more computing
        return( Apache2::Const::OK );
    }

=item * C<debug>

Optional. If set with a positive integer, this will activate verbose debugging message

=back

=head2 add

Provided with an hash or hash reference of cookie parameters (see L<Cookie>) and this will create a new L<cookie|Cookie> and add it to the cookie repository.

Alternatively, you can also provide directly an existing L<cookie object|Cookie>. When passing a Set-Cookie string, only the value is URI-decoded; the name is kept literally.

    my $c = $jar->add( $cookie_object ) || die( $jar->error );

=head2 add_cookie_header

This is an alias for L</add_request_header> for backward compatibility with L<HTTP::Cookies>

=head2 add_request_header

Provided with a request object, such as, but not limited to L<HTTP::Request> and this will add all relevant cookies in the repository into the C<Cookie> C<HTTP> request header. The object method needs to have the C<header> method in order to get, or set the C<Cookie> or C<Set-Cookie> headers and the C<uri> method.

As long as the object provided supports the C<uri> and C<header> method, you can provide any class of object you want.

Please refer to the L<rfc6265|https://datatracker.ietf.org/doc/html/rfc6265> for more information on the applicable rule when adding cookies to the outgoing request header.

Basically, it will add, for a given domain, first all cookies whose path is longest and at path equivalent, the cookie creation date is used, with the earliest first. Cookies which have expired are not sent, and there can be cookies bearing the same name for the same domain in different paths. Paths are matched literally, without URI decoding, at a path-segment boundary as specified by RFC 6265. For example, C</admin> matches C</admin/users> but not C</administrator>.

=head2 add_response_header

    # Adding cookie to the repository
    $jar->add(
        name => 'session',
        value => 'lang=en-GB',
        path => '/',
        secure => 1,
        same_site => 'Lax',
    ) || die( $jar->error );
    # then placing it onto the response header
    $jar->add_response_header;

This is the alter ego to L</add_request_header>, in that it performs the equivalent function, but for the server side.

You can optionally provide, as unique argument, an object, such as but not limited to, L<HTTP::Response>, as long as that class supports the C<header> method

Alternatively, if an L<Apache object|Apache2::RequestRec> has been set upon object instantiation or later using the L</request> method, then it will be used to set the outgoing C<Set-Cookie> headers (there is one for every cookie sent).

If no response, nor Apache2 object were set, then this will simply return a list of C<Set-Cookie> in list context, or a string of possibly multiline C<Set-Cookie> headers, or an empty string if there is no cookie found to be sent.

Be careful not to do the following:

    # get cookies sent by the HTTP client
    $jar->fetch || die( $jar->error );
    # set the response headers with the cookies from our repository
    $jar->add_response_header;

Why? Well, because L</fetch> retrieves the cookies sent by the HTTP client and store them into the repository. However, cookies sent by the HTTP client only contain the cookie name and value, such as:

    GET /my/path/ HTTP/1.1
    Host: www.example.org
    Cookie: session_token=eyJleHAiOjE2MzYwNzEwMzksImFsZyI6IkhTMjU2In0.eyJqdGkiOiJkMDg2Zjk0OS1mYWJmLTRiMzgtOTE1ZC1hMDJkNzM0Y2ZmNzAiLCJmaXJzdF9uYW1lIjoiSm9obiIsImlhdCI6MTYzNTk4NDYzOSwiYXpwIjoiNGQ0YWFiYWQtYmJiMy00ODgwLThlM2ItNTA0OWMwZTczNjBlIiwiaXNzIjoiaHR0cHM6Ly9hcGkuZXhhbXBsZS5jb20iLCJlbWFpbCI6ImpvaG4uZG9lQGV4YW1wbGUuY29tIiwibGFzdF9uYW1lIjoiRG9lIiwic3ViIjoiYXV0aHxlNzg5OTgyMi0wYzlkLTQyODctYjc4Ni02NTE3MjkyYTVlODIiLCJjbGllbnRfaWQiOiJiZTI3N2VkYi01MDgzLTRjMWEtYTM4MC03Y2ZhMTc5YzA2ZWQiLCJleHAiOjE2MzYwNzEwMzksImF1ZCI6IjRkNGFhYmFkLWJiYjMtNDg4MC04ZTNiLTUwNDljMGU3MzYwZSJ9.VSiSkGIh41xXIVKn9B6qGjfzcLlnJAZ9jGOPVgXASp0; csrf_token=9849724969dbcffd48c074b894c8fbda14610dc0ae62fac0f78b2aa091216e0b.1635825594; site_prefs=lang%3Den-GB

As you can see, 3 cookies were sent: C<session_token>, C<csrf_token> and C<site_prefs>

So, when L</fetch> creates an object for each one and store them, those cookies have no C<path> value and no other attribute, and when L</add_response_header> is then called, it stringifies the cookies and create a C<Set-Cookie> header for each one, but only with their value and no other attribute.

The HTTP client, when receiving those cookies will derive the  missing cookie path to be C</my/path>, i.e. the current URI path, and will create a duplicate cookie from the previously stored cookie with the same name for that host, but that had the path set to C</>

So you can create a repository and use it to store the cookies sent by the HTTP client using L</fetch>, but in preparation of the server response, either use a separate repository with, for example, C<< my $jar_out = Cookie::Jar->new >> or use L</set> which will not add the cookie to the repository, but rather only set the C<Set-Cookie> header for that cookie.

    # Add Set-Cookie header for that cookie, but do not add cookie to repository
    $jar->set( $cookie_object );

=head2 algo

String. Sets or gets the algorithm to use when loading or saving the cookie jar.

=head2 autosave

Boolean. Sets or gets the boolean value for automatically saving the cookie jar to the given file specified with L</file>

The cookie jar is saved upon object destruction, or, if it still exists, when the program exits, in an C<END> block, before the Perl global destruction. This ensures that all the cookie objects are still intact when they are saved. Only the process that created the jar performs autosave; a forked child may explicitly save its own jar but will not automatically overwrite the parent's jar.

If the cookie jar file could not be loaded upon instantiation, such as when the decryption key was wrong, the cookie jar will B<not> be automatically saved, to avoid overwriting the existing file with an empty cookie jar.

=head2 delete

Given a cookie name, an optional host and optional path or a L<Cookie> object, and this will remove it from the cookie repository.

It returns an L<array object|Module::Generic::Array> upon success, or L<perlfunc/undef> and sets an L<error|Module::Generic/error>. Note that the array object may be empty.

However, this will NOT remove it from the web browser by sending a Set-Cookie header. For that, you might want to look at the L<Cookie/elapse> method.

It returns an L<array object|Module::Generic::Array> of cookie objects removed.

    my $arr = $jar->delete( 'my-cookie' );
    # alternatively
    my $arr = $jar->delete( 'my-cookie' => 'www.example.org' );
    # or
    my $arr = $jar->delete( $my_cookie_object );
    printf( "%d cookie(s) removed.\n", $arr->length );
    print( "Cookie value removed was: ", $arr->first->value, "\n" );

If you are interested in telling the HTTP client to remove all your cookies, you can set the C<Clear-Site-Data> header:

    Clear-Site-Data: "cookies"

You can instruct the HTTP client to remove other data like local storage:

    Clear-Site-Data: "cookies", "cache", "storage", "executionContexts"

Although this is widely supported, there is no guarantee the HTTP client will actually comply with this request.

See L<Mozilla documentation|https://developer.mozilla.org/en-US/docs/Web/HTTP/Headers/Clear-Site-Data> for more information.

=head2 do

Provided with an anonymous code or reference to a subroutine, and this will call that code for every cookie in the repository, passing it the cookie object as the sole argument. Also, that cookie object is accessible using C<$_>.

If the code return C<undef>, it will end the loop, and if the code returns true, this will have the current cookie object added to an L<array object|Module::Generic::Array> returned upon completion of the loop.

    my $found = $jar->do(sub
    {
        # Part of the path
        if( index( $path, $_->path ) == 0 )
        {
            return(1);
        }
        return(0);
    });
    print( "Found cookies: ", $found->map(sub{$_->name})->join( ',' ), "\n" );

=head2 encrypt

Boolean. Sets or gets the boolean value for whether to encrypt or not the cookie jar when saving it, or whether to decrypt it when loading cookies from it.

This defaults to false. Encryption is supported for JSON and LWP jars. The option is honoured when automatically loading and saving the jar. Earlier encrypted files cannot be loaded with the new authenticated format. See L</save>.

=head2 exists

Given a cookie name, this will check if it exists.

It returns 1 if it does, or 0 if it does not.

=head2 extract

Provided with a response object, such as, but not limited to L<HTTP::Response>, and this will retrieve any cookie sent from the remote server, parse them and add their respective to the repository.

As per the L<rfc6265, section 5.3.11 specifications|https://datatracker.ietf.org/doc/html/rfc6265#section-5.3> if there are duplicate cookies for the same domain and path, only the last one will be retained.

If the cookie received does not contain any C<Domain> specification, it is restricted to the exact request host, in accordance with RFC 6265. Explicit domain attributes are checked against the request host and the public suffix list provided by L<Cookie::Domain>.

Names are kept literally and only values are URI-decoded. A valid C<Max-Age> takes precedence over C<Expires>. An expired replacement removes the matching stored cookie without retaining the expired value. Missing or invalid paths default to the directory of the request path, as specified by RFC 6265.

=head2 extract_cookies

This is an alias for L</extract> for backward compatibility with L<HTTP::Cookies>

=head2 extract_one

This method takes a cookie string, which can be found in the C<Set-Cookie> header, parse it, and returns a L<Cookie> object if successful, or sets an L<error|Module::Generic/error> and return C<undef> or an empty list depending on the context.

It also takes an hash or hash reference of options.

The name is kept literally and only the value is URI-decoded. A valid C<Max-Age> takes precedence over C<Expires>.

The following options are supported:

=over 4

=item * C<host>

If provided, it is used to validate an explicit domain attribute, or to set the exact host as the cookie domain when the attribute is omitted.

=item * C<path>

If provided, it is used to derive the default cookie path when the Set-Cookie path is missing or invalid.

=item * C<port>

If provided, it will be used to set the cookie object C<port> property.

=back

=head2 fetch

This method does the equivalent of L</extract>, but for the server.

It retrieves all possible cookies from the HTTP request received from the web browser.

It takes an optional hash or hash reference of parameters, such as C<host>. If it is not provided, the value set with L</host> is used instead.

If the parameter C<request> containing an HTTP request object, such as, but not limited to L<HTTP::Request>, is provided, it will use it to get the C<Cookie> header value. The object method needs to have the C<header> method in order to get, or set the C<Cookie> or C<Set-Cookie> headers.

Alternatively, if a value for L</request> has been set, it will use it to get the C<Cookie> header value from Apache modperl.

You can also provide the C<Cookie> string to parse by providing the C<string> option to this method.

    $jar->fetch( string => q{foo=bar; site_prefs=lang%3Den-GB} ) ||
        die( $jar->error );

Ultimately, if none of those are available, it will use the environment variable C<HTTP_COOKIE>

If the option C<store> is true (by default it is true), this method will add the fetched cookies to the L<repository|/repo>.

It returns an hash reference of cookie key => L<cookie object|Cookie>

A cookie key is made of the host (possibly empty), the path and the cookie name separated by C<;>

    # Cookies added to the repository
    $jar->fetch || die( $jar->error );
    # Cookies returned, but NOT added to the repository
    my $cookies = $jar->fetch || die( $jar->error );

=head2 file

Sets or gets the file path to the cookie jar file.

If provided upon instantiation, and if the file exists on the filesystem and is not empty, C<Cookie::Jar> will load all the cookies from it.

If L</autosave> is set to a true, C<Cookie::Jar> will automatically save all cookies to the specified cookie jar file, possibly encrypting it if L</algo> and L</secret> are set.

=head2 get

Given a cookie name, an optional host and an optional path, this will retrieve its corresponding L<cookie object|Cookie> and return it.

If a path is supplied, matching uses literal path-segment boundaries. If not found, it will try to return a value with just the cookie name.

If nothing is found, this will return and empty list in list context or C<undef> in scalar context.

You can C<get> multiple cookie object and this method will return a list in list context and the first cookie object found in scalar context.

    # Wrong, an undefined returned value here only means there is no such cookie
    my $c = $jar->get( 'my-cookie' );
    die( $jar->error ) if( !defined( $c ) );
    # Correct
    my $c = $jar->get( 'my-cookie' ) || die( "No cookie my-cookie found\n" );
    # Possibly get multiple cookie object for the same name
    my @cookies = $jar->get( 'my_same_name' ) || die( "No cookies my_same_name found\n" );
    # or
    my @cookies = $jar->get( 'my_same_name' => 'www.example.org', '/private' ) || die( "No cookies my_same_name found\n" );

=head2 get_by_domain

Provided with a host and an optional hash or hash reference of parameters, and this returns an L<array object|Module::Generic::Array> of L<cookie objects|Cookie> matching the domain specified.

If a C<sort> parameter has been provided and its value is true, this will sort the cookies by path alphabetically. If the sort value exists, but is false, this will sort the cookies by path but in a reverse alphabetical order.

By default, the cookies are sorted. Set C<with_subdomain> to true to include applicable parent-domain cookies. Host-only cookies are always restricted to their exact host.

=head2 host

Sets or gets the default host. This is especially useful for cookies repository used on the server side.

=head2 iv

Sets or gets the legacy initialisation vector property. This property is retained for API compatibility but is no longer used for encryption or decryption. Each encryption generates a fresh random IV, which is stored in the authenticated envelope.

=head2 key

Provided with a cookie name and an optional host and this returns a key used to add an entry in the hash repository.

If no host is provided, the key is just the cookie, otherwise the resulting key is the cookie name and host separated just by C<;>

You should not need to use this method as it is used internally only.

=head2 length

Read-only. Returns the size of the Cookie repository as a L<number object|Module::Generic::Number>

=head2 load

    $jar->load( '/home/joe/cookies.json' ) || die( $jar->error );

    # or loading cookies from encrypted file
    $jar->load( '/home/joe/cookies_encrypted.json',
    {
        decrypt => 1,
        key => $key,
        algo => 'AES'
    }) || die( $jar->error );

Give a json cookie file, and an hash or hash reference of options, and this will load its data into the repository. If there are duplicates (same cookie name and host), the latest one added takes precedence, as per the rfc6265 specifications.

Supported options are:

=over 4

=item * C<algo> string

Algorithm to use to decrypt the cookie file.

It can be any of L<AES|Crypt::Cipher::AES>, L<Anubis|Crypt::Cipher::Anubis>, L<Blowfish|Crypt::Cipher::Blowfish>, L<CAST5|Crypt::Cipher::CAST5>, L<Camellia|Crypt::Cipher::Camellia>, L<DES|Crypt::Cipher::DES>, L<DES_EDE|Crypt::Cipher::DES_EDE>, L<KASUMI|Crypt::Cipher::KASUMI>, L<Khazad|Crypt::Cipher::Khazad>, L<MULTI2|Crypt::Cipher::MULTI2>, L<Noekeon|Crypt::Cipher::Noekeon>, L<RC2|Crypt::Cipher::RC2>, L<RC5|Crypt::Cipher::RC5>, L<RC6|Crypt::Cipher::RC6>, L<SAFERP|Crypt::Cipher::SAFERP>, L<SAFER_K128|Crypt::Cipher::SAFER_K128>, L<SAFER_K64|Crypt::Cipher::SAFER_K64>, L<SAFER_SK128|Crypt::Cipher::SAFER_SK128>, L<SAFER_SK64|Crypt::Cipher::SAFER_SK64>, L<SEED|Crypt::Cipher::SEED>, L<Skipjack|Crypt::Cipher::Skipjack>, L<Twofish|Crypt::Cipher::Twofish>, L<XTEA|Crypt::Cipher::XTEA>, L<IDEA|Crypt::Cipher::IDEA>, L<Serpent|Crypt::Cipher::Serpent> or simply any <NAME> for which there exists Crypt::Cipher::<NAME>

=item * C<decrypt> boolean

Must be set to true to enable decryption.

=item * C<iv> string

Retained for API compatibility. The authenticated encryption envelope contains its own IV. See L</save>.

=item * C<key> string

Set the encryption key used to decrypt the cookies file.

The key must be the same one used to encrypt the file. See L</save>

=back

L</load> returns the current object upon success and C<undef> and sets an L<error|Module::Generic/error> upon error.

=head2 load_as_lwp

    $jar->load_as_lwp( '/home/joe/cookies_lwp.txt' ) ||
        die( "Unable to load cookies from file: ", $jar->error );

    # or loading an encrypted file
    $jar->load_as_lwp( '/home/joe/cookies_encrypted_lwp.txt',
    {
        decrypt => 1,
        key => $key,
        algo => 'AES',
    }) || die( $jar->error );

Given a file path to an LWP-style cookie file (see below a snapshot of what it looks like), and an hash or hash reference of options, and this method will read the cookies from the file and add them to our repository, possibly overwriting previous cookies with the same name and domain name.

The supported options are the same as for L</load>

LWP-style cookie files are ancient, and barely used anymore, but no matter; if you need to load cookies from such file, it looks like this:

    #LWP-Cookies-1.0
    Set-Cookie3: cookie1=value1; domain=example.com; path=; path_spec; secure; version=2
    Set-Cookie3: cookie2=value2; domain=api.example.com; path=; path_spec; secure; version=2
    Set-Cookie3: cookie3=value3; domain=img.example.com; path=; path_spec; secure; version=2

It returns the current object upon success, or C<undef> and sets an L<error|Module::Generic/error> upon error.

=head2 load_as_mozilla

    $jar->load_as_mozilla( '/home/joe/cookies.sqlite' ) ||
        die( "Unable to load cookies from mozilla cookies.sqlite file: ", $jar->error );

Given a file path to a mozilla SQLite database file, and an hash or hash reference of options, and this method will attempt to read the cookies from the SQLite database file and add them to our repository, possibly overwriting previous cookies with the same name and domain name.

To read the SQLite database file, this will try first to load L<DBI> and L<DBD::SQLite> and use them if they are available, otherwise it will resort to using the C<sqlite3> binary if it can find it, using L<File::Which/which>

If none of those 2 methods succeeded, it will return C<undef> with an L<error|Module::Generic/error>

Note that contrary to other loading method, this method does not support encryption.

It returns the current object upon success, or C<undef> and sets an L<error|Module::Generic/error> upon error.

Supported options are:

=over 4

=item * C<use_dbi>

Boolean. If true, this will require the use of L<DBI> and L<DBD::SQLite> and if it cannot load them, it will return an error without trying to alternatively use the C<sqlite3> binary. Default to false. A true C<use_dbi> and a non-empty C<sqlite> option are mutually exclusive.

=item * C<sqlite>

String. The file path to a C<sqlite3> binary. If the file path does not exist, or is lacking sufficient permission, this will return an error.

If it is not provided, and using L<DBI> and L<DBD::SQLite> failed, it will try to find the C<sqlite3> using L<File::Which/which>

=back

=head2 load_as_netscape

    $jar->save_as_netscape( '/home/joe/cookies_netscape.txt' ) ||
        die( "Unable to save cookies file: ", $jar->error );

    # or saving as an encrypted file
    $jar->save_as_netscape( '/home/joe/cookies_encrypted_netscape.txt',
    {
        encrypt => 1,
        key => $key,
        algo => 'AES',
    }) || die( $jar->error );

Given a file path to a Netscape-style cookie file, and this method will read cookies from the file and add them to our repository, possibly overwriting previous cookies with the same name and domain name.

It returns the current object upon success, or C<undef> and sets an L<error|Module::Generic/error> upon error.

=head2 make

Provided with some parameters and this will instantiate a new L<Cookie> object with those parameters and return the new object.

This does not add the newly created cookie object to the cookies repository.

For a list of supported parameters, refer to the L<Cookie documentation|Cookie>

    # Make an encrypted cookie
    use Bytes::Random::Secure ();
    my $c = $jar->make(
        name      => 'session',
        value     => $secret_value,
        path      => '/',
        secure    => 1,
        http_only => 1,
        same_site => 'Lax',
        key       => Bytes::Random::Secure::random_bytes(32),
        algo      => $algo,
        encrypt   => 1,
    ) || die( $jar->error );
    # or as an hash reference of parameters
    my $c = $jar->make({
        name      => 'session',
        value     => $secret_value,
        path      => '/',
        secure    => 1,
        http_only => 1,
        same_site => 'Lax',
        key       => Bytes::Random::Secure::random_bytes(32),
        algo      => $algo,
        encrypt   => 1,
    }) || die( $jar->error );

=head2 merge

Provided with another L<Cookie::Jar> object, or at least an object that supports the L</do> method, which takes an anonymous code as argument, and that calls that code passing it each cookie object found in the alternate repository, and this method will add all those cookies in the alternate repository into the current repository.

    $jar->merge( $other_jar ) || die( $jar->error );

If the cookie objects passed to the anonymous code in this method, are not L<Cookie> object, then at least they must support the methods C<name>, C<value>, C<domain>, C<path>, C<port>, C<secure>, C<max_age>, C<secure>, C<same_site> and , C<http_only>

This method also takes an hash or hash reference of options:

=over 4

=item * C<die> boolean

If true, the anonymous code passed to the C<do> method called, will die upon error. Default to false.

By default, if an error occurs, C<undef> is returned and the L<error|Module::Generic/error> is set.

=item * C<overwrite> boolean

If true, when an existing cookie is found it will be overwritten by the new one. Default to false.

=back

    use Nice::Try;
    try
    {
        $jar->merge( $other_jar, die => 1, overwrite => 1 );
    }
    catch( $e )
    {
        die( "Failed to merge cookies repository: $e\n" );
    }

Upon success this will return the current object, and if there was an error, this returns L<perlfunc/undef> and sets an L<error|Module::Generic/error>

=head2 parse

This method is used by L</fetch> to parse cookies sent by HTTP client. Parsing is much simpler than for HTTP client receiving cookies from server.

It takes the raw C<Cookie> string sent by the HTTP client and returns a L<Module::Generic::Array> of hash references containing C<name> and C<value>. The order and duplicate names are preserved. Invalid names are skipped. Names are case-sensitive literal HTTP tokens and are not URI-decoded; only values are decoded.

    my $cookies = $jar->parse( 'foo=bar; site_prefs=lang%3Den-GB' );
    # You can safely do as well:
    my $cookies = $jar->parse( '' );

=head2 purge

Thise takes no argument and will remove from the repository all cookies that have expired. A cookie that has expired is a L<Cookie> that has its C<expires> property set and whose value is in the past.

This returns an L<array object|Module::Generic::Array> of all the cookies thus removed.

    my $all = $jar->purge;
    printf( "Cookie(s) removed were: %s\n", $all->map(sub{ $_->name })->join( ',' ) );
    # or
    printf( "%d cookie(s) removed from our repository.\n", $jar->purge->length );

=head2 replace

Provided with a L<Cookie> object, and an optional other L<Cookie> object, and this method will replace the former cookie provided in the second parameter with the new one provided in the first parameter.

If only one parameter is provided, the cookies to be replaced will be derived from the replacement cookie's properties, namely: C<name>, C<domain> and C<path>

It returns an L<array object|Module::Generic::Array> of cookie objects replaced upon success, or C<undef> and set an L<error|Module::Generic/error> upon error.

=head2 repo

Set or get the L<array object|Module::Generic::Array> used as the cookie jar repository.

    printf( "%d cookies found\n", $jar->repo->length );

=head2 request

Set or get the L<Apache2::RequestRec> object. This object is used to set the C<Set-Cookie> header within modperl.

=head2 save

    $jar->save( '/home/joe/cookies.json' ) || 
        die( "Failed to save cookies: ", $jar->error );

    # or saving the cookies file encrypted
    $jar->save( '/home/joe/cookies_encrypted.json',
    {
        encrypt => 1,
        key => $key,
        algo => 'AES',
    }) || die( $jar->error );

Provided with a file, and an hash or hash reference of options, and this will save the repository of cookies as json data.

JSON and LWP saves use a private temporary file (mode 0600) in the destination directory and replace the destination by rename only after writing and closing the temporary file successfully. Use a trusted destination directory. This prevents a reader from seeing a partially written jar but does not lock or merge concurrent changes: the last successful writer wins. Applications sharing a jar between processes must coordinate the entire read-modify-save sequence. No guarantee of durability after power loss is made.

The hash saved to file contains 2 top properties: C<updated_on> containing the last update date and C<cookies> containing an hash of cookie name to cookie properties pairs.

It returns the current object. If an error occurred, it will return C<undef> and set an L<error|Module::Generic/error>

Supported options are:

=over 4

=item * C<algo> string

Algorithm to use to encrypt the cookie file. AES is used if no algorithm is specified. Legacy algorithms are retained for compatibility, but should not be used for new applications.

It can be any of L<AES|Crypt::Cipher::AES>, L<Anubis|Crypt::Cipher::Anubis>, L<Blowfish|Crypt::Cipher::Blowfish>, L<CAST5|Crypt::Cipher::CAST5>, L<Camellia|Crypt::Cipher::Camellia>, L<DES|Crypt::Cipher::DES>, L<DES_EDE|Crypt::Cipher::DES_EDE>, L<KASUMI|Crypt::Cipher::KASUMI>, L<Khazad|Crypt::Cipher::Khazad>, L<MULTI2|Crypt::Cipher::MULTI2>, L<Noekeon|Crypt::Cipher::Noekeon>, L<RC2|Crypt::Cipher::RC2>, L<RC5|Crypt::Cipher::RC5>, L<RC6|Crypt::Cipher::RC6>, L<SAFERP|Crypt::Cipher::SAFERP>, L<SAFER_K128|Crypt::Cipher::SAFER_K128>, L<SAFER_K64|Crypt::Cipher::SAFER_K64>, L<SAFER_SK128|Crypt::Cipher::SAFER_SK128>, L<SAFER_SK64|Crypt::Cipher::SAFER_SK64>, L<SEED|Crypt::Cipher::SEED>, L<Skipjack|Crypt::Cipher::Skipjack>, L<Twofish|Crypt::Cipher::Twofish>, L<XTEA|Crypt::Cipher::XTEA>, L<IDEA|Crypt::Cipher::IDEA>, L<Serpent|Crypt::Cipher::Serpent> or simply any <NAME> for which there exists Crypt::Cipher::<NAME>

=item * C<encrypt> boolean

Must be set to true to enable encryption.

=item * C<iv> string

Retained for API compatibility. A fresh random IV is generated for every encryption and stored in the authenticated envelope.

=item * C<key> string

Set the encryption key used to encrypt the cookies file.

The key must be the same one used to decrypt the file and must have a size big enough to satisfy the encryption algorithm requirement, which you can check with, say for C<AES>:

    perl -MCrypt::Cipher::AES -lE 'say Crypt::Cipher::AES->keysize'

In this case, it will yield C<32>. Replace above C<AES>, by whatever algorithm you have chosen.

    perl -MCrypt::Cipher::Blowfish -lE 'say Crypt::Cipher::Blowfish->keysize'

would yield C<56> for C<Blowfish>

You can use L<Bytes::Random::Secure/random_bytes> to generate a random key:

    # will generate a 32 bytes-long key
    my $key = Bytes::Random::Secure::random_bytes(32);

=back

When encrypting the cookies file, this method writes a versioned, authenticated Base64URL envelope. Earlier encrypted files are not accepted. Discard or recreate them and rotate previously used keys. JSON and LWP support encryption; Mozilla and Netscape files do not.

=head2 save_as_lwp

    $jar->save_as_lwp( '/home/joe/cookies_lwp.txt' ) ||
        die( "Unable to save cookies file: ", $jar->error );

    # or saving as an encrypted file
    $jar->save_as_lwp( '/home/joe/cookies_encrypted_lwp.txt',
    {
        encrypt => 1,
        key => $key,
        algo => 'AES',
    }) || die( $jar->error );

Provided with a file, and an hash or hash reference of options, and this save the cookies repository as a LWP-style data.

The supported options are the same as for L</save>. The atomic replacement and concurrency rules described there apply.

Records that cannot safely be represented in the LWP format are skipped individually, without changing the in-memory jar. This includes invalid names and fields containing control characters, quotes, semicolons or backslashes. Skips are reported through diagnostic logging at level 2. A successful save may therefore omit such records. Use L</save> for lossless JSON storage instead.

It returns the current object. If an error occurred, it will return C<undef> and set an L<error|Module::Generic/error>

=head2 save_as_mozilla

    $jar->save_as_mozilla( '/home/joe/cookies.sqlite' ) ||
        die( "Unable to save cookies as mozilla SQLite database: ", $jar->error );

    # or
    $jar->save_as_mozilla( '/home/joe/cookies.sqlite',
    {
        # force use of DBI/DBD::SQLite
        use_dbi => 1,
        # or specify the path of the sqlite3 binary
        # sqlite => '/some/where/sqlite3',
        # Enable logging of SQL queries maybe?
        # log_sql => '/some/where/sql.log',
        # Overwrite previous data
        overwrite => 1,
        # abort if an error occurred
        rollback => 1,
    }) || die( "Unable to save cookies as mozilla SQLite database: ", $jar->error );

Provided with a file path to a SQLite database and this saves the cookies repository as a mozilla SQLite database.

The structure of the L<mozilla SQLite database|http://kb.mozillazine.org/Cookies> is:

    CREATE TABLE moz_cookies(
      id INTEGER PRIMARY KEY,
      originAttributes TEXT NOT NULL DEFAULT '',
      name TEXT,
      value TEXT,
      host TEXT,
      path TEXT,
      expiry INTEGER,
      lastAccessed INTEGER,
      creationTime INTEGER,
      isSecure INTEGER,
      isHttpOnly INTEGER,
      inBrowserElement INTEGER DEFAULT 0,
      sameSite INTEGER DEFAULT 0,
      rawSameSite INTEGER DEFAULT 0,
      schemeMap INTEGER DEFAULT 0,
      CONSTRAINT moz_uniqueid UNIQUE(name, host, path, originAttributes)
    );

By default, this method attempts to use L<DBI> and L<DBD::SQLite>, with the C<sqlite3> binary as a fallback. If a write has already been attempted, the fallback is permitted only when an active transaction has been successfully rolled back. A failed commit or unsuccessful cleanup is reported as an error without retrying the write with another engine.

Note that, contrary to other save methods, this method does not allow encrypting the SQLite database.

It returns the current object. If an error occurred, it will return C<undef> and set an L<error|Module::Generic/error>

Supported options are:

=over 4

=item * C<log_sql>

String. This specifies a file name that will be opened in append mode and to which the SQL statements issued will be logged.

=item * C<overwrite>

Boolean. If true, this will overwrite any existing data if the specified SQLite database file already exists.

And if false, this will issue sql queries to perform L<upsert|https://www.sqlite.org/lang_UPSERT.html> if the SQLite version is greater or equal to C<3.24.0> (2018-06-04), or otherwise it will issue L<INSERT OR REPLACE|https://www.sqlite.org/lang_insert.html> queries.

Default false.

=item * C<rollback>

Boolean. If true, this wraps the table changes and cookie insertions in a single transaction, commits on success and rolls back on error. If false, changes made before an error are retained. Default to false.

=item * C<skip_discard>

Boolean. If true, this will not save cookies that have been marked as being discarded, such as session cookies. Default false.

=item * C<skip_expired>

Boolean. If true, this will not save the cookies that have already expired. Default false.

=item * C<sqlite>

String. The file path to a C<sqlite3> binary. If the file path does not exist, or is lacking sufficient permission, this will return an error.

If it is not provided, and using L<DBI> and L<DBD::SQLite> failed, it will try to find the C<sqlite3> using L<File::Which/which>

=item * C<use_dbi>

Boolean. Requires the use of L<DBI> and L<DBD::SQLite> and it will return an error if those are not installed.

If you want to let this method try also to use the C<sqlite3> binary if necessary, then do not set this option. A true C<use_dbi> and a non-empty C<sqlite> option are mutually exclusive.

=back

=head2 save_as_netscape

Provided with a file and this saves the cookies repository as a Netscape-style data.

It returns the current object. If an error occurred, it will return C<undef> and set an L<error|Module::Generic/error>

=head2 scan

This is an alias for L</do>

=head2 secret

String. Sets or gets the secret string to use for decrypting or encrypting the cookie jar. This is used in conjonction with L</file>, L</encrypt> and L</algo>

=head2 set

Given a cookie object, and an optional hash or hash reference of parameters, and this will add the cookie to the outgoing HTTP headers using the C<Set-Cookie> HTTP header. To do so, it uses the L<Apache2::RequestRec> value set in L</request>, if any, or a L<HTTP::Response> compatible response object provided with the C<response> parameter.

    $jar->set( $c, response => $http_response_object ) ||
        die( $jar->error );

Ultimately if none of those two are provided it returns the C<Set-Cookie> header as a string.

    # Returns something like:
    # Set-Cookie: my-cookie=somevalue
    print( STDOUT $jar->set( $c ), "\015\012" );

Unless the latter, this method returns the current object.

=head2 type

String. Sets or gets the cookie jar file format type. The supported formats are: C<json>, C<lwp> and C<netscape>

=head1 IMPORTING COOKIES

To import cookies, you can either use the methods L<scan|HTTP::Cookies/scan> from L<HTTP::Cookies>, such as:

    use Cookie::Jar;
    use HTTP::Cookies;
    my $jar = Cookie::Jar->new;
    my $old = HTTP::Cookies->new;
    $old->load( '/home/joe/old_cookies_file.txt' );
    my @keys = qw( version key val path domain port path_spec secure expires discard hash );
    $old->scan(sub
    {
        my @values = @_;
        my $ref = {};
        @$ref{ @keys } = @values;
        my $c = Cookie->new;
        $c->apply( $ref ) || die( $c->error );
        $jar->add( $c );
    });
    printf( "%d cookies now in our repository.\n", $jar->repo->length );

or you could also load a cookie file. L<Cookie::Jar> supports L<LWP> format and old Netscape format:

    $jar->load_as_lwp( '/home/joe/lwp_cookies.txt' );
    $jar->load_as_netscape( '/home/joe/netscape_cookies.txt' );

And of course, if you are using L<Cookie::Jar> json cookies file, you can import them with:

    $jar->load( '/home/joe/cookies.json' );

=head1 ENCRYPTION

This package supports authenticated encryption of JSON and LWP cookie jars and individual cookie values. Mozilla and Netscape files do not support encryption.

The authenticated C<C1.> format uses HKDF-SHA-256, a fresh random salt and IV, CBC encryption and HMAC-SHA-256. AES is recommended for new applications. Legacy algorithms remain available for compatibility, but should not be used for new applications.

Earlier encrypted cookies and jars are incompatible with this format and must be considered potentially compromised. Rotate affected keys, invalidate old cookies and recreate affected jars from trusted data. Do not fall back to legacy decryption. The legacy IV options and accessors remain accepted but are ignored. Recreate jars containing host-only cookies stored under the earlier registrable-domain behaviour, since their original host cannot be recovered.

See methods L</save> and L</load> for encryption options and the L<Cookie> package for options to encrypt or sign cookies value.

=head1 INSTALLATION

As usual, to install this module, you can do:

    perl Makefile.PL
    make
    make test
    sudo make install

If you have Apache/modperl2 installed, this will also prepare the Makefile and run test under modperl.

The Makefile.PL tries hard to find your Apache configuration, but you can give it a hand by specifying some command line parameters. See L<Apache::TestMM> for available parameters or you can type on the command line:

    perl -MApache::TestConfig -le 'Apache::TestConfig::usage()'

For example:

    perl Makefile.PL -apxs /usr/bin/apxs -port 1234
    # which will also set the path to httpd_conf, otherwise
    perl Makefile.PL -httpd_conf /etc/apache2/apache2.conf

    # then
    make
    make test
    sudo make install

See also L<modperl testing documentation|https://perl.apache.org/docs/general/testing/testing.html>

But, if for some reason, you do not want to perform the mod_perl tests, you can use C<NO_MOD_PERL=1> when calling C<perl Makefile.PL>, such as:

    NO_MOD_PERL=1 perl Makefile.PL
    make
    make test
    sudo make install

=head1 AUTHOR

Jacques Deguest E<lt>F<jack@deguest.jp>E<gt>

=head1 SEE ALSO

L<Cookie>, L<Cookie::Domain>, L<Apache2::Cookies>, L<APR::Request::Cookie>, L<Cookie::Baker>

L<Latest tentative version of the cookie standard|https://datatracker.ietf.org/doc/html/draft-ietf-httpbis-rfc6265bis-09>

L<Mozilla documentation on Set-Cookie|https://developer.mozilla.org/en-US/docs/Web/HTTP/Headers/Set-Cookie>

L<Information on double submit cookies|https://cheatsheetseries.owasp.org/cheatsheets/Cross-Site_Request_Forgery_Prevention_Cheat_Sheet.html#double-submit-cookie>

=head1 COPYRIGHT & LICENSE

Copyright (c) 2019-2019 DEGUEST Pte. Ltd.

You can use, copy, modify and redistribute this package and associated files under the same terms as Perl itself.

=cut
