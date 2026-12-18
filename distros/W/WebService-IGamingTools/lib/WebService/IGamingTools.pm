package WebService::IGamingTools;

use 5.014;
use strict;
use warnings;

use Carp qw(croak);
use HTTP::Tiny;
use JSON::PP ();
use Scalar::Util qw(blessed reftype);
use overload ();

use WebService::IGamingTools::Error;

our $VERSION = '0.01';

use constant DEFAULT_BASE_URL => 'https://i-gaming.tools/api/v1';
use constant DEFAULT_TIMEOUT  => 30;
use constant USER_AGENT       => "igaming-tools-perl/0.01";

# Guard against runaway bodies when the client builds its own HTTP::Tiny.
use constant MAX_BODY => 32 * 1024 * 1024;

my @PAGE = qw(page_size cursor);
my %PARAMS = (
    '/slots/' => [
        qw(search provider game_category volatility mechanic has_bonus_buy
          rtp_min rtp_max released_after released_before ordering), @PAGE
    ],
    '/providers/'  => [ qw(search country), @PAGE ],
    '/regulators/' => [ qw(search country), @PAGE ],
    '/news/'       => [ qw(brand_slug language published_after published_before), @PAGE ],
);

# Parameters the API reads as booleans: plain Perl true/false values become "true"/"false".
my %BOOL_PARAM = ( has_bonus_buy => 1 );

my $JSON = JSON::PP->new->utf8->allow_nonref;

# URI::Escape is not a core module: use it when it is installed, else escape by hand
# with the same RFC 3986 unreserved set.
my $escape = eval { require URI::Escape; \&URI::Escape::uri_escape_utf8 } || sub {
    my $s = shift;
    utf8::encode($s);    # same as uri_escape_utf8: parameters are character strings
    $s =~ s/([^A-Za-z0-9\-._~])/sprintf('%%%02X', ord $1)/ge;
    return $s;
};

sub new {
    my ( $class, %args ) = @_;
    my $key = defined $args{api_key} ? $args{api_key} : '';
    $key =~ s/^\s+|\s+$//g;
    my $base = defined $args{base_url} && length $args{base_url} ? $args{base_url} : DEFAULT_BASE_URL;
    $base =~ s{/+$}{};
    my $timeout = defined $args{timeout} ? $args{timeout} : DEFAULT_TIMEOUT;
    my $http = $args{http} || HTTP::Tiny->new(
        agent      => USER_AGENT,
        timeout    => $timeout,
        verify_SSL => 1,
        max_size   => MAX_BODY,
    );
    croak 'http must be an object with a get method like HTTP::Tiny'
      unless blessed $http && $http->can('get');
    return bless { api_key => $key, base_url => $base, timeout => $timeout, http => $http }, $class;
}

sub base_url { $_[0]{base_url} }
sub timeout  { $_[0]{timeout} }

sub search_slots    { my $self = shift; $self->_list_page( '/slots/',      _args(@_) ) }
sub list_providers  { my $self = shift; $self->_list_page( '/providers/',  _args(@_) ) }
sub list_regulators { my $self = shift; $self->_list_page( '/regulators/', _args(@_) ) }
sub list_news       { my $self = shift; $self->_list_page( '/news/',       _args(@_) ) }

sub get_slot {
    my ( $self, $slug ) = @_;
    my $record = $self->_get( '/slots/' . _slug($slug) . '/' );
    # The detail envelope also carries screenshots and a raw spec sheet; the slot record is under "data".
    return ref $record->{data} eq 'HASH' ? $record->{data} : $record;
}

sub get_provider {
    my ( $self, $slug ) = @_;
    return $self->_get( '/providers/' . _slug($slug) . '/' );
}

# Methods take a flat list of pairs or one hash reference.
sub _args {
    return %{ $_[0] } if @_ == 1 && ref $_[0] eq 'HASH';
    croak 'Parameters must be name => value pairs or a hash reference' if @_ % 2;
    return @_;
}

sub _list_page {
    my ( $self, $path, %params ) = @_;
    my $query = _clean( \%params, $PARAMS{$path} );
    my $page  = $self->_get( $path, $query );
    unless ( ref $page->{results} eq 'ARRAY' ) {
        WebService::IGamingTools::Error->throw( message => "Unexpected list answer from $path." );
    }
    return { results => $page->{results}, next_cursor => _cursor( $page->{next} ) };
}

# Keep only the named, filled-in parameters: undef and '' are dropped, booleans become "true"/"false".
sub _clean {
    my ( $params, $names ) = @_;
    my %known = map { $_ => 1 } @$names;
    my @unknown = sort grep { !$known{$_} } keys %$params;
    croak sprintf 'Unknown parameter(s): %s. Accepted: %s.', join( ', ', @unknown ), join( ', ', @$names )
      if @unknown;

    my @pairs;
    for my $name (@$names) {
        next unless exists $params->{$name};
        my $value = $params->{$name};
        next if !defined $value || ( !ref $value && $value eq '' );
        my $bool = _as_bool($value);
        if ( defined $bool ) {
            $value = $bool;
        }
        elsif ( ref $value ) {
            croak qq{Parameter "$name" must be a string, number or boolean}
              unless blessed $value && overload::Method( $value, '""' );
            $value = "$value";
        }
        elsif ( $BOOL_PARAM{$name} && $value !~ /^(?:true|false)$/ ) {
            $value = $value ? 'true' : 'false';
        }
        push @pairs, [ $name, $value ];
    }
    return \@pairs;
}

# Returns "true"/"false" for a value that is a boolean by type, else undef.
sub _as_bool {
    my $v = shift;
    if ( ref $v ) {
        if ( blessed $v ) {
            for my $class (qw(JSON::PP::Boolean Types::Serialiser::Boolean JSON::XS::Boolean boolean)) {
                return $v ? 'true' : 'false' if $v->isa($class);
            }
            return undef;
        }
        if ( reftype $v eq 'SCALAR' && defined $$v && $$v =~ /^[01]$/ ) {
            return $$v ? 'true' : 'false';    # \1 and \0, as JSON encoders accept them
        }
        return undef;
    }
    if ( $] >= 5.036 ) {
        no warnings;
        return $v ? 'true' : 'false' if builtin::is_bool($v);
    }
    return undef;
}

sub _slug {
    my $slug = shift;
    $slug = '' unless defined $slug && !ref $slug;
    $slug =~ s/^\s+|\s+$//g;
    $slug =~ s{^/+|/+$}{}g;
    croak 'Give one slug, such as one returned by a search or list method'
      if $slug eq '' || $slug eq '.' || $slug eq '..' || index( $slug, '/' ) >= 0;
    return $escape->($slug);
}

# The "cursor" query parameter of a "next" URL, or undef.
sub _cursor {
    my $next = shift;
    return undef unless defined $next && !ref $next && length $next;
    my ($query) = $next =~ /\?([^#]*)/ or return undef;
    for my $pair ( split /&/, $query ) {
        my ( $k, $v ) = split /=/, $pair, 2;
        next unless _unescape($k) eq 'cursor';
        return defined $v && length $v ? _unescape($v) : undef;
    }
    return undef;
}

sub _unescape {
    my $s = shift;
    $s =~ tr/+/ /;
    $s =~ s/%([0-9A-Fa-f]{2})/chr hex $1/ge;
    utf8::decode($s);
    return $s;
}

sub _get {
    my ( $self, $path, $pairs ) = @_;
    if ( $self->{api_key} eq '' ) {
        WebService::IGamingTools::Error->throw( message => 'No iGaming Tools API key is set.' );
    }
    my $url = $self->{base_url} . $path;
    if ( $pairs && @$pairs ) {
        $url .= '?' . join '&', map { $escape->( $_->[0] ) . '=' . $escape->( $_->[1] ) } @$pairs;
    }
    my $res = $self->{http}->get(
        $url,
        {
            headers => {
                'Authorization' => 'Token ' . $self->{api_key},
                'Accept'        => 'application/json',
                'User-Agent'    => USER_AGENT,
            }
        }
    );
    my $status = $res->{status} || 0;

    # HTTP::Tiny reports a connection failure as status 599 with the reason in the body.
    # The URL holds no secret (the key travels in a header), so the message is safe to show.
    if ( $status == 599 || $status == 0 ) {
        my $why = defined $res->{content} && length $res->{content} ? $res->{content} : ( $res->{reason} || 'unknown error' );
        $why =~ s/\s+$//;
        WebService::IGamingTools::Error->throw( message => "Could not reach the iGaming Tools API: $why" );
    }

    my $content = defined $res->{content} ? $res->{content} : '';
    my $body    = eval { $JSON->decode($content) };
    my $is_json = !$@;

    if ( $status >= 400 ) {
        my $detail = _detail( $is_json, $body, $res->{reason} );
        my ( $code, $fields );
        if ( $is_json && ref $body eq 'HASH' ) {
            $code = $body->{code} if defined $body->{code} && !ref $body->{code};
            if ( ref $body->{field_errors} eq 'HASH' ) {
                my $fe = $body->{field_errors};
                for my $field ( keys %$fe ) {
                    my $msgs = $fe->{$field};
                    $fields->{$field} = [ map { _text($_) } ref $msgs eq 'ARRAY' ? @$msgs : $msgs ];
                }
            }
        }
        WebService::IGamingTools::Error->throw(
            message      => "iGaming Tools API answered HTTP $status: $detail",
            status       => $status,
            detail       => $detail,
            code         => $code,
            field_errors => $fields || {},
        );
    }
    WebService::IGamingTools::Error->throw( message => 'iGaming Tools API answered with something that is not JSON.' )
      unless $is_json;
    WebService::IGamingTools::Error->throw(
        message => 'iGaming Tools API answered with a JSON value that is not an object.' )
      unless ref $body eq 'HASH';
    return $body;
}

# An error body worded as one line: the "detail" message, or field errors as "field: message; ...".
# The key is never echoed.
sub _detail {
    my ( $is_json, $body, $reason ) = @_;
    return defined $reason && length $reason ? $reason : 'error' unless $is_json;
    if ( ref $body eq 'HASH' ) {
        return _text( $body->{detail} ) if exists $body->{detail};
        my @parts;
        for my $field ( sort keys %$body ) {
            my $v = $body->{$field};
            push @parts, "$field: " . ( ref $v eq 'ARRAY' ? join( ' ', map { _text($_) } @$v ) : _text($v) );
        }
        return join '; ', @parts;
    }
    return substr _text($body), 0, 300;
}

sub _text {
    my $v = shift;
    return 'null' unless defined $v;
    return $v ? 'true' : 'false' if blessed $v && $v->isa('JSON::PP::Boolean');
    return ref $v ? JSON::PP->new->canonical->encode($v) : "$v";
}

1;

__END__

=encoding utf8

=head1 NAME

WebService::IGamingTools - Perl client for the iGaming Tools data API on online slots, studios, regulators and news

=head1 SYNOPSIS

    use WebService::IGamingTools;

    my $igt = WebService::IGamingTools->new( api_key => $ENV{IGT_API_KEY} );

    my $page = $igt->search_slots(
        search        => 'bass',
        has_bonus_buy => 1,
        rtp_min       => 96,
        page_size     => 20,
    );
    for my $slot ( @{ $page->{results} } ) {
        printf "%s  %s\n", $slot->{slug}, $slot->{name};
    }

    if ( @{ $page->{results} } ) {
        my $slot = $igt->get_slot( $page->{results}[0]{slug} );
        print "$_->{variant}: $_->{rtp}\n" for @{ $slot->{rtp_variants} || [] };
    }

=head1 DESCRIPTION

WebService::IGamingTools is a Perl interface to the iGaming Tools data API,
L<https://i-gaming.tools/>.

The API answers in JSON about the slot game market. To build a slot record, iGaming Tools
loads the game's live demo and reads the numbers shown on screen with OCR. The record then
holds each RTP setting, the volatility, the maximum win, the bet range, the bonus buy options,
the game features and the themes. Separate endpoints return game studios and their licence
numbers, gambling regulators, and industry news from studio and regulator websites.
The service is a data publisher and not a casino: there is no real-money play and no bets are taken.

This module wraps the six read-only calls of the REST API. Answers come back as
decoded JSON: plain Perl hashes and arrays. At run time it needs only modules that
ship with Perl (L<HTTP::Tiny>, L<JSON::PP>, L<Carp>), plus L<IO::Socket::SSL> and
L<Net::SSLeay> for HTTPS. L<URI::Escape> is used when it is installed.

=head2 Getting a key

Keys are free. Sign up at L<https://i-gaming.tools/>, confirm your email address,
then create a key on the account page, L<https://i-gaming.tools/account/>.

=head1 CONSTRUCTOR

=head2 new

    my $igt = WebService::IGamingTools->new(
        api_key  => $key,                              # required for any call
        base_url => 'https://i-gaming.tools/api/v1',   # default
        timeout  => 30,                                # seconds, default 30
        http     => $http_tiny_like_object,            # optional
    );

The key is sent with every request as C<Authorization: Token E<lt>keyE<gt>>.
Leading and trailing spaces are trimmed. A missing key is not an error here; the first
call raises an L<WebService::IGamingTools::Error> without sending a request.

C<http> is any object with HTTP::Tiny's C<get($url, \%options)> method that returns
HTTP::Tiny's response hash (C<status>, C<reason>, C<content>). Use it to set a proxy or
to fake the API in tests. When it is given, C<timeout> is not applied to it. Without it
the client builds an L<HTTP::Tiny> that verifies TLS certificates.

=head1 METHODS

List methods take parameters as C<< name => value >> pairs or as one hash reference.
Parameters whose value is C<undef> or C<''> are left out of the request. Boolean values
(L<JSON::PP> booleans, C<\1> and C<\0>, and on Perl 5.36 or later the built-in booleans)
are sent as C<true> and C<false>; for C<has_bonus_buy> any plain Perl true or false
value is sent the same way. An unknown parameter name dies before any request is made.
The meaning and allowed values of each parameter are in the API documentation,
L<https://i-gaming.tools/docs/>.

Every list method returns

    { results => [ ... ], next_cursor => $cursor_or_undef }

=head2 search_slots

    my $page = $igt->search_slots(%params);

C<GET /slots/>. Search slot games. Parameters: C<search>, C<provider>, C<game_category>,
C<volatility>, C<mechanic>, C<has_bonus_buy>, C<rtp_min>, C<rtp_max>, C<released_after>,
C<released_before> (C<YYYY-MM-DD>), C<ordering>, C<page_size>, C<cursor>.

=head2 get_slot

    my $slot = $igt->get_slot($slug);

C<GET /slots/{slug}/>. One slot's record: RTP versions, volatility, max win, bet limits,
bonus buy options, features and themes. Returns the C<data> part of the answer, which is
the slot record itself.

=head2 list_providers

    my $page = $igt->list_providers(%params);

C<GET /providers/>. Slot game studios. Parameters: C<search>, C<country>, C<page_size>, C<cursor>.

=head2 get_provider

    my $studio = $igt->get_provider($slug);

C<GET /providers/{slug}/>. One studio's profile: headquarters and offices, licences,
public company contacts, counts of slots, news articles and jobs.

=head2 list_regulators

    my $page = $igt->list_regulators(%params);

C<GET /regulators/>. Gambling regulators. Parameters: C<search>, C<country>, C<page_size>, C<cursor>.

=head2 list_news

    my $page = $igt->list_news(%params);

C<GET /news/>. Industry news, newest first. Parameters: C<brand_slug>, C<language>,
C<published_after>, C<published_before> (ISO 8601), C<page_size>, C<cursor>.

=head2 Pagination

Pass C<next_cursor> back as C<cursor>, with the same filters, to get the next page.
It is C<undef> on the last page.

    my %params = ( country => 'Malta', page_size => 100 );
    while (1) {
        my $page = $igt->list_providers(%params);
        print "$_->{name}\n" for @{ $page->{results} };
        last unless defined $page->{next_cursor};
        $params{cursor} = $page->{next_cursor};
    }

=head2 Slugs

C<get_slot> and C<get_provider> take a slug such as one returned by a search or list
method. Spaces and slashes around it are trimmed; an empty slug, C<.>, C<..> or a slug
with C</> inside dies before any request is made.

=head1 ERRORS

An HTTP error answer, a network failure, an answer that is not a JSON object, and a call
without an API key die with a L<WebService::IGamingTools::Error> object:

    use Scalar::Util qw(blessed);

    my $slot = eval { $igt->get_slot('no-such-slot') };
    if ( my $err = $@ ) {
        die $err unless blessed $err && $err->isa('WebService::IGamingTools::Error');
        if ( $err->status == 404 ) { ... }
        warn $err->message;          # "iGaming Tools API answered HTTP 404: ..."
        warn $err->code;             # such as "not_found", when the API sends one
        my $fields = $err->field_errors;   # { rtp_min => ['Enter a number.'] }
    }

C<status> is 0 when no HTTP error status applies. Invalid arguments (a bad slug, an
unknown parameter, a parameter value that is a reference) die with a plain message
string instead, as they are mistakes in the calling code.

=head1 SEE ALSO

=over 4

=item * L<https://i-gaming.tools/> - iGaming Tools

=item * L<https://i-gaming.tools/docs/> - API documentation

=item * L<WebService::IGamingTools::Error>

=item * L<https://github.com/igamingtools/igaming-tools-perl> - source

=back

=head1 AUTHOR

iGaming Tools E<lt>hello@i-gaming.toolsE<gt>

=head1 LICENSE

Copyright (c) 2026 iGaming Tools.

This library is free software, released under the MIT License.
See the F<LICENSE> file in the distribution.

=cut
