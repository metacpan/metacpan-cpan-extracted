use Test::More;
use Test::Mojo;
use Mojo::JSON qw(from_json);
use Mojolicious::Lite;
use lib 'lib';

# Configure the plugin
plugin 'Inertia' => {
    version => '1.0.0',
    layout  => '<div id="app" data-page="<%= $data_page %>"></div>'
};

# Test route
get '/' => sub {
    my $c = shift;
    $c->inertia('Home', { message => 'Hello World' });
};

my $t = Test::Mojo->new;

# Test regular HTTP request (non-Inertia)
$t->get_ok('/')
  ->status_is(200)
  ->content_type_like(qr/html/)
  ->content_like(qr/data-page/)
  ->content_like(qr/&quot;component&quot;:&quot;Home&quot;/)
  ->content_like(qr/&quot;message&quot;:&quot;Hello World&quot;/)
  ->content_like(qr/&quot;version&quot;:&quot;1.0.0&quot;/);

get '/unicode' => sub {
    shift->inertia('Home', { message => "caf\x{e9} \x{96ea}" });
};

$t->get_ok('/unicode')->status_is(200);
is(from_json($t->tx->res->dom->at('#app')->attr('data-page'))->{props}{message},
    "caf\x{e9} \x{96ea}", 'HTML preserves Unicode props');

done_testing();