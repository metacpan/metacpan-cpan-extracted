package Test2::Harness::UI::Response;
use strict;
use warnings;

our $VERSION = '0.001000';

use Carp qw/croak/;
use Test2::Harness::Util::JSON qw/encode_json/;

use parent 'Plack::Response';

use Importer Importer => 'import';
our %EXPORT_ANON = (
    resp  => sub { __PACKAGE__->new(@_) },
    error => sub { __PACKAGE__->error(@_) },
);

my %DEFAULT_ERRORS = (
    204 => 'No Content',
    205 => 'Reset Content',
    400 => 'Bad Request',
    401 => 'Unauthorized',
    402 => 'Payment Required',
    403 => 'Forbidden',
    404 => 'Not Found',
    405 => 'Method Not Allowed',
    406 => 'Not Acceptable',
    407 => 'Proxy Authentication Required',
    408 => 'Request Timeout',
    409 => 'Conflict',
    410 => 'Gone',
    411 => 'Length Required',
    412 => 'Precondition Failed',
    413 => 'Payload Too Large',
    414 => 'URI Too Long',
    415 => 'Unsupported Media Type',
    416 => 'Range Not Satisfiable',
    417 => 'Expectation Failed',
    418 => 'I\'m a teapot',
    421 => 'Misdirected Request',
    422 => 'Unprocessable Entity',
    423 => 'Locked',
    424 => 'Failed Dependency',
    426 => 'Upgrade Required',
    428 => 'Precondition Required',
    429 => 'Too Many Requests',
    431 => 'Request Header Fields Too Large',
    451 => 'Unavailable For Legal Reasons',
    500 => 'Internal Server Error',
    501 => 'Not Implemented',
    502 => 'Bad Gateway',
    503 => 'Service Unavailable',
    504 => 'Gateway Timeout',
    505 => 'HTTP Version Not Supported',
    506 => 'Variant Also Negotiates',
    507 => 'Insufficient Storage',
    508 => 'Loop Detected',
    510 => 'Not Extended',
    511 => 'Network Authentication Required',
);

BEGIN {
    for my $accessor (qw/is_error errors messages title css js raw_body/) {
        no strict 'refs';
        *{"$accessor"} = sub { $_[0]->{$accessor} = $_[1] if @_ > 1; $_[0]->{$accessor} };
    }
}

sub stream {
    my $self = shift;
    if (@_) {
        my %params = @_;

        my ($done, $fetch);
        if (my $it = $params{iterator}) {
            my $json = Test2::Harness::Util::JSON::JSON()->new->utf8(0)->convert_blessed(1)->allow_nonref(1);
            my $go   = 1;
            $done  = sub { !$go };
            $fetch = sub {
                $go = $it->next() or return;
                my $data = $go;
                if (my $meth = $params{data_method}) {
                    $data = $go->$meth();
                }
                my $out = $json->encode($data) . "\n";
                return $out;
            };
        }
        else {
            $done  = $params{done}  or croak "'done' is a required parameter";
            $fetch = $params{fetch} or croak "'fetch' is a required parameter";
        }

        my $ct    = $params{content_type} || $params{'content-type'} || $params{'Content-Type'} or croak "'content_type' is a required attribute";
        my $cache = $params{cache} // 1;

        my @headers = @{$params{headers} // []};
        push @headers => ('Content-Type'  => $ct);
        push @headers => ('Cache-Control' => 'no-store') unless $cache;

        $self->{stream} = sub {
            my $responder = shift;
            my $writer    = $responder->([200, \@headers]);

            my $end = 0;
            until ($end) {
                $end = $done->();
                $writer->write($_) for $fetch->();
            }

            $writer->close;
        };
    }

    return $self->{stream};
}

sub error {
    my $class = shift;
    my ($code, $msg) = @_;

    $msg ||= $DEFAULT_ERRORS{$code} || 'Error';

    my $self = $class->new($code);
    $self->add_error($msg);
    $self->is_error(1);
    $self->title($msg ? "error: $code - $msg" : "error: $code");
    $self->body($msg);

    return $self;
}

*add_message = \&add_msg;

sub add_msg {
    my $self = shift;

    push @{$self->{messages} ||= []} => @_;

    return;
}

sub add_error {
    my $self = shift;

    push @{$self->{errors} ||= []} => @_;

    return;
}

sub as_json {
    my $self = shift;
    my (%inject) = @_;
    $self->content_type('application/json');

    my $data = {
        %inject,
        messages => $self->{messages},
        errors   => $self->{errors},
    };

    $self->raw_body($data);
}

sub add_css {
    my $self = shift;

    push @{$self->{css} ||= []} => @_;

    return;
}

sub add_js {
    my $self = shift;

    push @{$self->{js} ||= []} => @_;

    return;
}

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

Test2::Harness::UI::Response - The response controllers return.

=head1 DESCRIPTION

A L<Plack::Response> that also carries the page title, messages, errors,
extra CSS and JavaScript, and a body for the UI to wrap in its page template
or encode as JSON. It can also write its output a piece at a time.

=head1 SYNOPSIS

    use Test2::Harness::UI::Response qw/resp error/;

    die error(404 => 'Invalid Run') unless $run;

    my $res = resp(200);
    $res->content_type('application/json');
    $res->raw_body({run_id => $run->field('run_id')});
    return $res;

Send one JSON line per row:

    $res->stream(
        content_type => 'application/x-jsonl; charset=utf-8',
        iterator     => $orm->handle('events')->where({job_key => $job_key})->iter,
        data_method  => 'line_data',
    );

=head1 ATTRIBUTES AND METHODS

=over 4

=item $body = $res->raw_body

=item $res->raw_body($body)

Returns the body before the UI wraps it: HTML for the page template, or data
to encode as JSON. When given a body, it sets the body first.

=item $title = $res->title

=item $res->title($title)

Returns the page title. When given a title, it sets the title first.

=item $errors = $res->errors

=item $messages = $res->messages

Returns an arrayref of the error or message strings, or undef if none were
added.

=item $files = $res->css

=item $files = $res->js

Returns an arrayref of the extra CSS or JavaScript files for the page, or
undef if none were added.

=item $bool = $res->is_error

Returns true if C<error()> built this response.

=item $res->add_error(@errors)

=item $res->add_msg(@messages)

=item $res->add_message(@messages)

Adds errors or messages for the page to show.

=item $res->add_css(@files)

=item $res->add_js(@files)

Adds CSS or JavaScript files from the share directory to the page.

=item $res->as_json(%extra)

Sets the content type to JSON and the body to the messages and errors, plus
C<%extra>.

=item $res = Test2::Harness::UI::Response->error($code)

=item $res = Test2::Harness::UI::Response->error($code, $message)

Returns a response with the status code, and C<$message> or the standard text
for the code as its error, title, and body. Controllers C<die> with it.

=item $res->stream(%params)

=item $psgi_sub = $res->stream

Sets the response up to write its body a piece at a time, for output that is
too large to build first. With no arguments it returns the PSGI streaming sub,
or undef if none was set up.

B<Arguments:>

=over 4

=item * content_type => $type - Required: The content type.

=item * iterator => $iter - Optional: An object with C<next()>. Each item it returns is written as one JSON line. Give this, or C<done> and C<fetch>.

=item * data_method => $method - Optional: With C<iterator>, the method (a name or a coderef) called on each item for the data to write.

=item * done => sub { ... } - Required without C<iterator>: Returns true when the output is complete.

=item * fetch => sub { ... } - Required without C<iterator>: Returns the next strings to write.

=item * cache => $bool - Optional: Set 0 to send C<Cache-Control: no-store>. Default 1.

=item * headers => \@headers - Optional: More headers to send.

=back

B<NOTES:>

=over 4

=item 1.

The output must end. C<done()> is checked before each call to C<fetch()>,
with no wait between calls. Once C<done()> returns true, C<fetch()> is called
one last time.

=back

=back

=head1 EXPORTS

Nothing is exported by default.

=over 4

=item $res = resp($code)

Returns C<< Test2::Harness::UI::Response->new($code) >>.

=item $res = error($code)

=item $res = error($code, $message)

Returns C<< Test2::Harness::UI::Response->error($code, $message) >>.

=back

=head1 SOURCE

The source code repository for Test2-Harness-UI can be found at
L<https://github.com/Test-More/Test2-Harness-UI/>.

=head1 MAINTAINERS

=over 4

=item Chad Granum E<lt>exodist7@gmail.comE<gt>

=back

=head1 AUTHORS

=over 4

=item Chad Granum E<lt>exodist7@gmail.comE<gt>

=back

=head1 COPYRIGHT

Copyright Chad Granum E<lt>exodist7@gmail.comE<gt>.

This program is free software; you can redistribute it and/or
modify it under the same terms as Perl itself.

See L<https://dev.perl.org/licenses/>

=cut
