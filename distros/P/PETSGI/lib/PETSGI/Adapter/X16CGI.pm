package PETSGI::Adapter::X16CGI;

use strict;
use warnings;
use CGI::Tiny;
use Dispatch::Fu;
use PETSGI::Target::X16 ();
use PETSGI::Target::X16::Reader ();
use PETSGI::Reader ();

sub run {
    my ($pages, $minimum) = @_;
    my $resolve = delete $pages->{resolve};
    cgi {
        my $cgi = $_;
        my $method = $cgi->method;
        my @page = @{$cgi->query_param_array('page')};
        my $loader = $cgi->header('X-PETSGI-Loader') // '';
        my $default = exists $pages->{menu} && $loader =~ /\A[234]\z/ && $loader >= $minimum
            ? 'menu' : 'hello';
        my $name = @page ? $page[0] : $default;
        my $asset = $loader eq '4' && $name =~ s/\Aa_([a-z0-9_-]{1,29})\z/$1/;
        my $response = dispatch {
            return 'method' unless $method eq 'GET' || $method eq 'HEAD';
            return 'upgrade' if $name ne 'hello' && $minimum >= 3 && ($loader !~ /\A[234]\z/ || $loader < $minimum);
            return 'missing' if @page > 1 || (!exists $pages->{$name} && (!$resolve || $name !~ /\A[a-z0-9_-]{1,31}\z/));
            return 'page';
        } $cgi,
            on method => sub { return [405, "METHOD NOT ALLOWED\n"] },
            on upgrade => sub { return [400, "CATALOG NEEDS LOADER $minimum\n"] },
            on missing => sub { return [404, "PAGE NOT FOUND\n"] },
            on page => sub {
                local $PETSGI::Reader::full_screen = $loader eq '4';
                my $page = exists $pages->{$name} ? $pages->{$name}->() : $resolve->($name);
                return [404, "PAGE NOT FOUND\n"] unless defined $page;
                if (ref $page eq 'HASH' && exists $page->{asset}) {
                    return [400, "ASSETS NEED LOADER 4\n"] unless $loader eq '4';
                    my $bytes = ${$page->{asset}};
                    return [413, "ASSET SIZE OUT OF RANGE\n"] unless length($bytes) && length($bytes) <= 524288;
                    return [200, $bytes, 'asset'];
                }
                if (ref $page eq 'HASH' && exists $page->{basic_stub}) {
                    return [400, "CATALOG LAUNCH NEEDS LOADER 3\n"] unless $loader eq '3' || $loader eq '4';
                    my $limit = PETSGI::Target::X16::prg_limit('basic-stub', 0+$loader);
                    return [413, "PRG SIZE OUT OF RANGE\n"] if length(${$page->{basic_stub}}) > $limit;
                    return [200, ${$page->{basic_stub}}, 'basic-stub'];
                }
                if (ref $page eq 'HASH' && $page->{full_reader}) {
                    my $data = PETSGI::Target::X16::Reader::asset($page);
                    return $asset ? ($data ? [200, $data, 'asset'] : [404, "PAGE HAS NO ASSET\n"])
                        : [200, PETSGI::Target::X16::Reader::render($page, $name, defined $data)];
                }
                return [404, "PAGE HAS NO ASSET\n"] if $asset;
                my $bytes = ref $page eq 'SCALAR' ? $$page : PETSGI::Target::X16::render($page);
                return [200, $bytes];
            };
        # Dispatch::Fu returns the selected handler's value.
        my ($status, $body, $launch) = @$response;
        $cgi->set_response_status($status);
        $cgi->add_response_header('X-PETSGI-Launch' => $launch) if defined $launch;
        $cgi->add_response_header('Cache-Control' => 'no-store');
        $cgi->add_response_header(Allow => 'GET, HEAD') if $status == 405;
        $cgi->set_response_type($status == 200 ? 'application/octet-stream' : 'text/plain');
        $cgi->add_response_header("Content-Length" => length($body)) if $method eq "HEAD";
        $cgi->render(data => $body);
    };
}
1;
