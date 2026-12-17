package HTTP::Message::Signature;

# ABSTRACT: Verify HTTP Message Signatures (RFC 9421)

use v5.24;
use Moo;

use B qw( perlstring );
use Carp qw( carp croak );
use Crypt::Digest 0.067;
use Crypt::PK::Ed25519;
use Crypt::PK::RSA;
use Hash::Ordered;
use HTTP::Message 6.41;
use HTTP::Request;
use HTTP::StructuredField v0.0.9;
use LWP::UserAgent;
use JSON          qw( decode_json ); # used by CryptX
use List::Util    1.29 qw( any first max pairmap );
use MIME::Base64  qw( decode_base64 );
use PerlX::Maybe  qw( maybe );
use Ref::Util     qw( is_blessed_ref is_plain_hashref );
use String::Util  qw( trim unquote );
use Syntax::Keyword::Match;
use Types::Common qw( Bool HashRef InstanceOf NonEmptyStr PositiveInt );
use Types::URI    qw( Uri );
use URI;

# RECOMMEND PREREQ: Ref::Util::XS
# RECOMMEND PREREQ: Type::Tiny::XS

use experimental qw( lexical_subs signatures );

use namespace::autoclean;

our $VERSION = 'v0.2.4';



has message => (
    is       => 'ro',
    isa      => InstanceOf [qw/ HTTP::Message Plack::Request /],
    required => 1,
    handles  => [qw/ as_string headers /],
);


has is_request => (
    is      => 'lazy',
    isa     => Bool,
    builder => sub($self) {
        my $message = $self->message;
        return $message->isa("HTTP::Request") || $message->isa("Plack::Request");
    },
    init_arg => undef,
);


has is_response => (
    is      => 'lazy',
    isa     => Bool,
    builder => sub($self) { $self->message->isa("HTTP::Response") },
    init_arg => undef,
);


has request => (
    is        => 'ro',
    isa       => InstanceOf [qw/ HTTP::Request Plack::Request /],
    predicate => 1,
);


has user_agent => (
    is      => 'lazy',
    isa     => InstanceOf ['LWP::UserAgent'],
    builder => sub($self) {
        return LWP::UserAgent->new( max_size => 8192, timeout => 10 );
    },
);


has signature_agent => (
    is      => 'lazy',
    isa     => NonEmptyStr,
    coerce  => sub($uri) {
        if (is_blessed_ref($uri) && $uri->isa("URI")) {
            return $uri->scheme . "://" . $uri->authority;
        }
        return "$uri";
    },
    builder => sub($self) {
        my $agent = join(",", $self->headers->header("signature-agent") // "" );
        if ( !$agent && $self->is_response ) {
            return $self->request->uri;
        }
        if ( $agent =~ /\A [a-z\*][a-z0-1_\-\.\*]* = /ax ) {
            my $key = $self->headers->header("signature-agent-key") || $self->_get_default_label ;
            my $agents = HTTP::StructuredField->parse_dictionary( $agent );
            $agent = $agents->get( unquote($key) );
            croak "expected string or token" unless $agent->is_string || $agent->is_token;
            return $agent->value;
        }
        return $agent;
    }
);


has signature_agent_uri => (
    is      => 'lazy',
    isa     => Uri,
    coerce  => 1,
    builder => sub($self) {
        my $uri = URI->new( unquote( $self->signature_agent ) );
        carp "signature-agent header contains a full URL" if $uri->path && $uri->path ne "/";
        $uri->path("/.well-known/http-message-signatures-directory");
        return $uri;
    },
);


has signature_input => (
    is      => 'lazy',
    isa     => InstanceOf ['Hash::Ordered'],
    builder => sub($self) {
        my @input = $self->headers->header("signature-input");
        return HTTP::StructuredField->parse_dictionary( join( ',', @input ) );
    },
    handles => {
        signature_labels => 'keys',
    },
);


has signature_header => (
    is      => 'lazy',
    isa     => InstanceOf ['Hash::Ordered'],
    builder => sub($self) {
        my @input = $self->headers->header("signature");
        return HTTP::StructuredField->parse_dictionary( join( ',', @input ) );
    },
);


has public_keys_json => (
    is      => 'lazy',
    isa     => NonEmptyStr,
    builder => sub($self) {

        state $types = { map { $_ => 1 } qw[ application/http-message-signatures-directory+json application/json ] };

        my $uri = $self->signature_agent_uri;
        croak "agent_uri should be an https URL" unless $uri->scheme eq "https";

        my $req = HTTP::Request->new(
            GET => $uri,
            [
                'Accept'     => join( ",", keys $types->%* ),
                'User-Agent' => sprintf( 'Perl-%s-%s', __PACKAGE__, $VERSION ),
                'Want-Content-Digest' => 'sha-512=10, sha-256=9',
            ]
        );

        my $res = $self->user_agent->request($req);

        if ( $res->is_success && $types->{ $res->content_type } ) {

            $res->max_body_size( $self->max_public_keys_json_size );

            if ( $self->verify_public_keys ) {

                if ( $res->header("Signature-Input") && $res->header("Signature") ) {

                    my $check = __PACKAGE__->new(
                        request          => $req,
                        response         => $res,
                        require_tag      => "http-message-signatures-directory",
                        public_keys_json => $res->decoded_content,
                    );

                    if ( my $err = $check->check_signature( { check_digest => 1 } ) ) {
                        croak "signatures-directory: ${err}";
                    }

                }
                else {
                    carp "signatures-directory response was unsigned";
                }

            }

            return $res->decoded_content;
        }

        croak "error retrieving ${uri}";
    }
);


has max_public_keys_json_size => (
    is      => 'ro',
    isa     => PositiveInt,
    default => 16384,
);


has verify_public_keys => (
    is      => 'ro',
    isa     => Bool,
    default => 0,
);


has public_keys => (
    is      => 'lazy',
    isa     => HashRef,       # TODO make strict validation optional
    builder => sub($self) {
        my $pks = decode_json( $self->public_keys_json );
        my $max = $self->max_keys;
        if ( defined $pks->{keys}[$max] ) {
            splice( $pks->{keys}->@*, $max );
            carp "public_keys truncated to the first ${max} keys";
        }

        # TODO cache keys here, by signature_agent_uri->authority and key id

        return $pks;
    },
);



has max_keys => (
    is      => 'ro',
    isa     => PositiveInt,
    default => 100,
);


has require_tag => (
    is        => 'ro',
    isa       => NonEmptyStr,
    predicate => 1,
);


sub has_signature($self) {

    my $headers = $self->headers;
    return $headers->header('signature-input') # check for this first as per RFC
        && $headers->header('signature');

}


sub is_expired( $self, $label = undef ) {
    my $input = $self->_get_input_from_label( $label // $self->_get_default_label );
    my $expires = $input->params->get("expires") or return undef;
    return time > $expires->value;
}


sub verify( $self, $options = undef ) {

    if ( my $err = $self->check_signature($options) ) {
        carp $err;
        return 0;
    }

    return 1;
}

sub check_signature( $self, $opts = undef ) {

    return "no signature" unless $self->has_signature;

    $opts //= {};

    my %options = is_plain_hashref($opts) ? $opts->%* : ( label => $opts );

    my $label = $options{label} //= $self->_get_default_label;
    my $input = $self->_get_input_from_label($label);

    if ( $options{check_expires} //= 1 ) {
        return "signature is expired" if $self->is_expired($label);
    }

    if ( $options{check_created} //= 1 ) {
        my $created = $input->params->get("created");
        return "signature is postdated" if $created && $created->value > time;
    }

    if ( $self->has_require_tag ) {
        my $check = $input->params->get("tag");
        my $tag = $self->require_tag;
        return "tag is not '${tag}'" unless $check && $check->value eq $tag;
    }

    state $algs = {
        "ed25519"        => { class => "Crypt::PK::Ed25519", key => { kty => "OKP", crv => "Ed25519" } },
        "rsa-pss-sha512" => { class => "Crypt::PK::RSA", key => { kty => "RSA", alg => "PS512" }, hash => [qw/ SHA512 pss 64 /] },
    };

    my $alg  = eval { $input->params->get("alg")->value } or croak "missing alg parameter";
    my $meta = $algs->{ $alg } or croak "unsupported algorithm";

    my $keyid = $input->params->get("keyid") or croak "no keyid was found in the signature-input";
    my $kid   = unquote( $keyid->value );
    my $kidps = perlstring($kid);

    my $key = $self->_get_key($kid)
      or return "keyid ${kidps} was not found in the public keys";

    # TODO: add support for looking up keys from a cache based on agent URL and key id, and alg

    for my $field ( keys $meta->{key}->%* ) {
        $key->{$field} eq $meta->{key}{$field} or croak "keyid ${kidps} is incompatible with ${alg}";
    }

    my $class = $meta->{class};

    my @params = $meta->{hash} ? $meta->{hash}->@* : ();

    my $pk = $class->new($key);

    my $sig = $self->signature_header->get($label);
    return "expected byte sequence for signature" unless $sig->is_byteseq;

    my $base = $self->_generate_signature_base(\%options);

    $pk->verify_message( $sig->value, $base, @params )
        or return "signature failed";

    if ( $self->is_response && $options{check_digest} ) {

        if (my @digests = $self->headers->header("content-digest") ) {

            unless ( any { $_->value eq "content-digest" } $input->value->@* ) {
                carp "content-digest is not part of the signature-input";
            }

            my $digests = HTTP::StructuredField->parse_dictionary( join(",", @digests ) );

            my $alg = first { $digests->exists($_) } qw/ sha-512 sha-256 /;
            my $dig = $digests->get($alg);
            return "expected byte sequence for digest" unless $dig->is_byteseq;

            my $d = Crypt::Digest->new( uc( $alg =~ s/\-//gr ) );
            # Note: RFC 9530 the Content-Digest is of the encoded content
            $d->add( $self->message->content );
            unless ( $d->digest eq $dig->value ) {
                return "content-digest ${alg} does not match";
            }

        }
    }

    return undef;
}

sub _get_key( $self, $kid ) {

    return first { $_->{kid} eq $kid } $self->public_keys->{keys}->@*;

}

sub _get_default_label($self) {
    my ($label) = $self->signature_labels;
    croak "no labels found" unless defined $label;
    return $label;
 }

sub _get_input_from_label( $self, $label ) {
    my $input = $self->signature_input->get($label) or croak "signature-input label ${label} was not found";
    croak "expected inner list for signature-input label ${label}" unless $input->is_inner_list;
    return $input;
}

sub _generate_signature_base( $self, $options ) {

    my $label = $options->{label};

    my @buffer;

    my $seen = Hash::Ordered->new;

    my sub _process_header_field( $field, $value ) {

        # TODO serialize line as per "component-identifier ABNF rule"
        # TODO canonicalize the field value
        my $line = sprintf( '%s: %s', lc($field), $value // "" );
        croak "component has already been added to the sginature base" if $seen->exists( lc $field );
        $seen->set( lc $field => 1 );
        push @buffer, $line;
    }

    my $input = $self->_get_input_from_label($label);
    croak "label ${label} is not a list" unless $input->is_inner_list;

    for my $field ( $input->value->@* ) {

        unless ($field->is_string || $field->is_token) {
            croak "the field list contains malformed field names";
        }

        my $name = unquote($field->value, braces => 1 );
        if ( substr($name, 0, 1) eq '@' ) {
            _process_header_field( $self->_get_derived_field( $field, $options ) );
        }
        else {

            my $header = $self->headers->header($name);
            if ($field->has_params) {

                my ($key) = $field->params->get("key")->value;
                my $dict = HTTP::StructuredField->parse_dictionary($header);
                my $param = $dict->get($key);

                # TODO: improve quoting
                _process_header_field( "\"${name}\";key=\"${key}\"" => sprintf('"%s"', $param->value ) );

            }
            else {
                _process_header_field( "\"${name}\"" => $header );
            }
        }

    }

    my $header = $self->signature_input->get($label);
    _process_header_field( '"@signature-params"' => $header->serialize );
    return join( "\n", @buffer );
}

sub _get_derived_field( $self, $field, $options ) {

    my $name = $field->value;

    # Note: HTTP::Message has uri_canonical but Plack::Request does not.

    state $handlers = {
        '@status'     => sub( $message, $, $ ) { $message->code },
        '@method'     => sub( $message, $, $ ) { $message->method },
        '@target-uri' => sub( $message, $, $ ) { $message->uri },
        '@authority'  => sub( $message, $, $ ) { $message->uri->authority },
        '@scheme'     => sub( $message, $, $ ) { $message->uri->scheme },
        '@path'       => sub( $message, $, $ ) { $message->uri->path },
        '@query'      => sub( $message, $, $ ) {
            my $query = $message->uri->query;
            if ( defined $query ) {
                return '?' . $query;
            }
            return undef;
        },
        '@query-param' => sub( $message, $, $params ) {
                if ( my ($key) = $params->keys ) {
                    # Note: RFC 9421 Sec 2.2.8 says named parameters with multiple values must not be included
                    my @values = $message->uri->query_param($key);
                    if ( @values > 1 ) {
                        my $keyps = perlstring($key);
                        croak "multipe query-param values for '${keyps}'";
                    }
                    return $values[0];
                }
        }
    };

    croak "unsupported field ${name}" unless exists $handlers->{$name};

    my $quoted  = "\"${name}\"";
    my $message = $self->message;

    my ($param, @extra) = $field->params->keys;
    if ( defined $param ) {
        croak "extra parameters in field ${name}" if @extra;
        $quoted .= ";" . unquote($param);
        if ( $param eq "req" ) {
            $message = $self->request;
        }
    }

    return ( maybe $quoted => $handlers->{$name}->( $message, $options, $field->params ) );
}


sub BUILDARGS( $, @args ) {

    my %args = @args == 1 && is_plain_hashref( $args[0] ) ? $args[0]->%* : @args;

    if (my $res = $args{response}) {
        $args{message} = $res;
    }
    elsif (my $req = $args{request}) {
        $args{message} = $req;
    }

    my $message = $args{message};
    if ( is_plain_hashref($message) ) {
        require Plack::Request;
        $args{message} = Plack::Request->new($message);

    }

    return \%args;
}


1;

__END__

=pod

=encoding UTF-8

=for stopwords Auth JWK

=head1 NAME

HTTP::Message::Signature - Verify HTTP Message Signatures (RFC 9421)

=head1 VERSION

version v0.2.4

=head1 SYNOPSIS

    use HTTP::Message::Signature;

    use Syntax::Keyword::Try;

    # To verify a request

    try {

        my $sig = HTTP::Message::Signature->new(
            request     => $request,         # HTTP::Message, Plack::Request or PSGI env hash
            require_tag => 'web-bot-auth',
        );

        $sig->verify or die "bad signature";

    }
    catch ($e) {
        ...
    }

    # To verify a response

    use HTTP::Request;
    use LWP::UserAgent;

    my $agent    = LWP::UserAgent->new(...);
    my $request  = HTTP::Request->new(...);
    my $response = $agent->request($request);

    try {

        my $sig = HTTP::Message::Signature->new(
            response => $response,
            request  => $request,
        );

        $sig->verify or die "bad signature";

    }
    catch (e) {
        ...
    }

=head1 STATUS

This module is an experimental prototype.

The user interface is subject to change.

See also L</KNOWN ISSUES> and L</SECURITY CONSIDERATIONS>.

=head1 DESCRIPTION

This module supports verifying HTTP Message Signatures (RFC 9421), notably those used for Web Bot Authentication.

=head1 ATTRIBUTES

=head2 message

This is an L<HTTP::Message> or a L<Plack::Request>.

Note that you can pass a L<PSGI> environment hash reference to the constructor.

This is required.

One may also use C<response> or C<request> in the constructor.

=head2 is_request

True if L</message> is a request.

=head2 is_response

True if L</message> is a response.

=head2 request

An L<HTTP::Request>. This is the corresponding request to a response in L</message>.

=head2 has_request

A predicate for request.

=head2 user_agent

The user agent used for requesting keys.

This is a L<LWP::UserAgent> object.

By default, the C<max_size> (8192) and C<timeout> (10 seconds) are hardcoded.

If you want to override these values, use your own object.

=head2 signature_agent

This is the signature agent from the C<Signature-Agent> header.

This should be a base URL but the actual value may be quoted.
Some agents may send a full URL.

=head2 signature_agent_uri

This is the URI for the L</signature_agent> JSON Web Key (JWK).

=head2 signature_input

This is the C<Signature-Input> header, parsed into a L<Hash::MultiValue> object.

=head2 signature_labels

This is an array of the labels from the L</signature_input>.

=head2 signature_header

This is the C<Signature> header, parsed into a L<Hash::MultiValue> object, where the keys are labels.

=head2 public_keys_json

This is the raw JSON of the L</public_keys>.

The keys will be fetched from L</signature_agent_uri>.

Cached keys should be saved here instead of L</public_keys>.

=head2 max_public_keys_json_size

This is the maximum size that a decoded L</public_keys_json> is.

In general it should be larger than the L</user_agent> C<max_size>.

=head2 verify_public_keys

When true, the L</public_keys_json> will be verified when retrieved.

This is false by default.

The usefulness of this feature is debatable, since it is signed by the same keys that are served,
and because the signature does not cover the HTTP body or a digest of it.

=head2 public_keys

This is the parsed L</public_keys_json>.

=head2 max_keys

This is the maximum number of public keys that will be processed.

This is only enforced when setting keys through L</public_keys_json> or L</public_keys>.

=head2 require_tag

When set, the L</verify> method requires the tag in the L</signature_input> header to be that value.

Set this to C<web-bot-auth> to verify bots.

=head2 has_require_tag

A predicate for L</require_tag>.

=head1 METHODS

=head2 has_signature

Returns true if the L</message> has a signature.

Added in v0.2.0.

=head2 is_expired

  $sig->is_expired($label);

Returns true if the signature associated with that label is expired.

By default this is checked by L</verify> since v0.1.0 unless the C<check_expires> option is false.

=head2 verify

  $sig->verify( \%options ) or die "Signature did not verify";

Returns true if the signature was verified.

This is not a wrapper around L</check_signature>.

Warning will be emitted on failure.

=head2 check_signature

  if ( my $error = $sig->check_signature( \%options ) ) {
     croak "signature check failed: ${error}";
  }

This returns false if the signature check succeeded, or the reason why it failed.

Added in v0.2.0.

Options contains the following:

=over

=item C<label>

This defaults to the first L</signature_labels> if omitted.

=item C<check_expires>

When true (by default), the expiration is checked.

=item C<check_created>

When true (by default), the created time is checked.

=item C<check_digest>

When true, a digest of the encoded content is checked against the C<Content-Digest> header, if there is one.

It is not enabled by default, and is only called for responses, if there is a C<Signature-Input> header.

Added in v0.2.0.

=back

Note: C<\%options> were added in v0.1.0.
The C<label> was passed as the second argument in earlier versions,

=for Pod::Coverage BUILDARGS

=head1 KNOWN ISSUES

=head2 Signature Algorithms

The current version only supports the C<ed25519> and C<rsa-pss-sha512> algorithms.

=head2 Missing Signature-Agent headers

The current version does not support caching keys.

=head2 Multiple Signatures

The current version of this module does not support multiple signatures.

=head2 Content Digests

Only the C<sha-256> and C<sha-512> algorithms are supported when checking C<Content-Digest> headers.
However, these are the only active algorithms in L<RFC 9530|https://www.rfc-editor.org/info/rfc9530/>.

=head1 SECURITY CONSIDERATIONS

=head2 Trusted Agents

Your application should use an allowed list of trusted agents, rather than attempt to verify arbitrary requests.

Even when only using keys provided by trusted agents, there are security settings to limit the processing of bad keys:

=over

=item *

The L</user_agent> has a hardcoded C<max_size> and C<timeout> when downloading public keys.
If you want to change these, you should pass a configured L<LWP::UserAgent> object.

=item *

L</max_public_keys_json_size> is used to limit the decompressed size of downloaded public keys.

=item *

L</max_keys> is used to limit the number of keys in the decoded L</public_keys>.

=item *

L</verify_public_keys> can be used to enable signature checks when downloading public keys.

=back

=head2 Server Configuration

This code trusts that the request being validated is for the correct host.

If your web server is misconfigured to accept requests for any host, then it can accept replayed signatures for a different host.

=head1 SEE ALSO

L<Web Bot Auth|https://datatracker.ietf.org/wg/webbotauth/about/>

L<HTTP Message Signatures for automated traffic|https://github.com/webbotauth/draft-ietf-webbotauth-httpsig-protocol/>

L<RFC 7517: JSON Web Key (JWK)|https://www.rfc-editor.org/info/rfc7517>

L<RFC 9421: HTTP Message Signatures|https://www.rfc-editor.org/info/rfc9421>

L<RFC 9530: Digest Fields|https://www.rfc-editor.org/info/rfc9530/>

L<RFC 9651: Structured Field Values for HTTP|https://www.rfc-editor.org/info/rfc9651>

L<https://www.iana.org/assignments/http-message-signature>

=head1 SOURCE

The development version is on github at L<https://github.com/robrwo/perl-HTTP-Message-Signature>
and may be cloned from L<https://github.com/robrwo/perl-HTTP-Message-Signature.git>

=head1 SUPPORT

Only the latest release of this module will be supported.

This module requires Perl v5.24 or later.
Future releases may only support Perl versions released in the last ten (10) years.

=head2 Reporting Bugs and Submitting Feature Requests

Please report any bugs or feature requests on the bugtracker website
L<https://github.com/robrwo/perl-HTTP-Message-Signature/issues>

When submitting a bug or request, please include a test-file or a
patch to an existing test-file that illustrates the bug or desired
feature.

If the bug you are reporting has security implications which make it inappropriate to send to a public issue tracker,
then see F<SECURITY.md> for instructions how to report security vulnerabilities.

=head1 AUTHOR

Robert Rothenberg <perl@rhizomnic.com>

=head1 COPYRIGHT AND LICENSE

This software is Copyright (c) 2026 by Robert Rothenberg.

This is free software, licensed under:

  The Apache License, Version 2.0, January 2004

=cut
