package PETSGI::Binding::Ultimate;
use strict;
use warnings;
use PETSGI::BrowserInfo qw(browser_request);
use PETSGI::Request;
use constant MAX_POST => 160;
use constant MAX_PAGE => 768;
use constant MAX_PROBE => 4096;

# Only the local CGI driver selects the machine and application. The UCI
# client reads data over TCP. There is no disk directory or PRG operation.
sub new {
    my ($class, %args) = @_;
    die "invalid Ultimate target\n" unless ($args{target}//'') =~ /\A(?:c64|c64u)\z/;
    die "invalid Ultimate application\n" unless ($args{app}//'') =~
        /\A(?:hello|status|conference|diagnostics|santa|guestbook)\z/;
    return bless \%args, $class;
}

sub request_from_cgi {
    my ($self, $cgi) = @_;
    my ($method, $query) = ($cgi->method, $cgi->query);
    my $request = sub {
        return PETSGI::Request->new(method => $method, binding => 'ultimate',
            target => $self->{target}, resource => $self->{app}, operation => shift, @_);
    };
    return $request->('BAD_REQUEST') if length $cgi->path_info;
    return $request->('BROWSER') if browser_request();
    if ($method eq 'GET' || $method eq 'HEAD') {
        # This is deliberately a single ASCII token. Reject extra selectors,
        # duplicate parameters and encoded delimiters.
        return $request->('BAD_REQUEST') if length($query) && $query !~ /\Ap=[a-z0-9]{1,25}\z/;
        return $request->('READ', query => {p => length($query) ? substr($query,2) : '1'});
    }
    return $request->('METHOD_NOT_ALLOWED') unless $method eq 'POST'
        && $self->{app} =~ /\A(?:santa|guestbook)\z/ && !length($query);
    my $size = $cgi->content_length;
    return $request->('BAD_REQUEST') unless $size =~ /\A[0-9]{1,9}\z/ && $size > 0;
    if ($size > MAX_POST) {
        # Keep mod_cgid from resetting an ordinary small rejected POST.
        if ($size <= 4096) {
            $cgi->set_request_body_limit(4096);
            $cgi->body;
        }
        return $request->('TOO_LARGE');
    }
    $cgi->set_request_body_limit(MAX_POST);
    my $body = $cgi->body;
    return $request->('BAD_TYPE') unless $cgi->content_type =~
        m{\Atext/plain(?:\s*;\s*charset=(?:us-ascii|utf-8))?\z}i;
    return $request->('BAD_REQUEST') if length($body) != $size || $body =~ /[^\x20-\x7e]/;
    return $request->('UPDATE', body => $body);
}

# Each field occupies a single column in a single record. Reject malformed
# upstream records rather than letting a pipe or control byte invent a row.
sub encode_response {
    my ($self, $response, $request) = @_;
    my ($status, $body, $type) = ($response->status, $response->body, $response->content_type);
    if ($response->kind eq 'rows') {
        $type = 'text/plain';
        for my $row (@{$response->entries}) {
            if (grep { !defined($_) || /[^\x20-\x7e]|\|/ } @$row) {
                $status = 500;
                last;
            }
            $body .= join('|', @$row) . "\n";
        }
        $status = 500 if length($body) > MAX_PAGE;
    }
    if ($status != 200) {
        $type = 'text/plain';
        $body = "ERROR|$status\n";
    }
    return {
        status => $status, content_type => $type, body => $body,
        headers => { 'Content-Length' => length($body), 'Cache-Control' => 'no-store' },
    };
}
1;
