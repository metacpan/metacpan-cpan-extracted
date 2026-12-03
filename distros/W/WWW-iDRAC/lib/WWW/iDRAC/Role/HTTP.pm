package WWW::iDRAC::Role::HTTP;

# ABSTRACT: Sending requests to an iDRAC and turning failures into exceptions

use HTTP::Request;
use JSON::MaybeXS;
use MIME::Base64 qw( encode_base64 );
use WWW::iDRAC::Error::API;
use WWW::iDRAC::Error::Network;
use Moo::Role;

our $VERSION = '0.001';

requires 'ua';


sub json_codec { JSON::MaybeXS->new( utf8 => 1, canonical => 1 ) }

sub api_error_class     { 'WWW::iDRAC::Error::API' }
sub network_error_class { 'WWW::iDRAC::Error::Network' }


sub build_request {
  my ( $self, $method, $url, %arg ) = @_;
  my $request = HTTP::Request->new( $method => $url );
  $request->header( Accept => 'application/json' );
  $request->header( 'X-Auth-Token' => $arg{token} ) if defined $arg{token};
  if ( $arg{basic} ) {
    # credentials are characters, as they are for the JSON body of a session login
    my $pair = join ':', @{ $arg{basic} };
    utf8::encode($pair);
    $request->header( Authorization => 'Basic '.encode_base64( $pair, '' ) );
  }
  if ( exists $arg{json} ) {
    $request->header( 'Content-Type' => 'application/json' );
    $request->content( $self->json_codec->encode( $arg{json} ) );
  }
  return $request;
}


sub extended_info {
  my ( $self, $data ) = @_;
  return {} unless ref $data eq 'HASH';
  my $error = ref $data->{error} eq 'HASH' ? $data->{error} : $data;
  my $list  = $error->{'@Message.ExtendedInfo'};
  my ( $first ) = grep { ref $_ eq 'HASH' } ref $list eq 'ARRAY' ? @$list : ();
  return {
    message_id => $first ? $first->{MessageId} : $error->{code},
    message    => ( $first ? $first->{Message} : undef ) // $error->{message},
    resolution => $first ? $first->{Resolution} : undef
  };
}


sub read_response {
  my ( $self, $response, $method, $url ) = @_;
  # decoded_content undoes a Content-Encoding, the raw content does not; with
  # charset => 'none' the bytes stay bytes, which the JSON codec decodes itself
  my $content = $response->decoded_content( charset => 'none' ) // '';
  my $data;
  my $is_json = !length $content || eval { $data = $self->json_codec->decode($content); 1 };
  $self->api_error_class->throw(
    message     => $method.' '.$url.' answered '.$response->status_line.' with a body that is not JSON',
    http_status => $response->code
  ) if $response->is_success && !$is_json;
  return {
    status   => $response->code,
    data     => $data,
    location => scalar $response->header('Location'),
    token    => scalar $response->header('X-Auth-Token')
  } if $response->is_success;
  my $info = $self->extended_info($data);
  $self->api_error_class->throw(
    message     => $method.' '.$url.' failed: '.$response->status_line.( defined $info->{message} ? ' - '.$info->{message} : '' ),
    http_status => $response->code,
    message_id  => $info->{message_id},
    api_message => $info->{message},
    resolution  => $info->{resolution}
  );
}


sub send_request {
  my ( $self, $method, $url, %arg ) = @_;
  my $response = $self->ua->request( $self->build_request( $method, $url, %arg ) );
  $self->network_error_class->throw( message => $method.' '.$url.': '.$response->status_line )
    if $response->code == 500 && ( $response->header('Client-Warning') // '' ) eq 'Internal response';
  return $self->read_response( $response, $method, $url );
}


1;

__END__

=pod

=encoding UTF-8

=head1 NAME

WWW::iDRAC::Role::HTTP - Sending requests to an iDRAC and turning failures into exceptions

=head1 VERSION

version 0.001

=head1 DESCRIPTION

One L<LWP::UserAgent>, JSON in and out, and the mapping of Redfish's error
document onto L<WWW::iDRAC::Error::API>. L</build_request> and
L</read_response> do no I/O, so an asynchronous client can use them as they
are and replace only L</send_request>.

=head2 json_codec

The JSON encoder and decoder.

=head2 api_error_class

The class of the error for an answer with an error status,
L<WWW::iDRAC::Error::API>. An asynchronous client overrides it with its own
subclass.

=head2 network_error_class

The class of the error for a failure to reach the controller,
L<WWW::iDRAC::Error::Network>. An asynchronous client overrides it with its
own subclass.

=head2 build_request

    my $request = $self->build_request( POST => $url, json => \%body, token => $token );
    my $request = $self->build_request( GET => $url, basic => [ $username, $password ] );

The L<HTTP::Request> for one call: JSON accepted, the session token or the
Basic credentials when given, the body as JSON.

=head2 extended_info

    my $info = $self->extended_info($data);

C<message_id>, C<message> and C<resolution> out of a Redfish error document:
the first entry of C<@Message.ExtendedInfo> when there is one, the plain
C<code> and C<message> otherwise.

=head2 read_response

    my $result = $self->read_response( $response, $method, $url );

Turns an L<HTTP::Response> into C<status>, the decoded C<data>, the
C<location> header and the C<token> from C<X-Auth-Token>, or throws
L</api_error_class> for any status that is not a success, and for a success
whose body is not JSON: a login page where a document was expected, or a
document cut short.

=head2 send_request

    my $result = $self->send_request( POST => $url, json => \%body, token => $token );

Sends one request. Throws L<WWW::iDRAC::Error::Network> when no answer came
back, a refused certificate included, and L<WWW::iDRAC::Error::API> for an
error status. Neither message contains the password.

=head1 SUPPORT

=head2 Issues

Please report bugs and feature requests at
L<https://github.com/Getty/p5-www-idrac/issues>.

=head1 CONTRIBUTING

Contributions are welcome! Please fork the repository and submit a pull request.

=head1 AUTHOR

Torsten Raudssus <getty@cpan.org>

=head1 COPYRIGHT AND LICENSE

This software is copyright (c) 2026 by Torsten Raudssus <torsten@raudssus.de> L<https://raudssus.de/>.

This is free software; you can redistribute it and/or modify it under
the same terms as the Perl 5 programming language system itself.

=cut
