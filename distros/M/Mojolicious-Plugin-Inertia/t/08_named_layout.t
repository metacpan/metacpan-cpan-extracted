use Test::More;
use Test::Mojo;
use Mojolicious::Lite;
use lib 'lib';

plugin 'Inertia' => { version => 'v1', layout => 'layouts/inertia.html.ep' };
get '/' => sub { shift->inertia('Home', {}) };

my $t = Test::Mojo->new;
$t->get_ok('/')
  ->status_is(200)
  ->element_exists('#app[data-page]')
  ->content_like(qr/&quot;component&quot;:&quot;Home&quot;/);

# The handler of the name is not always the default one
{
    my $app = Mojolicious->new;
    $app->renderer->add_handler(shout => sub {
        my ($renderer, $c, $output, $options) = @_;
        $$output = uc "$options->{template} by $options->{handler}";
    });
    $app->plugin('Inertia' => { version => 'v1', layout => 'layouts/inertia.html.shout' });
    $app->routes->get('/')->to(cb => sub { shift->inertia('Home', {}) });

    Test::Mojo->new($app)->get_ok('/')
      ->status_is(200)
      ->content_is('LAYOUTS/INERTIA BY SHOUT');
}

done_testing();

__DATA__
@@ layouts/inertia.html.ep
<div id="app" data-page="<%= $data_page %>"></div>
