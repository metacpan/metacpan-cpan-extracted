package TestMockUA;

use v5.36;
use parent 'LWP::UserAgent';
use HTTP::Response;
use JSON::MaybeXS qw(encode_json);
use Exporter qw(import);

our @EXPORT_OK = qw(ok_res no_content_res json_res err_res);

sub new($class, %args) {
    my $handler = delete $args{handler};
    my $self = $class->SUPER::new(%args);
    $self->{_handler}  = $handler;
    $self->{_requests} = [];
    return $self;
}

sub requests($self) { $self->{_requests} }

sub simple_request($self, $request, @) {
    push $self->{_requests}->@*, $request;
    return $self->{_handler}->($request);
}

sub ok_res($content) {
    return HTTP::Response->new(200, 'OK', ['Content-Type' => 'text/plain'], $content);
}

sub no_content_res() {
    return HTTP::Response->new(204, 'No Content', [], '');
}

sub json_res($data) {
    return HTTP::Response->new(
        200,
        'OK',
        ['Content-Type' => 'application/json; charset=utf-8'],
        encode_json($data),
    );
}

sub err_res($code, $message = 'Error', $body = '') {
    return HTTP::Response->new($code, $message, ['Content-Type' => 'text/plain'], $body);
}

1;
